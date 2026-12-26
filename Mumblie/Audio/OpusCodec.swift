import AVFAudio
import AudioToolbox
import Foundation

/// Mumble transports individual raw Opus packets, without an Ogg or CAF container.
enum VoiceFormat {
    static let frames: AVAudioFrameCount = 960 // 20 ms at 48 kHz
    static let pcm = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 1)!

    static func opus(framesPerPacket: UInt32) throws -> AVAudioFormat {
        var stream = AudioStreamBasicDescription()
        stream.mSampleRate = pcm.sampleRate
        stream.mFormatID = kAudioFormatOpus
        stream.mChannelsPerFrame = 1
        stream.mFramesPerPacket = framesPerPacket
        guard let format = AVAudioFormat(streamDescription: &stream) else { throw VoiceError.codec }
        return format
    }
}

enum VoiceError: LocalizedError {
    case codec
    case microphone(OSStatus)
    case unavailable

    var errorDescription: String? {
        switch self {
        case .codec: String(localized: "No se ha podido procesar el audio Opus.")
        case .microphone(let status): String(localized: "No se ha podido iniciar el micrófono (\(status)).")
        case .unavailable: String(localized: "No hay una entrada de audio disponible.")
        }
    }
}

private extension AVAudioConverter {
    /// Feed exactly one buffer. End-of-stream would flush codec state between packets.
    func process(_ input: AVAudioBuffer, into output: AVAudioBuffer) throws {
        var supplied = false
        var error: NSError?
        let status = convert(to: output, error: &error) { _, flag in
            guard !supplied else {
                flag.pointee = .noDataNow
                return nil
            }
            supplied = true
            flag.pointee = .haveData
            return input
        }
        if let error { throw error }
        guard supplied, status != .error else { throw VoiceError.codec }
    }
}

/// One encoder per press. Partial microphone buffers are accumulated, never padded with old speech.
final class OpusEncoder {
    private let converter: AVAudioConverter
    private let pcm: AVAudioPCMBuffer
    private let compressed: AVAudioCompressedBuffer

    init() throws {
        let format = try VoiceFormat.opus(framesPerPacket: VoiceFormat.frames)
        guard let converter = AVAudioConverter(from: VoiceFormat.pcm, to: format),
              let pcm = AVAudioPCMBuffer(pcmFormat: VoiceFormat.pcm, frameCapacity: VoiceFormat.frames)
        else { throw VoiceError.codec }
        converter.bitRate = 32_000
        self.converter = converter
        self.pcm = pcm
        compressed = AVAudioCompressedBuffer(format: format, packetCapacity: 1,
                                             maximumPacketSize: converter.maximumOutputPacketSize)
    }

    func append(_ samples: UnsafeBufferPointer<Float>, emit: (Data) -> Void) throws {
        guard let source = samples.baseAddress, let target = pcm.floatChannelData?[0] else { return }
        var offset = 0
        while offset < samples.count {
            let count = min(samples.count - offset, Int(pcm.frameCapacity - pcm.frameLength))
            (target + Int(pcm.frameLength)).update(from: source + offset, count: count)
            offset += count
            pcm.frameLength += AVAudioFrameCount(count)
            guard pcm.frameLength == pcm.frameCapacity else { continue }
            defer { pcm.frameLength = 0 }
            compressed.packetCount = 0
            compressed.byteLength = 0
            try converter.process(pcm, into: compressed)
            guard compressed.packetCount == 1, compressed.byteLength > 0 else { throw VoiceError.codec }
            emit(Data(bytes: compressed.data, count: Int(compressed.byteLength)))
        }
    }
}

/// Each sender has its own decoder state. A zero frame count accepts variable packet durations.
final class OpusDecoder {
    private let converter: AVAudioConverter
    private let compressed: AVAudioCompressedBuffer

    init() throws {
        let format = try VoiceFormat.opus(framesPerPacket: 0)
        guard let converter = AVAudioConverter(from: format, to: VoiceFormat.pcm) else {
            throw VoiceError.codec
        }
        self.converter = converter
        compressed = AVAudioCompressedBuffer(format: format, packetCapacity: 1,
                                             maximumPacketSize: 8_191)
    }

    func decode(_ packet: Data) throws -> AVAudioPCMBuffer? {
        guard !packet.isEmpty, packet.count <= compressed.maximumPacketSize,
              let description = compressed.packetDescriptions,
              let pcm = AVAudioPCMBuffer(pcmFormat: VoiceFormat.pcm, frameCapacity: 5_760)
        else { throw VoiceError.codec } // Opus allows up to 120 ms per packet.
        packet.copyBytes(to: compressed.data.assumingMemoryBound(to: UInt8.self), count: packet.count)
        compressed.byteLength = UInt32(packet.count)
        compressed.packetCount = 1
        description.pointee = AudioStreamPacketDescription(mStartOffset: 0, mVariableFramesInPacket: 0,
                                                          mDataByteSize: compressed.byteLength)
        try converter.process(compressed, into: pcm)
        return pcm.frameLength == 0 ? nil : pcm
    }
}
