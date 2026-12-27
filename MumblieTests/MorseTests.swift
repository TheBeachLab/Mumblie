import AVFAudio
import XCTest
@testable import Mumblie

@MainActor private final class SilentMonitor: MorseOutput {
    var count = 0
    var audible = false
    var stopped = false
    func play(_ samples: [Float]) {
        count += 1
        if samples.contains(where: { abs($0) > 0.1 }) { audible = true }
    }
    func stop() { stopped = true }
}

final class MorseTests: XCTestCase {
    func testAlphabetTimingAndWordBoundaries() {
        XCTAssertEqual(MorseCode.Message("SOS").notation, "... --- ...")
        XCTAssertEqual(MorseCode.Message("  e t   ").units, [true] + Array(repeating: false, count: 7) + [true, true, true])
        XCTAssertEqual(MorseCode.Message("A").units, [true, false, true, true, true])
        XCTAssertEqual(MorseCode.Message("EE").units, [true, false, false, false, true])
        XCTAssertEqual(MorseCode.Message("Pingüino, mañana!").text, "PINGUINO, MAÑANA!")
        XCTAssertEqual(MorseCode.Message("X🐱🐱").unsupported, "🐱")
        for speed in MorseCode.speeds {
            let input = "ABCDEFGHIJKLMNOPQRSTUVWXYZ Ñ 0123456789 ?!/.@=+-"
            var reader = MorseReader(wpm: speed)
            for frame in MorseCode.Message(input).frames(wpm: speed) {
                reader.tick(frame)
                reader.tick(frame)
            }
            reader.finish()
            XCTAssertEqual(reader.text, input)
        }
    }

    func testManualTimingAndPath() {
        var reader = MorseReader(wpm: 10)
        func run(_ on: Bool, _ windows: Int) { for _ in 0..<windows { reader.tick(on) } }
        run(true, 7); run(false, 12)
        XCTAssertEqual(reader.path, ".")
        XCTAssertEqual(reader.preview, "E")
        run(true, 28); run(false, 30)
        XCTAssertEqual(reader.path, ".-")
        XCTAssertEqual(reader.text, "A")
        run(false, 40); run(true, 34); reader.finish()
        XCTAssertEqual(reader.text, "A T")
    }

    func testOpusRoundTripAtAllSpeedsWithSplitWindows() throws {
        for speed in MorseCode.speeds {
            var detector = MorseDetector(wpm: speed)
            var oscillator = MorseOscillator()
            let encoder = try OpusEncoder()
            let decoder = try OpusDecoder()
            let message = MorseCode.Message("SOS 73")
            for on in message.frames(wpm: speed) {
                var packet = Data()
                try oscillator.render(on).withUnsafeBufferPointer { block in
                    try encoder.append(block) { packet = $0 }
                }
                guard let pcm = try decoder.decode(packet), let data = pcm.floatChannelData?[0] else { continue }
                let n = Int(pcm.frameLength)
                detector.feed(UnsafeBufferPointer(start: data, count: min(n, 133)))
                if n > 133 { detector.feed(UnsafeBufferPointer(start: data + 133, count: n - 133)) }
            }
            detector.finish()
            XCTAssertEqual(detector.reader.text, message.text, "\(speed) WPM")
        }
    }

    func testFrequencySelectivityAndSpeedTracking() {
        var detector = MorseDetector(wpm: 15)
        let offFrequency = (0..<960).map { Float(0.27 * sin(2 * Double.pi * 950 * Double($0) / 48_000)) }
        for _ in 0..<20 { offFrequency.withUnsafeBufferPointer { detector.feed($0) } }
        detector.finish()
        XCTAssertEqual(detector.reader.text, "")
        var oscillator = MorseOscillator()
        for state in MorseCode.Message("HELLO").frames(wpm: 12) {
            let samples = zip(oscillator.render(state), offFrequency).map { $0 + 0.15 * $1 }
            samples.withUnsafeBufferPointer { detector.feed($0) }
        }
        detector.finish()
        XCTAssertEqual(detector.reader.text, "HELLO")
        XCTAssertEqual(detector.reader.estimatedWPM, 12)
    }

    @MainActor func testPracticeWithoutConnectionAndLocalPreview() async throws {
        let radio = Radio(station: Station())
        radio.sceneChanged(.active)
        let desk = radio.morse
        let monitor = SilentMonitor()
        desk.makeOutput = { offline in XCTAssertTrue(offline); return monitor }
        desk.select(.practice)
        desk.mark(dash: false)
        XCTAssertFalse(desk.transmitting)
        radio.toggleShortcut()
        XCTAssertFalse(radio.talking)
        XCTAssertFalse(desk.running)
        desk.select(.encode)
        desk.draft = String(repeating: "0", count: 90)
        XCTAssertFalse(desk.valid)
        desk.draft = "E"
        desk.encode(send: true)
        XCTAssertFalse(desk.running)
        desk.encode(send: false)
        XCTAssertTrue(desk.running)
        XCTAssertFalse(desk.transmitting)
        for _ in 0..<40 where desk.running { try await Task.sleep(for: .milliseconds(25)) }
        XCTAssertEqual(desk.reader.text, "E")
        XCTAssertTrue(monitor.audible)
        XCTAssertTrue(monitor.stopped)
        XCTAssertEqual(desk.progress, 1)
        XCTAssertFalse(radio.online)
    }

