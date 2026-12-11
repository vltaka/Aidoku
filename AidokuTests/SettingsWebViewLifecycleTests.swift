@testable import Aidoku
import SwiftUI
import Testing
import WebKit

@MainActor
struct SettingsWebViewLifecycleTests {
    @Test func dismantledLoginViewIgnoresQueuedNavigationAndCookieCallbacks() async {
        var writes = 0
        let parent = WebView(
            URL(string: "https://example.com")!,
            cookies: Binding(get: { [:] }, set: { _ in writes += 1 }),
            localStorage: Binding(get: { [:] }, set: { _ in writes += 1 })
        )
        let coordinator = WebView.Coordinator(parent: parent)
        coordinator.webView = parent.webView
        coordinator.stopObservingCookies()
        coordinator.stopObservingCookies()
        coordinator.webView(parent.webView, didFinish: nil)
        coordinator.cookiesDidChange(in: parent.webView.configuration.websiteDataStore.httpCookieStore)
        await Task.yield()
        #expect(writes == 0)
        #expect(coordinator.webView == nil)
    }
}
