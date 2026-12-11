//
//  CloudflareHandler.swift
//  Aidoku
//
//  Created by Skitty on 6/15/25.
//

import AidokuRunner
import SwiftSoup
import WebKit

// handles requests blocked by cloudflare, retrieving new cookies from a webview
// and showing a popup to complete a captcha if necessary
actor CloudflareHandler: NSObject {
    static let shared = CloudflareHandler()

    // Inject only platform effects. Tests still run this actor's real host map,
    // lock, continuation, timeout checks and finish/cleanup ordering.
    struct Environment: Sendable {
        let prepare: @Sendable (URLRequest, UUID) async -> Bool
        let load: @Sendable (URLRequest, UUID) async -> Void
        let cleanup: @Sendable (UUID) async -> Void
        let waitForTimeout: @Sendable (UUID) async throws -> Void
        var observe: @Sendable (LifecycleEvent) -> Void = { _ in }
    }

    enum LifecycleEvent: Sendable {
        case joined(UUID)
        case queued(UUID)
    }

    private let environment: Environment?

    init(environment: Environment? = nil) {
        self.environment = environment
        super.init()
    }

    private let blockedStatusCodes: Set<Int> = [403, 503]

    private struct ChallengeKey: Hashable {
        let host: String

        init?(url: URL?) {
            guard let host = url?.host?.lowercased() else { return nil }
            self.host = host
        }
    }
    private struct ChallengeTask {
        let id: UUID
        let task: Task<Void, Error>
    }
    private var challenges: [ChallengeKey: ChallengeTask] = [:]

    private var activeChallengeID: UUID?
    private var shouldTimeout = true
    private var finishContinuation: CheckedContinuation<Void, Error>?
    private var timeoutTask: Task<Void, Never>?
    private var proxy: Proxy?
    private var isChallengeActive = false
    private var challengeWaiters: [CheckedContinuation<Void, Never>] = []

    @MainActor
    private lazy var webView = WKWebView(frame: .zero)

    @MainActor
    private var webViewChallengeID: UUID?

    @MainActor
    private var popupController: WebViewViewController?

    @MainActor
    private var parent: UIViewController? {
        UIApplication.shared.appDelegate?.visibleViewController
    }

    @MainActor
    private var parentView: UIView? {
        parent?.view
    }

    enum HandleError: Error {
        case invalidRequest
        case missingParentView
        case timedOut
        case canceled
        case solveFailed
    }

    nonisolated func shouldHandle(response: HTTPURLResponse, data: Data) -> Bool {
        let server = response.value(forHTTPHeaderField: "Server")
        if !["cloudflare", "cloudflare-nginx"].contains(server) {
            return false
        }
        if !blockedStatusCodes.contains(response.statusCode) {
            return false
        }

        guard let html = String(data: data, encoding: .utf8) else { return false }
        do {
            let doc = try SwiftSoup.parse(html)
            if try doc.getElementById("challenge-error-title") != nil {
                return true
            }
            if try doc.getElementById("challenge-error-text") != nil {
                return true
            }
        } catch {}
        return false
    }

    func handle(request: URLRequest) async throws -> (Data, URLResponse) {
        // handle challenges one at a time, waiting for a solution for the request url host
        try await awaitChallenge(for: request)
        try Task.checkCancellation()

        // retry request
        let newRequest = if let url = request.url {
            await AidokuRunner.Source.modify(url: url, request: request)
        } else {
            request
        }
        let (data, response) = try await URLSession.shared.data(for: newRequest)
        if
            let response = response as? HTTPURLResponse,
            shouldHandle(response: response, data: data)
        {
            throw HandleError.solveFailed
        }
        return (data, response)
    }
}

extension CloudflareHandler {
    private func completeChallenge(for request: URLRequest, id: UUID) async throws {
        activeChallengeID = id
        shouldTimeout = true

        let prepared: Bool
        if let environment {
            prepared = await environment.prepare(request, id)
        } else {
            prepared = await addWebView(for: request, id: id)
        }
        guard prepared else {
            activeChallengeID = nil
            proxy = nil
            throw HandleError.missingParentView
        }

        try await withCheckedThrowingContinuation { continuation in
            finishContinuation = continuation

            // Install completion before navigation can deliver any delegate callback.
            Task {
                if let environment {
                    await environment.load(request, id)
                } else {
                    await loadWebView(for: request, id: id)
                }
            }

            timeoutTask = Task {
                do {
                    if let environment {
                        try await environment.waitForTimeout(id)
                    } else {
                        try await Task.sleep(nanoseconds: 12_000_000_000)
                    }
                } catch { return }
                guard !Task.isCancelled else { return }
                await self.timeoutFired(id: id)
            }
        }
    }

