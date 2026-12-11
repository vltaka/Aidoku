//
//  TextPaginatorTests.swift
//  Aidoku
//

import Testing
import UIKit
@testable import Aidoku

@Suite struct TextPaginatorTests {
    private let pageSize = CGSize(width: 320, height: 480)

    @Test("Text with emoji after sentence breaks paginates without crashing")
    func paginateEmojiAfterSentenceBreak() {
        // Regression test: the sentence-break search reads the UTF-16 code unit
        // following a sentence ender; when that character is an emoji (surrogate
        // pair), UnicodeScalar(UInt16) is nil and was previously force-unwrapped.
        // A single paragraph (no newlines) forces the sentence-break path.
        let sentence = "Some words that fill space before the period.\u{1F600} And then more words follow here. "
        let markdown = String(repeating: sentence, count: 200)
            .replacingOccurrences(of: "\n", with: " ")

        let paginator = TextPaginator()
        let pages = paginator.paginate(markdown: markdown, pageSize: pageSize)

        #expect(!pages.isEmpty)
        #expect(pages.count > 1)
    }

    @Test("Page ranges are contiguous and cover the whole text")
    func pageRangesAreContiguous() {
        let markdown = String(repeating: "A reasonably long paragraph of plain text to fill several pages.\n\n", count: 100)

        let paginator = TextPaginator()
        let pages = paginator.paginate(markdown: markdown, pageSize: pageSize)

        #expect(pages.count > 1)
        #expect(pages.first?.range.location == 0)
        let fullText = paginator.paginate(markdown: markdown, pageSize: .zero)
            .map { $0.attributedContent.string }.joined()
        #expect(pages.last.map { NSMaxRange($0.range) } == (fullText as NSString).length)
        #expect(pages.map { $0.attributedContent.string }.joined() == fullText)
        for (index, page) in pages.enumerated() {
            #expect(page.id == index)
            #expect(page.range.length > 0)
            if index > 0 {
                let previous = pages[index - 1]
                #expect(page.range.location == previous.range.location + previous.range.length)
            }
        }
    }

    @Test("Pages never break in the middle of a token")
    func pagesDoNotSplitTokens() {
        // Regression test: a sentence ender inside a token ("3.5", "example.com")
        // or before a closing quote was treated as a page break point.
        // A single paragraph (no newlines) forces the sentence-break path.
        let sentence = "It cost 3.5 units at example.com and she said \"Hello.\" before leaving "
        let markdown = String(repeating: sentence, count: 300)

        let paginator = TextPaginator()
        let pages = paginator.paginate(markdown: markdown, pageSize: pageSize)

        #expect(pages.count > 1)
        for (page, nextPage) in zip(pages, pages.dropFirst()) {
            let endsWithSpace = page.attributedContent.string.last?.isWhitespace == true
            let startsWithSpace = nextPage.attributedContent.string.first?.isWhitespace == true
            #expect(endsWithSpace || startsWithSpace)
        }
    }

    @Test("Long Unicode chapters preserve every rendered character across look-ahead windows")
    func longUnicodeChapterIsComplete() {
        let markdown = String(repeating: "长章节中的文字 👩🏽‍💻 与组合字符 e\u{301} keep their order. ", count: 1500)
        let pages = TextPaginator().paginate(markdown: markdown, pageSize: pageSize)
        #expect(pages.count > 10)
        let rendered = TextPaginator().paginate(markdown: markdown, pageSize: .zero)
            .map { $0.attributedContent.string }.joined()
        #expect(pages.map { $0.attributedContent.string }.joined() == rendered)
        for (page, next) in zip(pages, pages.dropFirst()) {
            #expect(NSMaxRange(page.range) == next.range.location)
        }
    }

    @Test("A large page grows its look-ahead without losing text")
    func largePageCanExceedTheInitialWindow() throws {
        let markdown = String(repeating: "Plain words fill a very large page. ", count: 1000)
        let pages = TextPaginator().paginate(markdown: markdown, pageSize: CGSize(width: 3000, height: 3000))
        let firstPage = try #require(pages.first)
        #expect(firstPage.range.length > 8192)
        let rendered = TextPaginator().paginate(markdown: markdown, pageSize: .zero)
            .map { $0.attributedContent.string }.joined()
        #expect(pages.map { $0.attributedContent.string }.joined() == rendered)
    }

    @Test("Pagination does not truncate chapters above ten thousand pages")
    func paginateMoreThanTenThousandPages() {
        var config = PaginationConfig()
        config.fontSize = 16
        config.horizontalPadding = 0
        config.verticalPadding = 0
        config.paragraphSpacing = 100
        let paginator = TextPaginator(config: config)
        let markdown = String(repeating: "line\n", count: 10_005)

        let pages = paginator.paginate(markdown: markdown, pageSize: CGSize(width: 120, height: 60))

        #expect(pages.count > 10_000)
        #expect(pages.first?.range.location == 0)
        let renderedText = paginator.paginate(markdown: markdown, pageSize: .zero).first?.attributedContent.string ?? ""
        #expect(pages.last.map { NSMaxRange($0.range) } == (renderedText as NSString).length)
        #expect(pages.map { $0.attributedContent.string }.joined() == renderedText)
    }

    @Test("Markdown fallback matches rendered page text after markup is removed")
    func markdownFallbackMatchesRenderedPages() throws {
        let markdown = String(repeating: "# Heading\n\n**Bold** and [linked text](https://example.com) 👩🏽‍💻.\n\n", count: 100)
        let paginator = TextPaginator()
        let pages = paginator.paginate(markdown: markdown, pageSize: pageSize)
        #expect(pages.count > 1)
        for page in pages {
            #expect(page.markdownContent == page.attributedContent.string)
        }
        let fullPage = paginator.paginate(markdown: markdown, pageSize: .zero)
        #expect(fullPage.count == 1)
        let completePage = try #require(fullPage.first)
        #expect(completePage.markdownContent == completePage.attributedContent.string)
        #expect(pages.map { $0.markdownContent }.joined() == completePage.markdownContent)
    }

    @Test("Empty markdown does not crash")
    func paginateEmptyMarkdown() {
        let paginator = TextPaginator()
        _ = paginator.paginate(markdown: "", pageSize: pageSize)
    }
}
