//
//  OIDCLoginView.swift
//  Aidoku
//
//  Created by Skitty on 10/23/25.
//

import SwiftUI
import WebKit

struct OIDCLoginView: View {
    let loginURL: URL
    let cookieHandler: ([HTTPCookie]) -> Void

    @State private var webViewURL: URL?
    @State private var isFinished = false

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        PlatformNavigationStack {
            OIDCLoginControllerView(loginURL: loginURL, webViewURL: $webViewURL) { cookies in
                guard !isFinished else { return }
                isFinished = true
                cookieHandler(cookies)
                dismiss()
            }
            .ignoresSafeArea()
            .navigationTitle(webViewURL?.host ?? "")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    CloseButton {
                        isFinished = true
                        dismiss()
                    }
                }
            }
        }
        .onDisappear {
            isFinished = true
        }
    }
}

private struct OIDCLoginControllerView: UIViewControllerRepresentable {
    let loginURL: URL
    @Binding var webViewURL: URL?
    let cookieHandler: ([HTTPCookie]) -> Void

    func makeUIViewController(context: Context) -> OIDCLoginController {
        .init(loginURL: loginURL, cookieHandler: cookieHandler)
    }

    func updateUIViewController(_ uiViewController: OIDCLoginController, context: Context) {
        webViewURL = uiViewController.webView.url
    }

    static func dismantleUIViewController(_ uiViewController: OIDCLoginController, coordinator: ()) {
        uiViewController.cancelLogin()
    }
}

private class OIDCLoginController: UIViewController, WKNavigationDelegate {
    let loginURL: URL
    let cookieHandler: ([HTTPCookie]) -> Void
    private var didHandleLoginCallback = false
    private var isCancelled = false

    lazy var webView: WKWebView = {
        let config = WKWebViewConfiguration()
        // Keep login cookies isolated from other self-hosted servers.
        config.websiteDataStore = .nonPersistent()
        let webView = WKWebView(frame: self.view.bounds, configuration: config)
        webView.navigationDelegate = self
        return webView
    }()

    init(loginURL: URL, cookieHandler: @escaping ([HTTPCookie]) -> Void) {
        self.loginURL = loginURL
        self.cookieHandler = cookieHandler
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        self.view.addSubview(webView)
        guard !isCancelled else { return }
        let request = URLRequest(url: loginURL)
        webView.load(request)
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction) async -> WKNavigationActionPolicy {
        guard !isCancelled else { return .cancel }
        guard let url = navigationAction.request.url, url.scheme?.lowercased() == "aidoku" else {
            return .allow
        }

        guard
            navigationAction.targetFrame?.isMainFrame != false,
            url.host?.lowercased() == "oidc-auth",
            url.path.isEmpty || url.path == "/",
            !didHandleLoginCallback
        else {
            return .cancel
        }

        didHandleLoginCallback = true
        fetchCookies()
        return .cancel
    }

    func cancelLogin() {
        isCancelled = true
        guard isViewLoaded else { return }
        webView.stopLoading()
        webView.navigationDelegate = nil
    }

    func fetchCookies() {
        guard !isCancelled else { return }
        let cookieStore = webView.configuration.websiteDataStore.httpCookieStore
        cookieStore.getAllCookies { [weak self] cookies in
            guard let self, !self.isCancelled else { return }
            self.cookieHandler(cookies)
        }
    }
}
