import AVFAudio
import SwiftUI

@Observable @MainActor
final class MorseDesk {
    enum Mode: Int, CaseIterable {
        case manual, encode, receive, practice

        var title: LocalizedStringKey {
            switch self {
            case .manual: "Manual"
            case .encode: "Escribir"
            case .receive: "Recibir"
            case .practice: "Práctica"
            }
        }

        var icon: String {
            switch self {
            case .manual: "hand.tap.fill"
            case .encode: "keyboard"
            case .receive: "waveform"
            case .practice: "point.3.connected.trianglepath.dotted"
            }
        }
    }

    private(set) var mode: Mode?
    private(set) var wpm = 15
    private(set) var keyed = false
    private(set) var running = false
    private(set) var transmitting = false
    private(set) var progress = 0.0
    private(set) var sender: String?
    private(set) var reader = MorseReader(wpm: 15)
    var draft = ""
    var error: String?
    @ObservationIgnored weak var radio: Radio?
    @ObservationIgnored var makeOutput: (Bool) throws -> any MorseOutput = { try Sidetone(offline: $0) }
    @ObservationIgnored private var output: (any MorseOutput)?
    @ObservationIgnored private var encoder: OpusEncoder?
    @ObservationIgnored private var ticker: Task<Void, Never>?
    @ObservationIgnored private var held = false
    @ObservationIgnored private var minimumTicks = 0
    @ObservationIgnored private var ticksSinceDown = 0
    @ObservationIgnored private var keyReader = MorseReader(wpm: 15)
    @ObservationIgnored private var receivers: [UInt32: MorseDetector] = [:]
    @ObservationIgnored private var lastSender: UInt32?

    var message: MorseCode.Message { MorseCode.Message(draft) }
    var ticks: Int { 60 / wpm }
    var duration: Double { Double((message.units.count + 3) * ticks) / 50 }
    var valid: Bool { !message.units.isEmpty && message.unsupported.isEmpty && duration <= 60 }

    func select(_ newMode: Mode?) {
        guard mode != newMode else { return }
        radio?.release()
        reset()
        mode = newMode
        if newMode == nil { draft = "" }
    }

    func speed(_ newValue: Int) {
        guard !running, MorseCode.speeds.contains(newValue), wpm != newValue else { return }
        wpm = newValue
        reset()
    }

    func reset() {
        stop()
        error = nil
        receivers.removeAll()
        lastSender = nil
        sender = nil
        keyReader = MorseReader(wpm: wpm)
        reader = keyReader
        progress = 0
    }

    func manual(down: Bool, duration: TimeInterval = 0) {
        guard mode == .manual || mode == .practice else { return }
        if !down {
            guard held else { return }
            // Touch timestamps include time spent starting the audio route.
            // Cover only the missing packets, never replay the entire press.
            let requested = Int((min(max(duration, 0), 60) * 50).rounded())
            minimumTicks = max(minimumTicks, requested - ticksSinceDown)
            held = false
            return
        }
        guard !held, minimumTicks == 0 else { return }
        ticksSinceDown = 0
        held = true
        minimumTicks = 2
        if !running { start(plan: nil, send: mode == .manual) }
    }

    /// Discrete keys also make practice possible with VoiceOver or Switch Control.
    func mark(dash: Bool) {
        guard mode == .manual || mode == .practice, !held, minimumTicks == 0 else { return }
        minimumTicks = ticks * (dash ? 3 : 1)
        if !running { start(plan: nil, send: mode == .manual) }
    }

    func encode(send: Bool) {
        guard mode == .encode, !running, valid else { return }
        keyReader = MorseReader(wpm: wpm)
        reader = keyReader
        progress = 0
        start(plan: message.frames(wpm: wpm), send: send)
    }

    private func start(plan: [Bool]?, send: Bool) {
        guard let radio, radio.canUseMorse, !send || radio.canSendMorse else {
            held = false
            minimumTicks = 0
            return
        }
        error = nil
        do {
            output = try makeOutput(!radio.online)
            encoder = send ? try OpusEncoder() : nil
        } catch {
            self.error = error.localizedDescription
            stop()
            return
        }
        running = true
        transmitting = send
        ticker = Task { [weak self] in
            var oscillator = MorseOscillator()
            let origin = ContinuousClock.now
            var deadline = origin
            var silence = 0
            for index in 0..<3000 {
                do { try await Task.sleep(until: deadline, clock: .continuous) }
                catch { return }
                guard let self, !Task.isCancelled, self.running else { return }
                guard self.radio?.canUseMorse == true,
                      !send || self.radio?.canSendMorse == true else { self.stop(); return }
                // Never burst a backlog of tones after a stall.
                let now = ContinuousClock.now
                if now - origin >= .seconds(60) || now - deadline > .seconds(1) {
                    self.stop()
                    self.error = String(localized: "Se ha interrumpido la señal Morse.")
                    return
                }
                deadline = max(deadline + .milliseconds(20), now + .milliseconds(5))
                let on: Bool
                if let plan {
                    guard index < plan.count else { self.stop(completed: true); return }
                    on = plan[index]
                    if index.isMultiple(of: 5) { self.progress = Double(index) / Double(plan.count) }
                } else {
                    on = self.held || self.minimumTicks > 0
                    if self.held { self.ticksSinceDown += 1 }
                    self.minimumTicks = max(0, self.minimumTicks - 1)
                    silence = on ? 0 : silence + 1
                    if silence > 7 * self.ticks { self.stop(completed: true); return }
                }
                if self.keyed != on { self.keyed = on }
                // One network packet contains two detector windows.
                self.keyReader.tick(on)
                self.keyReader.tick(on)
                if !self.reader.matchesDisplay(self.keyReader) { self.reader = self.keyReader }
                do {
                    let samples = oscillator.render(on)
                    try self.output?.play(samples)
                    if let encoder = self.encoder {
                        try samples.withUnsafeBufferPointer { block in
                            try encoder.append(block) { self.radio?.sendMorse($0, end: false) }
                        }
                    }
                } catch {
                    self.stop()
                    self.error = error.localizedDescription
                    return
                }
            }
            self?.stop(completed: plan?.count == 3000)
            if plan == nil { self?.error = String(localized: "Transmisión detenida al llegar a un minuto.") }
        }
    }

    func stop(completed: Bool = false) {
        ticker?.cancel()
        ticker = nil
        held = false
        minimumTicks = 0
        keyed = false
        if running {
            keyReader.finish()
            reader = keyReader
            if mode == .encode { progress = completed ? 1 : 0 }
        }
        running = false
        if transmitting { radio?.sendMorse(Data(), end: true) }
        transmitting = false
        encoder = nil
        output?.stop()
        output = nil
    }

    func receive(_ buffer: AVAudioPCMBuffer?, from id: UInt32, end: Bool) {
        guard mode == .receive, radio?.online == true else { return }
        if receivers[id] == nil && receivers.count >= 8,
           let first = receivers.keys.first(where: { $0 != lastSender }) { receivers[first] = nil }
        var detector = receivers[id] ?? MorseDetector(wpm: wpm)
        if let buffer, let base = buffer.floatChannelData?[0] {
            detector.feed(UnsafeBufferPointer(start: base, count: Int(buffer.frameLength)))
        }
        if end { detector.finish() }
        receivers[id] = detector
        if detector.keyed || lastSender == id || (lastSender == nil && !detector.reader.text.isEmpty) {
            lastSender = id
            sender = radio?.users[id]
            if !reader.matchesDisplay(detector.reader) { reader = detector.reader }
            if keyed != detector.keyed { keyed = detector.keyed }
        }
    }
}
