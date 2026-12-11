//
//  WebView.swift
//  Aidoku
//
//  Created by Skitty on 5/21/25.
//

import SwiftUI
import WebKit

struct WebView: UIViewRepresentable {
    let url: URL
    let localStorageKeys: [String]
    let webView: WKWebView

    @Binding var cookies: [String: String]
    @Binding var localStorage: [String: String]
    @Binding var reloadToggle: Bool

    init(
        _ url: URL,
        key: String? = nil,
        localStorageKeys: [String] = [],
        cookies: Binding<[String: String]> = .constant([:]),
        localStorage: Binding<[String: String]> = .constant([:]),
        reloadToggle: Binding<Bool> = .constant(false)
    ) {
        self.url = url
        self.localStorageKeys = localStorageKeys
        self._cookies = cookies
        self._localStorage = localStorage
        self._reloadToggle = reloadToggle
        let config = WKWebViewConfiguration()
        if let key {
            config.websiteDataStore = .forSource(key: key)
        }
        webView = WKWebView(frame: .zero, configuration: config)
    }

    func makeUIView(context: Context) -> WKWebView {
        webView.load(URLRequest(url: url))
        webView.navigationDelegate = context.coordinator
        context.coordinator.webView = webView
        return webView
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {
        context.coordinator.parent = self
        if reloadToggle {
            reloadToggle = false
            uiView.reload()
        }
    }

    static func dismantleUIView(_ uiView: WKWebView, coordinator: Coordinator) {
        coordinator.stopObservingCookies()
        uiView.navigationDelegate = nil
    }

    func makeCoordinator() -> Coordinator {
        .init(parent: self)
    }

    @MainActor
    class Coordinator: NSObject, WKNavigationDelegate, WKHTTPCookieStoreObserver {
        var parent: WebView
        weak var webView: WKWebView?

        private let cookieStore: WKHTTPCookieStore
        private var isObservingCookies = false
        private var refreshTask: Task<Void, Never>?

        init(parent: WebView) {
            self.parent = parent
            self.cookieStore = parent.webView.configuration.websiteDataStore.httpCookieStore

            super.init()

            cookieStore.add(self)
            isObservingCookies = true
        }

        @MainActor
        func stopObservingCookies() {
            guard isObservingCookies else { return }
            cookieStore.remove(self)
            isObservingCookies = false
            refreshTask?.cancel()
            refreshTask = nil
            webView = nil
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            refreshValues(from: webView)
        }

        func cookiesDidChange(in cookieStore: WKHTTPCookieStore) {
            guard let webView else { return }
            refreshValues(from: webView)
        }

        private func refreshValues(from webView: WKWebView) {
            guard isObservingCookies else { return }
            refreshTask?.cancel()
            let host = parent.url.host
            let keys = parent.localStorageKeys
            refreshTask = Task { [weak self] in
                let cookies = await webView.getCookies(for: host)
                guard !Task.isCancelled, let self, self.isObservingCookies else { return }
                self.parent.cookies = cookies
                if !keys.isEmpty {
                    let storage = await webView.getLocalStorage(keys: keys)
                    guard !Task.isCancelled, self.isObservingCookies else { return }
                    self.parent.localStorage = storage
                }
            }
        }
    }
}
