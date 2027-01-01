// OpenVision - FrameChangeTests.swift
// Gating for the continuous live-vision loop: frame-difference and speak-worthiness thresholds.

import XCTest
@testable import OpenVision

final class FrameChangeTests: XCTestCase {

    // MARK: - Pixel difference

    func testIdenticalThumbnailsAreZero() {
        let a: [UInt8] = [10, 200, 55, 0, 255]
        XCTAssertEqual(FrameChange.difference(a, a), 0)
    }

    func testMaximallyDifferentThumbnailsAreOne() {
        XCTAssertEqual(FrameChange.difference([0, 0, 0], [255, 255, 255]), 1)
    }

    func testLengthMismatchIsTreatedAsFullyDifferent() {
        // A resolution change must never read as "same scene".
        XCTAssertEqual(FrameChange.difference([1, 2, 3], [1, 2]), 1)
        XCTAssertEqual(FrameChange.difference([], []), 1)
    }

    func testSmallNoiseStaysUnderSceneThreshold() {
        // ±5 gray levels everywhere ≈ BT compression flicker — must not trigger inference.
        let base = [UInt8](repeating: 128, count: 256)
        let noisy = base.map { UInt8(Int($0) + 5) }
        XCTAssertFalse(FrameChange.isNewScene(base, noisy))
    }

    func testLargeChangeCrossesSceneThreshold() {
        // Half the view changing brightness strongly = head turn / new subject.
        let base = [UInt8](repeating: 40, count: 256)
        var moved = base
        for i in 0..<128 { moved[i] = 200 }
        XCTAssertTrue(FrameChange.isNewScene(base, moved))
    }

    // MARK: - Description similarity

    func testRephrasingScoresHigh() {
        let s = FrameChange.similarity("a man sitting at a desk", "a man at a desk")
        XCTAssertGreaterThan(s, FrameChange.spokenSimilarityThreshold)
    }

    func testNewSubjectScoresLow() {
        let s = FrameChange.similarity("a man sitting at a desk", "a coffee mug on a wooden table")
        XCTAssertLessThan(s, FrameChange.spokenSimilarityThreshold)
    }

    func testCaseAndPunctuationIgnored() {
        XCTAssertEqual(FrameChange.similarity("A red car.", "a RED car"), 1)
    }

    // MARK: - Speak gate

    func testFirstDescriptionAlwaysSpoken() {
        XCTAssertTrue(FrameChange.isWorthSpeaking("a man at a desk", lastSpoken: nil))
        XCTAssertTrue(FrameChange.isWorthSpeaking("a man at a desk", lastSpoken: ""))
    }

    func testRephraseOfSameSceneIsNotSpoken() {
        XCTAssertFalse(FrameChange.isWorthSpeaking(
            "a person sitting at a desk with a laptop",
            lastSpoken: "a man sitting at a desk using a laptop"))
    }

    func testGenuinelyNewSceneIsSpoken() {
        XCTAssertTrue(FrameChange.isWorthSpeaking(
            "a hallway with a red fire extinguisher",
            lastSpoken: "a man sitting at a desk using a laptop"))
    }
}

final class LiveVideoFrameSamplerTests: XCTestCase {
    private let still = [UInt8](repeating: 80, count: 256)
    private let jpeg = Data([1])
    private let origin = ContinuousClock.now

    private func cameraTime(_ tick: Int) -> ContinuousClock.Instant {
        origin.advanced(by: .nanoseconds(Int64(tick) * 1_000_000_000 / 30))
    }

    func testStaticSceneInspectionsAndRefreshAtEveryConfiguredRate() {
        for fps in [1, 2, 5] {
            var sampler = LiveVideoFrameSampler()
            var inspections = 0
            var attempts = 0
            var admissions = [Int]()
            for tick in 0..<300 {
                let frame = sampler.select(
                    now: cameraTime(tick), interval: .seconds(1) / fps,
                    thumbnail: { inspections += 1; return self.still },
                    encode: { attempts += 1; return self.jpeg })
                if frame != nil { admissions.append(tick) }
            }
            XCTAssertEqual(inspections, 10 * fps)
            XCTAssertEqual(attempts, 2)
            XCTAssertEqual(admissions, [0, 150])
        }
    }