    @MainActor func testMuteChannelChangeAndBackgroundCancelTone() {
        let client = MumbleClient()
        let radio = Radio(station: Station(), client: client, audio: RadioAudio())
        defer { radio.disconnect() }
        radio.sceneChanged(.active)
        client.onEvent?(.connected)
        let desk = radio.morse
        desk.makeOutput = { _ in SilentMonitor() }
        desk.select(.manual)
        desk.manual(down: true)
        XCTAssertTrue(desk.transmitting)
        radio.press(.touch)
        XCTAssertFalse(radio.talking)
        client.onEvent?(.canSpeak(false))
        XCTAssertFalse(desk.running)
        desk.manual(down: true)
        XCTAssertFalse(desk.transmitting)
        client.onEvent?(.canSpeak(true))
        desk.select(.encode)
        desk.draft = "SOS"
        desk.encode(send: true)
        XCTAssertTrue(desk.transmitting)
        client.onEvent?(.channels([], current: 1))
        XCTAssertFalse(desk.running)
        desk.encode(send: true)
        radio.sceneChanged(.inactive)
        XCTAssertFalse(desk.transmitting)
        desk.encode(send: true)
        XCTAssertFalse(desk.running)
        radio.sceneChanged(.active)
        desk.select(.practice)
        desk.manual(down: true)
        XCTAssertTrue(desk.running)
        XCTAssertFalse(desk.transmitting)
        desk.select(nil)
        XCTAssertFalse(desk.running)
    }

    @MainActor func testIsolatedDecodingPerParticipant() throws {
        let client = MumbleClient()
        let radio = Radio(station: Station(), client: client, audio: RadioAudio())
        defer { radio.disconnect() }
        radio.sceneChanged(.active)
        client.onEvent?(.connected)
        client.onEvent?(.users([1: "One", 2: "Two"]))
        radio.morse.select(.receive)
        var a = MorseOscillator(), b = MorseOscillator()
        let first = MorseCode.Message("A").frames(wpm: 15)
        let second = MorseCode.Message("N").frames(wpm: 15)
        func feed(_ block: [Float], id: UInt32) throws {
            let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: VoiceFormat.pcm, frameCapacity: VoiceFormat.frames))
            buffer.frameLength = VoiceFormat.frames
            let floats = try XCTUnwrap(buffer.floatChannelData?[0])
            block.withUnsafeBufferPointer { floats.initialize(from: $0.baseAddress!, count: $0.count) }
            radio.morse.receive(buffer, from: id, end: false)
        }
        for (one, two) in zip(first, second) {
            try feed(a.render(one), id: 1)
            try feed(b.render(two), id: 2)
        }
        // The two letters end on the same tick. The second stream arrived last.
        XCTAssertEqual(radio.morse.sender, "Two")
        XCTAssertEqual(radio.morse.reader.text, "N")
        for frame in MorseCode.Message("E").frames(wpm: 15) {
            try feed(a.render(frame), id: 1)
        }
        XCTAssertEqual(radio.morse.sender, "One")
        XCTAssertEqual(radio.morse.reader.text, "AE")
        radio.morse.reset()
        XCTAssertTrue(radio.morse.reader.text.isEmpty)
    }

    @MainActor func testMorseOverLoopbackMumble() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let port = env["MUMBLIE_INTEROP_PORT"].flatMap(UInt16.init),
              let pin = env["MUMBLIE_INTEROP_PIN"] else { throw XCTSkip("Local Mumble echo required") }
        let client = MumbleClient()
        let radio = Radio(station: Station(), client: client, audio: RadioAudio())
        let partner = MumbleClient()
        let receiver = Radio(station: Station(), client: partner, audio: RadioAudio())
        defer { receiver.disconnect(); radio.disconnect() }
        for device in [radio, receiver] { device.sceneChanged(.active) }
        partner.onEvent?(.connected)
        receiver.morse.select(.receive)
        radio.morse.makeOutput = { _ in SilentMonitor() }
        let original = client.onEvent
        client.onEvent = { event in
            if case .voice = event { partner.onEvent?(event) } else { original?(event) }
        }
        client.connect(host: "127.0.0.1", port: port, username: "Radio\(Int.random(in: 10000...99999))",
                       password: "", fingerprint: pin)
        for _ in 0..<120 where !radio.online { try await Task.sleep(for: .milliseconds(25)) }
        XCTAssertTrue(radio.online)
        radio.morse.select(.encode)
        radio.morse.draft = "SOS"
        radio.morse.encode(send: true)
        for _ in 0..<240 where receiver.morse.reader.text != "SOS" || radio.morse.running {
            try await Task.sleep(for: .milliseconds(25))
        }
        XCTAssertEqual(receiver.morse.reader.text, "SOS")
        XCTAssertFalse(radio.morse.transmitting)
        XCTAssertFalse(radio.talking)
    }
}