    func timeoutFired(id: UUID) async {
        guard activeChallengeID == id, shouldTimeout else { return }
        await finishChallenge(id: id, with: .failure(HandleError.timedOut))
    }

    func finishChallenge(id: UUID, with result: Result<Void, Error> = .success(())) async {
        guard activeChallengeID == id, let continuation = finishContinuation else { return }
        activeChallengeID = nil
        timeoutTask?.cancel()
        finishContinuation = nil
        timeoutTask = nil
        proxy = nil

        // Keep the challenge lock until cleanup completes. The next challenge
        // must not replace the WebView before this one removes it.
        if let environment {
            await environment.cleanup(id)
        } else {
            await removeWebView(id: id)
        }

        continuation.resume(with: result)
    }

    @MainActor
    private func loadWebView(for request: URLRequest, id: UUID) {
        guard webViewChallengeID == id else { return }
        webView.load(request)
    }

    @MainActor
    private func removeWebView(id: UUID) {
        guard webViewChallengeID == id else { return }
        webViewChallengeID = nil
        webView.navigationDelegate = nil
        webView.stopLoading()
        webView.removeFromSuperview()
        popupController?.dismiss(animated: false)
        popupController = nil
    }

    private func proxy(for request: URLRequest, id: UUID) async -> Proxy? {
        guard activeChallengeID == id else { return nil }
        if let proxy {
            return proxy
        }
        let proxy = await Proxy(request: request, id: id, handler: self)
        guard activeChallengeID == id else { return nil }
        self.proxy = proxy
        return proxy
    }

    // add hidden web view to a visible view controller
    @MainActor
    private func addWebView(for request: URLRequest, id: UUID) async -> Bool {
        guard let parentView, let proxy = await proxy(for: request, id: id) else { return false }

        // match web view rendering mode with user agent
        let userAgent = request.value(forHTTPHeaderField: "User-Agent")
        let config = WKWebViewConfiguration()
        if let userAgent, userAgent.contains("iPhone") || userAgent.contains("iPad") {
            config.defaultWebpagePreferences.preferredContentMode = .mobile
        }
        webViewChallengeID = id
        webView = WKWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = proxy
        webView.customUserAgent = userAgent
        webView.translatesAutoresizingMaskIntoConstraints = false
        parentView.addSubview(webView)

        NSLayoutConstraint.activate([
            webView.widthAnchor.constraint(equalToConstant: 0),
            webView.heightAnchor.constraint(equalToConstant: 0),
            webView.centerXAnchor.constraint(equalTo: parentView.centerXAnchor),
            webView.centerYAnchor.constraint(equalTo: parentView.centerYAnchor)
        ])

        return true
    }

    func awaitChallenge(for request: URLRequest) async throws {
        guard let key = ChallengeKey(url: request.url) else {
            throw HandleError.invalidRequest
        }

        if let challenge = challenges[key] {
            environment?.observe(.joined(challenge.id))
            return try await challenge.task.value
        }

        let id = UUID()

        let task = Task { [weak self] in
            guard let self else { throw CancellationError() }

            await self.acquire(id: id)

            do {
                try Task.checkCancellation()
                try await self.completeChallenge(for: request, id: id)
                await self.release()
            } catch {
                await self.release()
                throw error
            }
        }

        challenges[key] = .init(id: id, task: task)

        do {
            try await task.value
        } catch {
            if challenges[key]?.id == id {
                challenges[key] = nil
            }
            throw error
        }

        if challenges[key]?.id == id {
            challenges[key] = nil
        }
    }

    private func acquire(id: UUID) async {
        guard !isChallengeActive else {
            await withCheckedContinuation { continuation in
                challengeWaiters.append(continuation)
                environment?.observe(.queued(id))
            }
            return
        }
        isChallengeActive = true
    }

    private func release() {
        if !challengeWaiters.isEmpty {
            challengeWaiters.removeFirst().resume()
        } else {
            isChallengeActive = false
        }
    }
}

extension CloudflareHandler {
    @MainActor
    final class Proxy: NSObject, PopupWebViewHandler, WKNavigationDelegate {
        let request: URLRequest
        let challengeID: UUID

        weak var handler: CloudflareHandler?

        init(request: URLRequest, id: UUID, handler: CloudflareHandler) {
            self.request = request
            self.challengeID = id
            self.handler = handler
        }

        func navigated(webView: WKWebView, for request: URLRequest) {
            let id = challengeID
            Task { [weak handler] in
                await handler?.navigated(webView: webView, for: request, id: id)
            }
        }

        func canceled(request: URLRequest) {
            let id = challengeID
            Task { [weak handler] in
                await handler?.canceled(id: id)
            }
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            navigated(webView: webView, for: request)
        }
    }