    func testFiveFPSBoundaryIsExactToTheNanosecond() {
        var sampler = LiveVideoFrameSampler()
        var inspections = 0
        func offer(_ ns: Int64, gray: UInt8) -> Data? {
            sampler.select(now: origin.advanced(by: .nanoseconds(ns)), interval: .seconds(1) / 5,
                           thumbnail: { inspections += 1; return [gray] }, encode: { self.jpeg })
        }
        XCTAssertNotNil(offer(0, gray: 0))
        XCTAssertNil(offer(199_999_999, gray: 255))
        XCTAssertNotNil(offer(200_000_000, gray: 255))
        XCTAssertEqual(inspections, 2)
    }

    func testGradualChangeAccumulatesAgainstLastAdmission() {
        var sampler = LiveVideoFrameSampler()
        let admitted = (0...4).filter { tick in
            sampler.select(now: origin.advanced(by: .seconds(tick)), interval: .seconds(1),
                           thumbnail: { [UInt8(40 + tick * 10)] }, encode: { self.jpeg }) != nil
        }
        XCTAssertEqual(admitted, [0, 4])
    }

    func testDetailNeedsStrongContrastInOneCell() {
        var sampler = LiveVideoFrameSampler()
        let deltas: [UInt8] = [0, 5, 96, 127, 128]
        let admitted = deltas.indices.filter { tick in
            var image = still
            image[22] += deltas[tick]
            XCTAssertFalse(FrameChange.isNewScene(still, image))
            return sampler.select(now: origin.advanced(by: .seconds(tick)), interval: .seconds(1),
                                  thumbnail: { image }, encode: { self.jpeg }) != nil
        }
        XCTAssertEqual(admitted, [0, 4])
    }

    func testSingleCellBrighteningSkips127AndAdmits128() {
        XCTAssertFalse(admitsSingleCellChange(from: 0, to: 127))
        XCTAssertTrue(admitsSingleCellChange(from: 0, to: 128))
    }

    func testSingleCellDarkeningSkips127AndAdmits128() {
        XCTAssertFalse(admitsSingleCellChange(from: 255, to: 128))
        XCTAssertTrue(admitsSingleCellChange(from: 255, to: 127))
    }

    private func admitsSingleCellChange(from start: UInt8, to end: UInt8) -> Bool {
        var sampler = LiveVideoFrameSampler()
        var pixels = [UInt8](repeating: start, count: 256)
        XCTAssertNotNil(sampler.select(now: origin, interval: .seconds(1),
                                       thumbnail: { pixels }, encode: { self.jpeg }))
        pixels[22] = end
        return sampler.select(now: origin.advanced(by: .seconds(1)), interval: .seconds(1),
                              thumbnail: { pixels }, encode: { self.jpeg }) != nil
    }

    func testFailedJPEGLeavesSlotAndReferenceAlone() {
        var sampler = LiveVideoFrameSampler()
        let changed = [UInt8](repeating: 200, count: still.count)
        func offer(_ time: Duration, _ pixels: [UInt8], _ data: Data?) -> Data? {
            sampler.select(now: origin.advanced(by: time), interval: .seconds(1),
                           thumbnail: { pixels }, encode: { data })
        }
        XCTAssertNotNil(offer(.zero, still, jpeg))
        XCTAssertNil(offer(.seconds(1), changed, nil))
        XCTAssertNil(offer(.milliseconds(1010), still, jpeg))    // Still matches the last successful JPEG.
        XCTAssertNil(offer(.milliseconds(2100), changed, nil))
        XCTAssertNotNil(offer(.milliseconds(2110), changed, jpeg))
    }

