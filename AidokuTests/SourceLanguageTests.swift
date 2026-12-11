//
//  SourceLanguageTests.swift
//  AidokuTests
//

@testable import Aidoku
import Testing

struct SourceLanguageTests {
    @Test func sourceFilterMatchesRegionSpecificCodesToBaseLanguage() {
        #expect(SourceLanguage.matchesSelectedLanguage(["en-US"], selectedCodes: ["en"]))
        #expect(SourceLanguage.matchesSelectedLanguage(["zh-Hans"], selectedCodes: ["zh"]))
        #expect(SourceLanguage.matchesSelectedLanguage(["pt_BR"], selectedCodes: ["pt"]))
        #expect(!SourceLanguage.matchesSelectedLanguage(["ja"], selectedCodes: ["en"]))
        #expect(SourceLanguage.matchesSelectedLanguage(["multi"], selectedCodes: ["multi"]))
    }
}
