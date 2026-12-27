import Foundation

/// ITU-R M.1677 timing. One tick is one 20 ms Mumble packet.
enum MorseCode {
    static let speeds = [6, 10, 12, 15, 20]
    static let signals: [Character: String] = [
        "A": ".-", "B": "-...", "C": "-.-.", "D": "-..", "E": ".", "F": "..-.",
        "G": "--.", "H": "....", "I": "..", "J": ".---", "K": "-.-", "L": ".-..",
        "M": "--", "N": "-.", "O": "---", "P": ".--.", "Q": "--.-", "R": ".-.",
        "S": "...", "T": "-", "U": "..-", "V": "...-", "W": ".--", "X": "-..-",
        "Y": "-.--", "Z": "--..", "Ñ": "--.--",
        "0": "-----", "1": ".----", "2": "..---", "3": "...--", "4": "....-",
        "5": ".....", "6": "-....", "7": "--...", "8": "---..", "9": "----.",
        ".": ".-.-.-", ",": "--..--", "?": "..--..", "!": "-.-.--", "/": "-..-.",
        ":": "---...", "'": ".----.", "-": "-....-", "=": "-...-", "+": ".-.-.",
        "(": "-.--.", ")": "-.--.-", "@": ".--.-.", "&": ".-...", "\"": ".-..-."
    ]
    static let letters = Dictionary(uniqueKeysWithValues: signals.map { ($1, $0) })

    static func visible(_ code: String) -> String {
        code.replacingOccurrences(of: ".", with: "•").replacingOccurrences(of: "-", with: "−")
    }

    struct Message {
        let text: String
        let notation: String
        let unsupported: String
        let units: [Bool]

        init(_ input: String) {
            var words: [[String]] = []
            var plain: [String] = []
            var invalid = ""
            for word in input.uppercased().split(whereSeparator: \.isWhitespace) {
                var codes: [String] = []
                var normalized = ""
                for char in word {
                    let folded = char == "Ñ" ? "Ñ" : String(char).folding(options: .diacriticInsensitive, locale: nil)
                    guard folded.count == 1, let key = folded.first, let signal = signals[key] else {
                        if !invalid.contains(char) { invalid.append(char) }
                        continue
                    }
                    codes.append(signal)
                    normalized.append(key)
                }
                if !codes.isEmpty { words.append(codes); plain.append(normalized) }
            }
            unsupported = invalid
            text = plain.joined(separator: " ")
            notation = words.map { $0.joined(separator: " ") }.joined(separator: " / ")
            var pattern: [Bool] = []
            for (w, word) in words.enumerated() {
                if w > 0 { pattern += repeatElement(false, count: 7) }
                for (i, code) in word.enumerated() {
                    if i > 0 { pattern += repeatElement(false, count: 3) }
                    for (j, mark) in code.enumerated() {
                        if j > 0 { pattern.append(false) }
                        pattern += repeatElement(true, count: mark == "." ? 1 : 3)
                    }
                }
            }
            units = pattern
        }

        func frames(wpm: Int) -> [Bool] {
            let ticks = 60 / wpm
            // Leave room for the Opus encoder's lookahead and the final character.
            return units.flatMap { Array(repeating: $0, count: ticks) } + Array(repeating: false, count: 3 * ticks)
        }
    }
}

/// A running transcript. Times are measured in 10 ms audio blocks, not network arrival times.
struct MorseReader {
    private(set) var text = ""
    private(set) var pattern = ""
    private(set) var lastCode = ""
    private(set) var history = ""
    private var tone = 0
    private var gap = 0
    private var separate = false
    private var unit: Double
    private let adaptive: Bool

    init(wpm: Int, adaptive: Bool = false) {
        unit = 120 / Double(wpm)
        self.adaptive = adaptive
    }

    var estimatedWPM: Int { Int((120 / unit).rounded()) }
    var liveCode: String {
        guard tone >= 3 else { return pattern }
        return pattern + (Double(tone) >= unit * 2 ? "-" : ".")
    }
    var path: String { liveCode.isEmpty ? lastCode : liveCode }
    func matchesDisplay(_ other: Self) -> Bool {
        liveCode == other.liveCode && text == other.text && history == other.history &&
            lastCode == other.lastCode && estimatedWPM == other.estimatedWPM
    }
    var preview: String {
        guard !liveCode.isEmpty else { return text }
        return text + String(MorseCode.letters[liveCode] ?? "·")
    }

    mutating func tick(_ keyed: Bool) {
        if keyed {
            if tone == 0, separate {
                if !text.isEmpty {
                    text.append(" ")
                    history += " / "
                }
                separate = false
            }
            tone += 1
            gap = 0
            return
        }
        if tone > 0 {
            defer { tone = 0 }
            if tone >= 3 && (!adaptive || Double(tone) < unit * 5.5) {
                let dash = Double(tone) >= unit * 2
                if adaptive {
                    let measured = Double(tone) / (dash ? 3 : 1)
                    if (5...21).contains(measured) { unit = 0.72 * unit + 0.28 * measured }
                }
                if pattern.count < 7 { pattern.append(dash ? "-" : ".") }
            }
        }
        gap += 1
        if Double(gap) >= 2.2 * unit { finishLetter() }
        if Double(gap) >= 5 * unit { separate = true }
    }

    mutating func finish() {
        tick(false)
        finishLetter()
        separate = true
    }

    private mutating func finishLetter() {
        guard !pattern.isEmpty else { return }
        if !history.isEmpty && !history.hasSuffix(" ") { history.append(" ") }
        history = String((history + pattern).suffix(128))
        text.append(MorseCode.letters[pattern] ?? "?")
        text = String(text.suffix(160))
        lastCode = pattern
        pattern = ""
    }
}

/// Phase-independent, normalized energy at 700 Hz. Reject broadband speech and
/// silence. Buffer boundaries can split a window, including on 2.5 ms Opus frames.
struct MorseDetector {
    static let frequency = 700.0
    private static let coefficient = 2 * cos(2 * Double.pi * frequency / 48_000)
    private var q1 = 0.0, q2 = 0.0, energy = 0.0
    private var count = 0
    private(set) var reader: MorseReader
    private(set) var keyed = false

    init(wpm: Int) { reader = MorseReader(wpm: wpm, adaptive: true) }

    mutating func feed(_ samples: UnsafeBufferPointer<Float>) {
        for sample in samples {
            let x = Double(sample)
            let next = x + Self.coefficient * q1 - q2
            q2 = q1
            q1 = next
            energy += x * x
            count += 1
            if count == 480 {
                let power = q1 * q1 + q2 * q2 - Self.coefficient * q1 * q2
                keyed = energy > 0.012 && 2 * power > 480 * energy * (keyed ? 0.49 : 0.67)
                reader.tick(keyed)
                q1 = 0; q2 = 0; energy = 0; count = 0
            }
        }
    }

    mutating func finish() {
        reader.finish()
        keyed = false
        q1 = 0; q2 = 0; energy = 0; count = 0
    }
}
