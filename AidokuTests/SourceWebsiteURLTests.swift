@testable import Aidoku
import Foundation
import Testing

@MainActor
struct SourceWebsiteURLTests {
    @Test func websiteURLsRequireHTTPOrHTTPSAndAHost() {
        for value in ["ftp://example.com", "httpfoo://example.com", "https:///", "file:///tmp/index.html"] {
            #expect(NewSourceViewController.isValidWebsiteURL(URL(string: value)!) == false)
        }
        #expect(NewSourceViewController.isValidWebsiteURL(URL(string: "http://example.com/path")!))
        #expect(NewSourceViewController.isValidWebsiteURL(URL(string: "https://example.com")!))
    }
}
