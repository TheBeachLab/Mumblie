import AVFAudio
import XCTest
@testable import Mumblie

final class AudioTests: XCTestCase {
    func testRealOpusRoundTripAcrossPartialCaptureBuffers() throws {
        let encoder = try OpusEncoder()
        let decoder = try OpusDecoder()
        let frequency = 440.0
        let phase = 2 * Double.pi * frequency / 48_000
        // Splitting on irregular hardware boundaries must still emit 20 ms per Mumble packet.
        let input = (0..<(960 * 20 + 211)).map { Float(0.35 * sin(phase * Double($0))) }
        var packets: [Data] = []
        for offset in stride(from: 0, to: input.count, by: 512) {
            let slice = input[offset..<min(offset + 512, input.count)]
            try slice.withUnsafeBufferPointer { block in
                try encoder.append(block) { packets.append($0) }
            }
        }
        XCTAssertEqual(packets.count, 20)
        var samples = [Float]()
        for (index, packet) in packets.enumerated() {
            XCTAssertTrue((1...1_275).contains(packet.count))
            let pcm = try XCTUnwrap(decoder.decode(packet))
            XCTAssertEqual(pcm.format.sampleRate, 48_000)
            XCTAssertEqual(pcm.format.channelCount, 1)
            if index > 0 { XCTAssertEqual(pcm.frameLength, 960) } // The decoder trims its priming delay.
            let channel = try XCTUnwrap(pcm.floatChannelData?[0])
            samples.append(contentsOf: UnsafeBufferPointer(start: channel, count: Int(pcm.frameLength)))
        }
        // Detect the input frequency independently of codec phase delay.
        var real = 0.0
        var imaginary = 0.0
        for (i, sample) in samples.enumerated() {
            real += Double(sample) * cos(phase * Double(i))
            imaginary += Double(sample) * sin(phase * Double(i))
        }
        XCTAssertGreaterThan(2 * hypot(real, imaginary) / Double(samples.count), 0.20)
    }

    func testRejectsEmptyOrOversizedVoicePayload() throws {
        let decoder = try OpusDecoder()
        XCTAssertThrowsError(try decoder.decode(Data()))
        XCTAssertThrowsError(try decoder.decode(Data(repeating: 0, count: 8_192)))
    }

    @MainActor
    func testCannotStartCaptureWhenDisconnected() {
        let audio = RadioAudio()
        XCTAssertThrowsError(try audio.startTransmitting())
        audio.stopTransmitting()
        audio.stop()
    }

    #if targetEnvironment(simulator)
    @MainActor
    func testTwoSpeakersAndInterruptionWithoutMicrophone() throws {
        let audio = RadioAudio()
        var interruptions = [String]()
        audio.onError = { interruptions.append($0) }
        audio.onPacket = { _ in XCTFail("Playback must never transmit") }
        try audio.startListening()
        defer { audio.stop() }

        let encoder = try OpusEncoder()
        var silence: Data?
        try Array(repeating: Float.zero, count: 960).withUnsafeBufferPointer {
            try encoder.append($0) { silence = $0 }
        }
        let packet = try XCTUnwrap(silence)
        audio.play(packet, session: 11, end: false)
        audio.play(packet, session: 12, end: true)
        XCTAssertTrue(interruptions.isEmpty, interruptions.joined())
        XCTAssertEqual(audio.activeSpeakers, 2)

        NotificationCenter.default.post(
            name: AVAudioSession.interruptionNotification, object: AVAudioSession.sharedInstance(),
            userInfo: [AVAudioSessionInterruptionTypeKey: AVAudioSession.InterruptionType.began.rawValue]
        )
        XCTAssertEqual(interruptions.count, 1)
        XCTAssertThrowsError(try audio.startTransmitting())
        audio.play(packet, session: 11, end: false)
        XCTAssertEqual(audio.activeSpeakers, 0)
    }
    #endif
}