    func testSceneSwitchWaitsForNextSlotAndResetAdmitsImmediately() {
        var sampler = LiveVideoFrameSampler()
        func offer(_ time: Duration, _ gray: UInt8) -> Data? {
            sampler.select(now: origin.advanced(by: time), interval: .seconds(1),
                           thumbnail: { [gray] }, encode: { Data([gray]) })
        }
        XCTAssertNotNil(offer(.zero, 20))
        XCTAssertNil(offer(.seconds(1), 20))
        XCTAssertNil(offer(.milliseconds(1100), 180))
        XCTAssertEqual(offer(.seconds(2), 180), Data([180]))
        sampler.reset()
        XCTAssertNotNil(offer(.milliseconds(2010), 180))
    }

    func testMissingThumbnailFallsBackToFPSAndClearsReference() {
        var sampler = LiveVideoFrameSampler()
        let black = [UInt8](repeating: 0, count: 256)
        let images: [[UInt8]?] = [black, nil, nil, black, black]
        let admitted = images.indices.filter { tick in
            sampler.select(now: origin.advanced(by: .seconds(tick)), interval: .seconds(1),
                           thumbnail: { images[tick] }, encode: { self.jpeg }) != nil
        }
        XCTAssertEqual(admitted, [0, 1, 2, 3])
    }

    func testRepeatedConversionFailuresRespectFPSWhileBlackFramesAreDeduplicated() {
        func admissions(_ thumbnail: [UInt8]?) -> [Int] {
            var sampler = LiveVideoFrameSampler()
            return (0..<90).filter { tick in
                sampler.select(now: cameraTime(tick), interval: .milliseconds(500),
                               thumbnail: { thumbnail }, encode: { self.jpeg }) != nil
            }
        }
        XCTAssertEqual(admissions(nil), [0, 15, 30, 45, 60, 75])
        XCTAssertEqual(admissions([UInt8](repeating: 0, count: 256)), [0])
    }
}

@MainActor
final class LiveVideoServiceTests: XCTestCase {
    private var now = ContinuousClock.now
    private var messages = [[String: Any]]()
    private var inspections = 0
    private var attempts = 0

    private func offer(_ service: any LiveVideoService, gray: UInt8 = 80) -> Task<Void, Never>? {
        service.sendVideoFrame(
            thumbnail: { self.inspections += 1; return [gray] },
            encodeJPEG: { self.attempts += 1; return Data([UInt8(self.attempts)]) })
    }

    func testGeminiAllowsVideoDuringSpeechAndResetsBetweenSessions() async {
        let service = GeminiLiveService(videoClock: { self.now }, videoFPS: { 2 },
                                        videoTransport: { self.messages.append($0) })
        await offer(service)?.value
        XCTAssertEqual(inspections, 0)
        XCTAssertEqual(attempts, 0)

        service.connectionState = .connected
        service.isModelSpeaking = true
        await offer(service)?.value
        now += .milliseconds(490)
        await offer(service)?.value
        XCTAssertEqual(inspections, 1)
        now += .milliseconds(10)
        await offer(service)?.value
        XCTAssertEqual(inspections, 2)
        XCTAssertEqual(attempts, 1)
        XCTAssertEqual(messages.count, 1)
        let input = messages.first?["realtimeInput"] as? [String: Any]
        let video = input?["video"] as? [String: String]
        XCTAssertEqual(video?["data"], "AQ==")

        await service.disconnect()
        service.connectionState = .connected
        await offer(service)?.value
        XCTAssertEqual(messages.count, 2)
    }

