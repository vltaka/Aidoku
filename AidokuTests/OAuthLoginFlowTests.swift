@testable import Aidoku
import Testing

struct OAuthLoginFlowTests {
    @Test
    func missingTokenURLDoesNotFallBackToCallbackLoginWhenPKCEIsEnabled() {
        #expect(SettingView.OAuthLoginFlow.resolve(pkceEnabled: true, tokenURL: nil) == .invalidPKCE)
        #expect(SettingView.OAuthLoginFlow.resolve(pkceEnabled: true, tokenURL: "") == .invalidPKCE)
        #expect(
            SettingView.OAuthLoginFlow.resolve(
                pkceEnabled: true,
                tokenURL: "https://example.test/token"
            ) == .tokenExchange("https://example.test/token")
        )
        #expect(SettingView.OAuthLoginFlow.resolve(pkceEnabled: false, tokenURL: nil) == .callback)
    }
}
