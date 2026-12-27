import AVFAudio
import Foundation

/// A phase-aligned oscillator. 700 Hz is exactly 14 periods per 20 ms packet.
/// A short ramp on each edge avoids clicks without modulating held notes.
struct MorseOscillator {
    private static let wave = (0..<Int(VoiceFormat.frames)).map {
        Float(0.19 * sin(2 * Double.pi * MorseDetector.frequency * Double($0) / VoiceFormat.pcm.sampleRate))
    }
    private var wasOn = false

    mutating func render(_ keyed: Bool) -> [Float] {
        var samples = keyed ? Self.wave : [Float](repeating: 0, count: Self.wave.count)
        if wasOn != keyed {
            for i in 0..<120 {
                let ramp = Float(i) / 120
                samples[i] = Self.wave[i] * (keyed ? ramp : 1 - ramp)
            }
        }
        wasOn = keyed
        return samples
    }
}

@MainActor
protocol MorseOutput: AnyObject {
    func play(_ samples: [Float]) throws
    func stop()
}

/// The sidetone has its own output node. Never connect to the microphone or
/// reconfigure the full-duplex session owned by an online radio.
@MainActor
final class Sidetone: MorseOutput {
    private let engine = AVAudioEngine()
    private let node = AVAudioPlayerNode()
    private let offline: Bool

    init(offline: Bool) throws {
        self.offline = offline
        let session = AVAudioSession.sharedInstance()
        if offline {
            try session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
            try session.setActive(true)
        }
        engine.attach(node)
        engine.connect(node, to: engine.mainMixerNode, format: VoiceFormat.pcm)
        node.volume = 0.48
        do {
            try engine.start()
            // Starting the device may block while iOS negotiates an output route.
            // Prime it with silence before starting the Morse clock.
            try play(Array(repeating: 0, count: Int(VoiceFormat.frames)))
        } catch { stop(); throw error }
    }

    func play(_ samples: [Float]) throws {
        guard engine.isRunning,
              let pcm = AVAudioPCMBuffer(pcmFormat: VoiceFormat.pcm, frameCapacity: VoiceFormat.frames),
              let destination = pcm.floatChannelData?[0] else { throw VoiceError.codec }
        pcm.frameLength = VoiceFormat.frames
        samples.withUnsafeBufferPointer { block in
            if let base = block.baseAddress { destination.update(from: base, count: block.count) }
        }
        node.scheduleBuffer(pcm)
        if !node.isPlaying { node.play() }
    }

    func stop() {
        node.stop()
        engine.stop()
        if offline { try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation) }
    }
}