    func testOpenAISkipsSpeechAndDisconnectionBeforeInspectingOrEncoding() async {
        let service = OpenAIRealtimeService(videoClock: { self.now }, videoFPS: { 1 },
                                            videoTransport: { self.messages.append($0) })
        await offer(service)?.value
        service.connectionState = .connected
        service.isModelSpeaking = true
        await offer(service)?.value
        XCTAssertEqual(inspections, 0)
        XCTAssertEqual(attempts, 0)
        XCTAssertTrue(messages.isEmpty)

        service.isModelSpeaking = false
        await offer(service)?.value
        now += .seconds(1)
        await offer(service)?.value
        XCTAssertEqual(inspections, 2)
        XCTAssertEqual(attempts, 1)
        XCTAssertEqual(messages.count, 1)
        let item = messages.first?["item"] as? [String: Any]
        let content = item?["content"] as? [[String: String]]
        XCTAssertEqual(content?.first?["image_url"], "data:image/jpeg;base64,AQ==")

        await service.disconnect()
        service.connectionState = .connected
        await offer(service)?.value
        XCTAssertEqual(messages.count, 2)
    }

    func testTransportFailureWaitsForNextSlotAndUsesFreshJPEG() async {
        let service = GeminiLiveService(videoClock: { self.now }, videoFPS: { 5 }) { message in
            self.messages.append(message)
            if self.messages.count <= 2 { throw URLError(.networkConnectionLost) }
        }
        service.connectionState = .connected
        for _ in 0..<2 {
            await offer(service)?.value
            now += .nanoseconds(199_999_999)
            XCTAssertNil(offer(service))
            now += .nanoseconds(1)
        }
        await offer(service)?.value
        now += .milliseconds(200)
        await offer(service)?.value

        let payloads = messages.compactMap { message -> String? in
            let input = message["realtimeInput"] as? [String: Any]
            return (input?["video"] as? [String: String])?["data"]
        }
        XCTAssertEqual(payloads, ["AQ==", "Ag==", "Aw=="])
        XCTAssertEqual(inspections, 4)
        XCTAssertEqual(attempts, 3)
    }

    func testQueuedFrameCannotRunInReplacementSession() async {
        let service = OpenAIRealtimeService(videoClock: { self.now }, videoFPS: { 1 },
                                            videoTransport: { self.messages.append($0) })
        service.connectionState = .connected
        let pending = offer(service)
        // No suspension before reset, so the first task is still waiting for MainActor.
        service.resetVideoSampling()
        await pending?.value
        XCTAssertTrue(messages.isEmpty)
        await offer(service)?.value
        XCTAssertEqual(messages.count, 1)
        XCTAssertEqual(attempts, 2)
    }

    func testOpenAIRechecksSpeechBeforeTransmission() async {
        let service = OpenAIRealtimeService(videoClock: { self.now }, videoFPS: { 1 },
                                            videoTransport: { self.messages.append($0) })
        service.connectionState = .connected
        let pending = offer(service)
        service.isModelSpeaking = true
        await pending?.value
        XCTAssertTrue(messages.isEmpty)
        service.isModelSpeaking = false
        XCTAssertNil(offer(service))
        now += .seconds(1)
        await offer(service)?.value
        XCTAssertEqual(messages.count, 1)
    }

    func testLateFailureCannotInvalidateNewerAdmission() async {
        await checkLateFailure(reconnect: false)
    }

    func testLateFailureCannotInvalidateNewSessionAtSameInstant() async {
        await checkLateFailure(reconnect: true)
    }

    private func checkLateFailure(reconnect: Bool) async {
        weak var active: OpenAIRealtimeService?
        let service = OpenAIRealtimeService(videoClock: { self.now }, videoFPS: { 1 }) { message in
            self.messages.append(message)
            guard self.messages.count == 1, let active else { return }

            // Complete the second send before reporting the failure of the first.
            if reconnect {
                await active.disconnect()
                active.connectionState = .connected
            } else {
                self.now += .seconds(1)
            }
            await self.offer(active, gray: 200)?.value
            throw URLError(.networkConnectionLost)
        }
        active = service
        service.connectionState = .connected
        await offer(service)?.value
        XCTAssertEqual(messages.count, 2)
        now += .seconds(1)
        await offer(service, gray: 200)?.value
        XCTAssertEqual(inspections, 3)
        XCTAssertEqual(messages.count, 2)
    }
}
