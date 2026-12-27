import Foundation

// Wire references: mumble-voip/mumble, src/{Connection.cpp,Mumble.proto,
// MumbleProtocol.{h,cpp},PacketDataStream.h}. TCP uses a six-byte BE header.
// Control messages use protobuf. Type 1 carries a *raw* audio datagram.
enum MumbleWireError: Error { case malformed }

struct MumbleFrame: Equatable {
    enum Kind: UInt16 {
        case version = 0, tunnel = 1, authenticate = 2, ping = 3, reject = 4, sync = 5
        case channelRemove = 6, channelState = 7, userRemove = 8, userState = 9
        case permissionDenied = 12, ignored = 65535
    }

    let kind: Kind
    let body: Data

    init(_ kind: Kind, _ body: Data) {
        self.kind = kind
        self.body = body
    }

    var encoded: Data {
        var type = kind.rawValue.bigEndian
        var length = UInt32(body.count).bigEndian
        var bytes = withUnsafeBytes(of: &type) { Data($0) }
        withUnsafeBytes(of: &length) { bytes.append(contentsOf: $0) }
        bytes.append(body)
        return bytes
    }

    struct Stream {
        private var pending = Data()

        mutating func append(_ bytes: Data) { pending.append(bytes) }

        mutating func next() throws -> MumbleFrame? {
            guard pending.count >= 6 else { return nil }
            let type = pending.prefix(2).reduce(UInt16(0)) { $0 << 8 | UInt16($1) }
            let size = pending.dropFirst(2).prefix(4).reduce(0) { $0 << 8 | Int($1) }
            guard size <= 0x7f_ffff else { throw MumbleWireError.malformed }
            guard pending.count >= size + 6 else { return nil }
            let body = Data(pending.dropFirst(6).prefix(size))
            pending.removeFirst(6 + size)
            return MumbleFrame(Kind(rawValue: type) ?? .ignored, body)
        }
    }
}

private struct ByteReader {
    var bytes: Data

    mutating func byte() throws -> UInt8 {
        guard let value = bytes.popFirst() else { throw MumbleWireError.malformed }
        return value
    }

    mutating func take(_ count: Int) throws -> Data {
        guard bytes.count >= count else { throw MumbleWireError.malformed }
        defer { bytes.removeFirst(count) }
        return bytes.prefix(count)
    }

    mutating func protobufNumber() throws -> UInt64 {
        var value: UInt64 = 0
        for shift in stride(from: 0, through: 63, by: 7) {
            let item = try byte()
            guard shift < 63 || item <= 1 else { throw MumbleWireError.malformed }
            value |= UInt64(item & 0x7f) << shift
            if item < 0x80 { return value }
        }
        throw MumbleWireError.malformed
    }

    // Mumble audio varints have a length prefix and big-endian suffix.
    // None of the audio fields we consume may be negative.
    mutating func audioNumber() throws -> UInt64 {
        let first = try byte()
        let count: Int
        let head: UInt8
        switch first {
        case 0...0x7f: return UInt64(first)
        case 0x80...0xbf: count = 1; head = first & 0x3f
        case 0xc0...0xdf: count = 2; head = first & 0x1f
        case 0xe0...0xef: count = 3; head = first & 0x0f
        case 0xf0...0xf3: count = 4; head = 0
        case 0xf4...0xf7: count = 8; head = 0
        default: throw MumbleWireError.malformed
        }
        return try take(count).reduce(UInt64(head)) { $0 << 8 | UInt64($1) }
    }
}

// Only single-valued fields of interest are retained. Skip unknown fields,
// including fixed32/fixed64 counters, without trusting the advertised lengths.
struct ControlFields {
    private var numbers: [UInt64: UInt64] = [:]
    private var strings: [UInt64: Data] = [:]