    // Every delegate and delayed check belongs to one challenge, even when
    // the previous page finishes navigating after the next request begins.
    private func navigated(webView: WKWebView, for request: URLRequest, id: UUID) async {
        guard activeChallengeID == id, let url = request.url, let host = url.host?.lowercased() else { return }
        await scheduleCaptchaChecks(for: request, id: id)

        var webViewCookies = await WKWebsiteDataStore.default().httpCookieStore.allCookies()
        guard activeChallengeID == id else { return }
        let oldCookie = HTTPCookieStorage.shared.allCookies(for: url)?.first { $0.name == "cf_clearance" }
        let hasClearance = webViewCookies.contains { cookie in
            let domain = cookie.domain
                .lowercased()
                .trimmingCharacters(in: CharacterSet(charactersIn: "."))
            return cookie.name == "cf_clearance"
                && cookie.value != oldCookie?.value
                && (host == domain || host.hasSuffix("." + domain))
        }
        guard hasClearance else { return }

        let isCaptcha = await isCaptchaPage(webView: webView, id: id)
        guard activeChallengeID == id, !isCaptcha else { return }
        if let oldCookie {
            HTTPCookieStorage.shared.deleteCookie(oldCookie)
            if let idx = webViewCookies.firstIndex(of: oldCookie) {
                webViewCookies.remove(at: idx)
            }
        }
        HTTPCookieStorage.shared.setCookies(webViewCookies, for: url, mainDocumentURL: url)
        await finishChallenge(id: id)
    }

    func canceled(id: UUID) async {
        await finishChallenge(id: id, with: .failure(HandleError.canceled))
    }
}

extension CloudflareHandler {
    func disableTimeout(id: UUID) -> Bool {
        guard activeChallengeID == id else { return false }
        shouldTimeout = false
        return true
    }

    @MainActor
    private func scheduleCaptchaChecks(for request: URLRequest, id: UUID) {
        guard webViewChallengeID == id, popupController == nil else { return }
        // Give the challenge time to render, then retry once for slower pages.
        for delay in [3.0, 6.0] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                self?.checkForCaptcha(for: request, id: id)
            }
        }
    }

    @MainActor
    private func showPopup(for request: URLRequest, id: UUID) async {
        guard webViewChallengeID == id, popupController == nil else { return }
        guard await disableTimeout(id: id), webViewChallengeID == id, popupController == nil else { return }
        guard let parent else {
            await finishChallenge(id: id, with: .failure(HandleError.missingParentView))
            return
        }
        guard let proxy = await proxy(for: request, id: id), webViewChallengeID == id, popupController == nil else { return }

        popupController?.dismiss(animated: true)
        let popup = WebViewViewController(request: request, handler: proxy)
        popupController = popup
        webView.navigationDelegate = popup
        webView.removeFromSuperview()
        popup.view.addSubview(webView)
        NSLayoutConstraint.activate([
            webView.widthAnchor.constraint(equalTo: popup.view.widthAnchor),
            webView.heightAnchor.constraint(equalTo: popup.view.heightAnchor),
            webView.centerXAnchor.constraint(equalTo: popup.view.centerXAnchor),
            webView.centerYAnchor.constraint(equalTo: popup.view.centerYAnchor)
        ])
        parent.present(popup, animated: true)
    }

    @MainActor
    private func checkForCaptcha(for request: URLRequest, id: UUID) {
        guard webViewChallengeID == id, popupController == nil else { return }
        let webView = self.webView
        Task {
            let found = await isCaptchaPage(webView: webView, id: id)
            guard webViewChallengeID == id else { return }
            if found {
                await showPopup(for: request, id: id)
            }
        }
    }

    @MainActor
    private func isCaptchaPage(webView: WKWebView, id: UUID) async -> Bool {
        guard webViewChallengeID == id, self.webView === webView else { return false }
        let js = """
        (document.querySelector('input[name="cf-turnstile-response"]') !== null
            || document.getElementById('challenge-error-title') !== null
            || document.getElementById('challenge-error-text') !== null) ? 1 : 0
            || document.title === "Just a moment..."
        """
        let result = try? await webView.evaluateJavaScript(js)
        guard webViewChallengeID == id, self.webView === webView, let result = result as? Int else { return false }
        return result == 1
    }
}

extension HTTPCookieStorage {
    func allCookies(for url: URL) -> [HTTPCookie]? {
        guard let host = url.host else { return nil }
        return cookies?.filter { cookie in
            let domain = cookie.domain
                .lowercased()
                .trimmingCharacters(in: CharacterSet(charactersIn: "."))
            return host == domain || host.hasSuffix("." + domain)
        }
    }
}
