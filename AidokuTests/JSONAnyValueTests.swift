//
//  JSONAnyValueTests.swift
//  AidokuTests
//

@testable import Aidoku
import Foundation
import Testing

struct JSONAnyValueTests {
    @Test(arguments: ["1e100", "-1e100", "9223372036854775808", "-9223372036854777856"])
    func largeNumbersKeepTheirDoubleWithoutTrapping(json: String) throws {
        let value = try JSONDecoder().decode(JSONAnyValue.self, from: Data(json.utf8))
        #expect(value.type == .double)
        #expect(value.intValue == nil)
        #expect(value.doubleValue?.isFinite == true)
    }

    @Test func fractionalNumbersKeepDoublePrecisionAndTruncateIntegerView() throws {
        let positive = try JSONDecoder().decode(JSONAnyValue.self, from: Data("1.234567890123".utf8))
        #expect(positive.doubleValue == 1.234567890123)
        #expect(positive.intValue == 1)
        #expect(JSONAnyValue.double(-1.9).intValue == -1)
        #expect(JSONAnyValue.double(.infinity).intValue == nil)
        #expect(JSONAnyValue.double(.nan).intValue == nil)
    }

    @Test func nullEncodesAndRoundTrips() throws {
        let data = try JSONEncoder().encode(JSONAnyValue.null())
        #expect(String(decoding: data, as: UTF8.self) == "null")
        let decoded = try JSONDecoder().decode(JSONAnyValue.self, from: data)
        #expect(decoded.type == .null)
    }
}
