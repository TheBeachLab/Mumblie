import AVFAudio
import AudioToolbox
import Foundation

@MainActor
protocol RadioSound: AnyObject {
    var permission: AVAudioApplication.recordPermission { get }
    var onPCM: ((UInt32, AVAudioPCMBuffer) -> Void)? { get set }
    var onPacket: ((Data) -> Void)? { get set }
    var onError: ((String) -> Void)? { get set }
    func startListening() throws
    func startTransmitting() throws
    func stopTransmitting()
    func play(_ data: Data, session: UInt32, end: Bool)
    func stop()
}

@MainActor
final class RadioAudio: RadioSound {
    var permission: AVAudioApplication.recordPermission { AVAudioApplication.shared.recordPermission }
    var onPacket: ((Data) -> Void)?
    var onError: ((String) -> Void)?
    var onPCM: ((UInt32, AVAudioPCMBuffer) -> Void)?

    private let session = AVAudioSession.sharedInstance()
    private var observers: [NSObjectProtocol] = []
    private var listening = false
    private var microphone: Microphone?
    private var press: UInt64 = 0
    private var playback: Playback? {
        willSet { playback?.engine.stop() }
    }

    var activeSpeakers: Int { playback?.activeSpeakers ?? 0 }

    func startListening() throws {
        guard !listening else { return }
        try session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker, .allowBluetoothHFP])
        try? session.setPreferredSampleRate(VoiceFormat.pcm.sampleRate)
        try? session.setPreferredIOBufferDuration(0.01)
        try session.setActive(true)
        listening = true
        observeAudioSession()
    }

    func startTransmitting() throws {
        guard microphone == nil else { return }
        guard listening, AVAudioApplication.shared.recordPermission == .granted,
              session.isInputAvailable else { throw VoiceError.unavailable }
        press &+= 1
        let current = press
        microphone = try Microphone { [weak self] result in
            // A buffer may have finished encoding while a press was ending.
            guard let self, self.press == current, self.microphone != nil else { return }
            switch result {
            case .success(let packet): self.onPacket?(packet)
            case .failure(let error): self.fail(error.localizedDescription)
            }
        }
        // Half duplex prevents a remote voice from feeding back into the microphone.
        playback = nil
    }

    func stopTransmitting() {
        press &+= 1
        microphone = nil
    }

    func play(_ data: Data, session sender: UInt32, end: Bool) {
        guard listening, microphone == nil else { return }
        do {
            if !data.isEmpty, playback?.engine.isRunning != true {
                playback = try Playback()
            }
            playback?.receive(data, from: sender, end: end, onPCM: onPCM)
        } catch {
            fail(error.localizedDescription)
        }
    }

    func stop() {
        stopTransmitting()
        playback = nil
        guard listening else { return }
        listening = false
        observers.forEach(NotificationCenter.default.removeObserver)
        observers.removeAll()
        try? session.setActive(false, options: .notifyOthersOnDeactivation)
    }

    private func fail(_ message: String) {
        guard listening else { return }
        stop()
        onError?(message)
    }

    private func observeAudioSession() {
        let center = NotificationCenter.default
        observers = [
            center.addObserver(forName: AVAudioSession.interruptionNotification,
                               object: session, queue: .main) { [weak self] note in
                guard let value = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                      AVAudioSession.InterruptionType(rawValue: value) == .began else { return }
                MainActor.assumeIsolated {
                    self?.fail(String(localized: "Se ha interrumpido el audio. Vuelve a conectar la radio."))
                }
            },
            center.addObserver(forName: AVAudioSession.mediaServicesWereResetNotification,
                               object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.fail(String(localized: "iOS ha reiniciado el audio. Vuelve a conectar la radio."))
                }
            },
            center.addObserver(forName: AVAudioSession.routeChangeNotification,
                               object: session, queue: .main) { [weak self] note in
                guard let value = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt,
                      let reason = AVAudioSession.RouteChangeReason(rawValue: value),
                      reason == .oldDeviceUnavailable || reason == .newDeviceAvailable else { return }
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.playback = nil
                    if self.microphone != nil {
                        self.fail(String(localized: "Ha cambiado el micrófono. Vuelve a conectar la radio."))
                    }
                }
            }
        ]
    }
}

/// A dedicated audio queue exists only while PTT is down. Its serial callback runs off the
/// main and realtime threads, and Core Audio converts the current input route to mono 48 kHz.
private final class Microphone {
    private let queue: AudioQueueRef

