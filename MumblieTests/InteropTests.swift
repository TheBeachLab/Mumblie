import AVFAudio
import XCTest
@testable import Mumblie

/// Opt in with TEST_RUNNER_MUMBLIE_INTEROP_PORT and TEST_RUNNER_MUMBLIE_INTEROP_PIN
/// on xcodebuild test. Use a loopback Mumble server with a self-signed certificate,
/// no password, and a second client named Echo that decodes and retransmits speech.
final class InteropTests: XCTestCase {
    @MainActor
    func testPinnedServerAndIndependentVoiceEcho() async throws {
        let environment = ProcessInfo.processInfo.environment
        guard let rawPort = environment["MUMBLIE_INTEROP_PORT"] else {
            throw XCTSkip("Set MUMBLIE_INTEROP_PORT and MUMBLIE_INTEROP_PIN for local interop.")
        }
        let port = try XCTUnwrap(UInt16(rawPort))
        let pin = try XCTUnwrap(environment["MUMBLIE_INTEROP_PIN"])
        let client = MumbleClient()
        let username = "Mumblie" + UUID().uuidString.prefix(8)
        defer { client.disconnect() }

        var firstEvent: MumbleEvent?
        client.onEvent = { firstEvent = $0 }
        client.connect(host: "127.0.0.1", port: port, username: username, password: "", fingerprint: nil)
        try await waitFor("self-signed certificate challenge") { firstEvent != nil }
        guard case .untrusted(let presented) = firstEvent else {
            return XCTFail("Expected a certificate challenge, received \(String(describing: firstEvent))")
        }
        guard presented == pin else { return XCTFail("Unexpected local server fingerprint") }

        let decoder = try OpusDecoder()
        let phase = 2 * Double.pi * 750 / 48_000
        var connected = false
        var channel: UInt32?
        var users: [UInt32: String] = [:]
        var matchingPackets = 0
        var failure: String?
        client.onEvent = { event in
            switch event {
            case .connected: connected = true
            case .channels(let list, let current): channel = list.first { $0.id == current }?.id
            case .users(let roster): users = roster
            case .disconnected(let reason): failure = reason
            case .untrusted: failure = "Server rejected after explicit pinning"
            case .voice(let id, let data, _) where users[id] == "Echo" && !data.isEmpty:
                do {
                    if let pcm = try decoder.decode(data), Self.amplitude(pcm, phase: phase) > 0.04 {
                        matchingPackets += 1
                    }
                } catch { failure = error.localizedDescription }
            default: break
            }
        }
        client.connect(host: "127.0.0.1", port: port, username: username, password: "", fingerprint: pin)
        try await waitFor("channel sync and Echo participant") {
            failure != nil || (connected && channel != nil && users.values.contains(username)
                              && users.values.contains("Echo"))
        }
        if let failure { return XCTFail(failure) }

        let encoder = try OpusEncoder()
        let samples = (0..<960).map { Float(0.20 * sin(phase * Double($0))) }
        // 750 Hz has exactly 15 periods per 20 ms packet, so consecutive buffers are continuous.
        for _ in 0..<12 {
            try samples.withUnsafeBufferPointer { block in
                try encoder.append(block) { client.sendOpus($0, end: false) }
            }
            try await Task.sleep(for: .milliseconds(20))
        }
        client.sendOpus(Data(), end: true)
        try await waitFor("three decoded 750 Hz packets from Echo") {
            failure != nil || matchingPackets >= 3
        }
        XCTAssertNil(failure)
        XCTAssertGreaterThanOrEqual(matchingPackets, 3)
    }

    private static func amplitude(_ pcm: AVAudioPCMBuffer, phase: Double) -> Double {
        guard let samples = pcm.floatChannelData?[0], pcm.frameLength > 0 else { return 0 }
        var real = 0.0
        var imaginary = 0.0
        for i in 0..<Int(pcm.frameLength) {
            real += Double(samples[i]) * cos(phase * Double(i))
            imaginary += Double(samples[i]) * sin(phase * Double(i))
        }
        return 2 * hypot(real, imaginary) / Double(pcm.frameLength)
    }

    @MainActor
    private func waitFor(_ stage: String, until done: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(6)
        while !done() {
            if ContinuousClock.now >= deadline {
                throw NSError(domain: "MumblieInterop", code: 1,
                              userInfo: [NSLocalizedDescriptionKey: "Timed out waiting for \(stage)"])
            }
            try await Task.sleep(for: .milliseconds(15))
        }
    }
}
