import XCTest
@testable import OpenVision

final class GlassesPairingTests: XCTestCase {
    @MainActor
    func testConfirmationForwardsOnceAndClearsCode() throws {
        let pairing = GlassesPairing()
        var answers: [Bool] = []
        pairing.begin(deviceID: "one")
        pairing.request(deviceID: "one", code: "0123") { answers.append($0) }
        let prompt = try XCTUnwrap(pairing.prompt)
        XCTAssertTrue(pairing.showingPrompt)
        XCTAssertEqual(prompt.code, "0123")
        pairing.answer(prompt.id, pair: true)
        pairing.answer(prompt.id, pair: false)
        XCTAssertNil(pairing.prompt)
        XCTAssertFalse(pairing.showingPrompt)
        XCTAssertEqual(pairing.status, .pairing)
        pairing.finish(deviceID: "two", paired: false)
        XCTAssertEqual(pairing.status, .pairing)
        pairing.finish(deviceID: "one", paired: true)
        XCTAssertEqual(pairing.status, .paired)
        pairing.end()
        XCTAssertEqual(answers, [true])
    }

    @MainActor
    func testStopCancelsAndOldButtonCannotApproveNextRequest() throws {
        let pairing = GlassesPairing()
        var answers: [Bool] = []
        pairing.begin(deviceID: "one")
        pairing.request(deviceID: "one", code: "1234") { answers.append($0) }
        let old = try XCTUnwrap(pairing.prompt)
        pairing.end()
        pairing.begin(deviceID: "one")
        pairing.request(deviceID: "one", code: "5678") { answers.append($0) }
        pairing.answer(old.id, pair: true)
        XCTAssertEqual(pairing.prompt?.code, "5678")
        pairing.answer(try XCTUnwrap(pairing.prompt).id, pair: false)
        XCTAssertEqual(pairing.status, .fallback)
        XCTAssertEqual(answers, [false, false])
    }

    @MainActor
    func testTimeoutDismissesWithoutAnsweringExpiredHandle() throws {
        let pairing = GlassesPairing()
        pairing.begin(deviceID: "one")
        pairing.request(deviceID: "one", code: "1234") { _ in XCTFail("Expired handle") }
        let id = try XCTUnwrap(pairing.prompt).id
        pairing.finish(deviceID: "one", paired: false)
        pairing.answer(id, pair: true)
        XCTAssertFalse(pairing.showingPrompt)
        XCTAssertNil(pairing.prompt)
        XCTAssertEqual(pairing.status, .fallback)
    }

    @MainActor
    func testRejectsUnrelatedDeviceAndInactiveStream() {
        let pairing = GlassesPairing()
        var answers: [Bool] = []
        pairing.request(deviceID: "one", code: "1234") { answers.append($0) }
        pairing.begin(deviceID: "two")
        pairing.request(deviceID: "one", code: "1234") { answers.append($0) }
        XCTAssertEqual(answers, [false, false])
        XCTAssertNil(pairing.prompt)
    }

    func testSnapshotWaitsForConfirmationAndLinkSetup() {
        var wait = GlassesPairing.LinkWait()
        XCTAssertTrue(wait.shouldWait(elapsed: .seconds(3), status: .idle))
        XCTAssertTrue(wait.shouldWait(elapsed: .seconds(25), status: .awaitingConfirmation))
        XCTAssertTrue(wait.shouldWait(elapsed: .seconds(40), status: .pairing))
        XCTAssertTrue(wait.shouldWait(elapsed: .seconds(45), status: .paired))
        XCTAssertFalse(wait.shouldWait(elapsed: .seconds(51), status: .paired))
    }

    func testMissingPairingEventsCannotWaitForever() {
        var wait = GlassesPairing.LinkWait()
        XCTAssertFalse(wait.shouldWait(elapsed: .seconds(10), status: .idle))
        XCTAssertFalse(wait.shouldWait(elapsed: .seconds(80), status: .pairing))
    }
}