    init(deliver: @escaping @MainActor (Result<Data, Error>) -> Void) throws {
        let encoder = try OpusEncoder()
        let worker = DispatchQueue(label: "Mumblie.Microphone", qos: .userInitiated)
        var audioQueue: AudioQueueRef?
        var description = VoiceFormat.pcm.streamDescription.pointee
        description.mFormatFlags &= ~kAudioFormatFlagIsNonInterleaved
        let status = AudioQueueNewInputWithDispatchQueue(&audioQueue, &description, 0, worker) {
            queue, buffer, _, _, _ in
            let count = Int(buffer.pointee.mAudioDataByteSize) / MemoryLayout<Float>.size
            let pointer = buffer.pointee.mAudioData.assumingMemoryBound(to: Float.self)
            do {
                try encoder.append(UnsafeBufferPointer(start: pointer, count: count)) { packet in
                    DispatchQueue.main.async { deliver(.success(packet)) }
                }
                try Microphone.check(AudioQueueEnqueueBuffer(queue, buffer, 0, nil))
            } catch {
                DispatchQueue.main.async { deliver(.failure(error)) }
            }
        }
        try Self.check(status)
        guard let audioQueue else { throw VoiceError.unavailable }
        queue = audioQueue
        for _ in 0..<4 {
            var buffer: AudioQueueBufferRef?
            let size = VoiceFormat.frames * description.mBytesPerFrame
            try Self.check(AudioQueueAllocateBuffer(queue, size, &buffer))
            guard let buffer else { throw VoiceError.unavailable }
            try Self.check(AudioQueueEnqueueBuffer(queue, buffer, 0, nil))
        }
        try Self.check(AudioQueueStart(queue, nil))
    }

    private static func check(_ status: OSStatus) throws {
        guard status == noErr else { throw VoiceError.microphone(status) }
    }

    deinit {
        AudioQueueStop(queue, true)
        AudioQueueDispose(queue, true)
    }
}

/// Keep a bounded pool of independent streams. Allocate audio hardware only on first speech.
@MainActor
private final class Playback {
    let engine = AVAudioEngine()
    private let streams = (0..<8).map { _ in Stream() }
    var activeSpeakers: Int { streams.count { $0.pending > 0 } }

    init() throws {
        for stream in streams {
            engine.attach(stream.node)
            engine.connect(stream.node, to: engine.mainMixerNode, format: VoiceFormat.pcm)
        }
        try engine.start()
    }

    func receive(_ data: Data, from sender: UInt32, end: Bool,
                 onPCM: ((UInt32, AVAudioPCMBuffer) -> Void)?) {
        let matching = streams.first { $0.sender == sender }
        if data.isEmpty {
            if end { matching?.decoder = nil }
            return
        }
        guard let stream = matching ?? streams.first(where: { $0.pending == 0 }) else { return }
        if stream.sender != sender {
            stream.sender = sender
            stream.decoder = nil
        }
        do {
            if stream.decoder == nil { stream.decoder = try OpusDecoder() }
            if let pcm = try stream.decoder?.decode(data) {
                onPCM?(sender, pcm)
                stream.enqueue(pcm)
            }
            if end { stream.decoder = nil }
        } catch {
            // A bad frame affects only the sender. Don't terminate a healthy radio connection.
            stream.decoder = nil
        }
    }

    @MainActor
    private final class Stream {
        let node = AVAudioPlayerNode()
        var sender: UInt32?
        var decoder: OpusDecoder?
        var pending: AVAudioFrameCount = 0
        private var generation: UInt64 = 0

        func enqueue(_ pcm: AVAudioPCMBuffer) {
            // Prefer current speech to unbounded delay after a TCP stall.
            if pending > 19_200 { // 400 ms
                generation &+= 1
                node.stop()
                pending = 0
            }
            let start = pending == 0
            let epoch = generation
            let count = pcm.frameLength
            pending += count
            node.scheduleBuffer(pcm, completionCallbackType: .dataPlayedBack) { [weak self] _ in
                DispatchQueue.main.async {
                    guard let self, self.generation == epoch else { return }
                    self.pending -= count
                    if self.pending == 0 { self.node.stop() }
                }
            }
            if start {
                let lead = AVAudioTime.hostTime(forSeconds: 0.04)
                node.play(at: AVAudioTime(hostTime: mach_absolute_time() + lead))
            }
        }
    }
}