    init(_ payload: Data) throws {
        var input = ByteReader(bytes: payload)
        while !input.bytes.isEmpty {
            let key = try input.protobufNumber()
            let field = key >> 3
            guard (1...0x1fff_ffff).contains(field) else { throw MumbleWireError.malformed }
            switch key & 7 {
            case 0:
                let value = try input.protobufNumber()
                // Keep bounded storage, including ChannelState.can_enter (13).
                if field <= 13 { numbers[field] = value }
            case 1: _ = try input.take(8)
            case 2:
                let count = try input.protobufNumber()
                guard count <= input.bytes.count else { throw MumbleWireError.malformed }
                let bytes = try input.take(Int(count))
                if field <= 5 { strings[field] = bytes }
            case 5: _ = try input.take(4)
            default: throw MumbleWireError.malformed
            }
        }
    }

    func uint(_ field: UInt64) -> UInt32? { numbers[field].flatMap(UInt32.init(exactly:)) }
    func string(_ field: UInt64) -> String? { strings[field].flatMap { String(data: $0, encoding: .utf8) } }
}

struct ControlBody {
    private(set) var data = Data()

    private mutating func appendNumber(_ value: UInt64) {
        var remaining = value
        while remaining >= 0x80 {
            data.append(UInt8(remaining & 0x7f) | 0x80)
            remaining >>= 7
        }
        data.append(UInt8(remaining))
    }

    mutating func set(_ field: UInt64, _ value: UInt64) {
        appendNumber(field << 3)
        appendNumber(value)
    }

    mutating func set(_ field: UInt64, _ value: String) {
        appendNumber(field << 3 | 2)
        appendNumber(UInt64(value.utf8.count))
        data.append(contentsOf: value.utf8)
    }
}

enum OpusTunnel {
    private static let maximumDatagram = 1024 // MumbleProtocol.h: MAX_UDP_PACKET_SIZE

    private static func number(_ value: UInt32) -> Data {
        var big = value.bigEndian
        let bytes = withUnsafeBytes(of: &big) { Data($0) }
        switch value {
        case 0..<0x80: return Data([UInt8(value)])
        case 0..<0x4000: return Data([0x80 | bytes[2], bytes[3]])
        case 0..<0x20_0000: return Data([0xc0 | bytes[1], bytes[2], bytes[3]])
        case 0..<0x1000_0000: return Data([0xe0 | bytes[0], bytes[1], bytes[2], bytes[3]])
        default: return Data([0xf0]) + bytes
        }
    }

    static func send(_ packet: Data, sequence: UInt32, end: Bool) -> MumbleFrame? {
        guard packet.count < maximumDatagram, end || !packet.isEmpty else { return nil }
        // Some receivers ignore zero-length Opus packets. A 20 ms silence
        // frame carries the terminator if the capture tap has already stopped.
        let audio = packet.isEmpty ? Data([0xf8, 0xff, 0xfe]) : packet
        var bytes = Data([0x80]) // Opus, target 0 (normal channel speech).
        bytes.append(number(sequence))
        bytes.append(number(UInt32(audio.count) | (end ? 0x2000 : 0)))
        guard bytes.count + audio.count <= maximumDatagram else { return nil }
        bytes.append(audio)
        return MumbleFrame(.tunnel, bytes)
    }

    static func receive(_ body: Data) throws -> (session: UInt32, data: Data, end: Bool)? {
        guard body.count <= maximumDatagram else { throw MumbleWireError.malformed }
        var reader = ByteReader(bytes: body)
        guard try reader.byte() >> 5 == 4 else { return nil }
        guard let session = UInt32(exactly: try reader.audioNumber()) else { throw MumbleWireError.malformed }
        _ = try reader.audioNumber() // Frame number. The TLS tunnel delivers in order.
        let flags = try reader.audioNumber()
        guard flags < 0x4000 else { throw MumbleWireError.malformed }
        let audio = try reader.take(Int(flags & 0x1fff))
        // Optional three-float position follows audio and must not reach the decoder.
        guard reader.bytes.isEmpty || reader.bytes.count == 12 else { throw MumbleWireError.malformed }
        return (session, Data(audio), flags & 0x2000 != 0)
    }
}
