// OpenVision - KeenableSearchTests.swift
// Keenable request building and response mapping, fed canned JSON. Nothing here calls the live API.

import XCTest
@testable import OpenVision

final class KeenableSearchTests: XCTestCase {

    // MARK: - Settings

    func testOffByDefault() {
        let settings = AppSettings()
        XCTAssertFalse(settings.keenableSearchEnabled)
        XCTAssertEqual(settings.keenableAPIKey, "")
    }

    func testOptionalKeyIsKeptInTheKeychain() {
        XCTAssertTrue(SettingsSecrets.fields.map(\.account).contains("keenableAPIKey"))
        var settings = AppSettings()
        settings.keenableAPIKey = "keenable-test-key"
        XCTAssertEqual(SettingsSecrets.forFile(settings, keepInFile: []).keenableAPIKey, "")
    }

    // MARK: - Request

    func testWithoutAKeyItUsesThePublicEndpointAndNamesTheApp() {
        let request = KeenableSearch.request(query: "weather in Pune", apiKey: "")
        XCTAssertEqual(request.url, KeenableSearch.publicURL)
        XCTAssertEqual(request.value(forHTTPHeaderField: "X-Keenable-Title"), "OpenVision")
        XCTAssertNil(request.value(forHTTPHeaderField: "X-API-Key"))
    }

    func testWithAKeyItUsesTheKeyedEndpoint() throws {
        let request = KeenableSearch.request(query: "weather in Pune", apiKey: "k-123")
        XCTAssertEqual(request.url, KeenableSearch.keyedURL)
        XCTAssertEqual(request.value(forHTTPHeaderField: "X-API-Key"), "k-123")
        let body = String(decoding: try XCTUnwrap(request.httpBody), as: UTF8.self)
        XCTAssertFalse(body.contains("k-123"), "the key goes in the header, not the body")
    }

    func testRequestBody() throws {
        let request = KeenableSearch.request(query: "weather in Pune", apiKey: "")
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Content-Type"), "application/json")
        let body = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? [String: Any])
        XCTAssertEqual(body["query"] as? String, "weather in Pune")
        XCTAssertEqual(body["mode"] as? String, "realtime")
        XCTAssertEqual(body["max_results"] as? Int, KeenableSearch.maxResults)
        XCTAssertEqual(body["snippet_max_length"] as? Int, KeenableSearch.snippetLength)
        XCTAssertEqual(body["disable_cards"] as? Bool, true)
    }

    func testTimeoutIsShort() {
        XCTAssertLessThanOrEqual(KeenableSearch.timeout, 4)
        XCTAssertLessThanOrEqual(KeenableSearch.request(query: "q", apiKey: "").timeoutInterval, 4)
    }

    // MARK: - Response

    func testSuccessKeepsEveryTitleAndSnippet() {
        let json = """
        {"query":"q","mode":"realtime","results":[
          {"title":"Pune weather","url":"https://a.example/1","snippet":"Sunny,\\n  31 °C today."},
          {"title":"","url":"https://b.example/2","snippet":"Rain expected on Friday."},
          {"title":"No snippet","url":"https://c.example/3"}
        ]}
        """
        let outcome = KeenableSearch.parse(Data(json.utf8), status: 200)
        XCTAssertEqual(outcome, .text("Pune weather: Sunny, 31 °C today.\nRain expected on Friday.", count: 2))
    }

    func testAtMostFourResultsAndCappedSnippets() {
        let long = String(repeating: "x", count: 1000)
        let results = (1...6).map { #"{"title":"T\#($0)","url":"https://e.example/\#($0)","snippet":"\#(long)"}"# }
        let json = #"{"query":"q","mode":"realtime","results":["# + results.joined(separator: ",") + "]}"
        guard case .text(let text, let count) = KeenableSearch.parse(Data(json.utf8), status: 200) else {
            return XCTFail("expected text")
        }
        XCTAssertEqual(count, 4)
        XCTAssertFalse(text.contains("T5"))
        XCTAssertLessThanOrEqual(text.count, KeenableSearch.maxTotalLength)
        for line in text.split(separator: "\n") {
            XCTAssertLessThanOrEqual(line.count, "T1: ".count + KeenableSearch.snippetLength)
        }
    }

    func testEmptyResults() {
        let json = #"{"query":"q","mode":"realtime","results":[]}"#
        XCTAssertEqual(KeenableSearch.parse(Data(json.utf8), status: 200), .noResults)
    }

    func testA2xxWithoutResultsIsAFailure() {
        XCTAssertEqual(KeenableSearch.parse(Data(#"{"query":"q"}"#.utf8), status: 200), .failed)
        XCTAssertEqual(KeenableSearch.parse(Data("not json".utf8), status: 200), .failed)
    }

    func testRateLimitedIsAFailure() {
        let json = #"{"error":"Too Many Requests","message":"Rate limit exceeded"}"#
        XCTAssertEqual(KeenableSearch.parse(Data(json.utf8), status: 429), .failed)
    }

    func testServerErrorIsAFailureEvenWithResults() {
        let json = #"{"results":[{"title":"t","url":"https://e.example","snippet":"s"}]}"#
        XCTAssertEqual(KeenableSearch.parse(Data(json.utf8), status: 500), .failed)
    }
}
