// OpenVision - GlassesPairing.swift
// Keep the one-time code in memory only while the user can act on it.

import Foundation
import Observation

@MainActor @Observable
final class GlassesPairing {
    struct Prompt: Identifiable {
        let id = UUID()
        let code: String
    }

    enum Status: Equatable {
        case idle, awaitingConfirmation, pairing, paired, fallback
    }

    // Pause a snapshot's short retry timer while the user is pairing. The SDK
    // falls back after 60s. Bound the wait even if its terminal event is lost.
    struct LinkWait {
        private var lastPending: Duration = .zero

        mutating func shouldWait(elapsed: Duration, status: Status) -> Bool {
            guard elapsed < .seconds(80) else { return false }
            if status == .awaitingConfirmation || status == .pairing { lastPending = elapsed }
            return elapsed - lastPending < .seconds(10)
        }
    }

    private(set) var prompt: Prompt?
    private(set) var status: Status = .idle
    var showingPrompt = false
    private var deviceID: String?
    private var respond: ((Bool) -> Void)?

    func begin(deviceID: String) {
        end()
        self.deviceID = deviceID
    }

    func request(deviceID: String, code: String, respond: @escaping (Bool) -> Void) {
        guard self.deviceID == deviceID else {
            respond(false)
            return
        }
        // Replayed updates must not confirm or cancel the pending handle twice.
        guard status == .idle else { return }
        self.respond = respond
        status = .awaitingConfirmation
        prompt = Prompt(code: code)
        showingPrompt = true
    }

    func answer(_ id: UUID, pair: Bool) {
        guard prompt?.id == id, let respond else { return }
        clearPrompt()
        status = pair ? .pairing : .fallback
        respond(pair)
    }

    func finish(deviceID: String, paired: Bool) {
        guard self.deviceID == deviceID,
              status == .awaitingConfirmation || status == .pairing else { return }
        clearPrompt()
        status = paired ? .paired : .fallback
    }

    func end() {
        let cancel = respond
        clearPrompt()
        deviceID = nil
        status = .idle
        cancel?(false)
    }

    private func clearPrompt() {
        showingPrompt = false
        prompt = nil
        respond = nil
    }
}
