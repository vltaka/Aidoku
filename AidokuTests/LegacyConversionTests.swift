@testable import Aidoku
import Foundation
import Testing

struct LegacyConversionTests {
    @Test
    func mangaSummaryRetainsTagsAndShareURLInBothDirections() {
        let url = URL(string: "https://example.com/manga")
        let manga = Manga(sourceId: "s", id: "m", title: "Manga", tags: ["tag"], url: url)
        let summary = manga.toInfo()
        #expect(summary.url == url)
        #expect(summary.tags == ["tag"])
        let restored = summary.toManga()
        #expect(restored.url == url)
        #expect(restored.tags == ["tag"])
    }

    @Test
    func base64OnlyPagesProduceImageContent() {
        let encoded = "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII="
        let page = Page(sourceId: "s", chapterId: "c", base64: encoded)
        if case .image = page.toNew().content {
            // Decoded successfully, without a URL or separately supplied image.
        } else {
            Issue.record("Valid base64 page did not produce an image")
        }
        let invalid = Page(sourceId: "s", chapterId: "c", base64: "not-base64")
        if case .text(let text) = invalid.toNew().content {
            #expect(text == "Invalid URL")
        } else {
            Issue.record("Malformed base64 did not use the existing invalid-page fallback")
        }
    }
}
