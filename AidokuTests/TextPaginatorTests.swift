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
    func largePageCanExceedTheInitialWindow() {
        let markdown = String(repeating: "Plain words fill a very large page. ", count: 1000)
        let pages = TextPaginator().paginate(markdown: markdown, pageSize: CGSize(width: 3000, height: 3000))
        #expect(!pages.isEmpty)
        #expect(pages[0].range.length > 8192)
        let rendered = TextPaginator().paginate(markdown: markdown, pageSize: .zero)
            .map { $0.attributedContent.string }.joined()
        #expect(pages.map { $0.attributedContent.string }.joined() == rendered)
    }

    @Test("Empty markdown does not crash")
    func paginateEmptyMarkdown() {
        let paginator = TextPaginator()
        _ = paginator.paginate(markdown: "", pageSize: pageSize)
    }
}
