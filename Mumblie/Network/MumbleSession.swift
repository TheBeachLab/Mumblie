import Foundation

struct MumbleChannel: Identifiable, Hashable {
    let id: UInt32
    var name: String
    var canEnter = true
}

enum MumbleEvent: Equatable {
    case connected
    case disconnected(String)
    case untrusted(String)
    case channels([MumbleChannel], current: UInt32)
    case users([UInt32: String])
    case voice(session: UInt32, data: Data, end: Bool)
    case canSpeak(Bool)
    case message(String)
}

// State belongs to one TLS connection. ServerSync commits the initial snapshot;
// subsequent UserState and ChannelState messages only contain changed fields.
struct MumbleSession {
    private struct User {
        var name = ""
        var channel: UInt32 = 0
        var muted = false
        var suppressed = false
    }

    private var users: [UInt32: User] = [:]
    private var channels: [UInt32: MumbleChannel] = [:]
    private var ownID: UInt32?
    private var sequence: UInt32 = 0

    var synced: Bool { ownID != nil }

    private var currentUser: User? { ownID.flatMap { users[$0] } }
    private var currentChannel: UInt32 { currentUser?.channel ?? 0 }
    var muted: Bool { currentUser?.muted == true || currentUser?.suppressed == true }

    static func hello(username: String, password: String) -> [MumbleFrame] {
        var version = ControlBody()
        // 1.4 deliberately selects the pre-1.5 Opus wire format on newer servers as well.
        version.set(1, 0x010400)
        version.set(2, "Mumblie")
        version.set(3, "iOS")
        var credentials = ControlBody()
        credentials.set(1, username)
        if !password.isEmpty { credentials.set(2, password) }
        credentials.set(5, 1) // opus = true
        return [MumbleFrame(.version, version.data), MumbleFrame(.authenticate, credentials.data)]
    }

    static func ping(timestamp: UInt64) -> MumbleFrame {
        var ping = ControlBody()
        ping.set(1, timestamp)
        return MumbleFrame(.ping, ping.data)
    }

    func join(channelID: UInt32) -> MumbleFrame? {
        guard let ownID, channels[channelID]?.canEnter == true, currentChannel != channelID else { return nil }
        var state = ControlBody()
        state.set(1, UInt64(ownID))
        state.set(5, UInt64(channelID))
        return MumbleFrame(.userState, state.data)
    }

    mutating func speech(_ opus: Data, end: Bool) -> MumbleFrame? {
        guard synced, !muted, let frame = OpusTunnel.send(opus, sequence: sequence, end: end) else {
            return nil
        }
        // Capture emits 20 ms per packet. Mumble counts 10 ms frames.
        sequence &+= 2
        return frame
    }

    private var channelList: MumbleEvent {
        let list = channels.values.sorted { $0.id < $1.id }
        return .channels(list, current: currentChannel)
    }

    private var roster: MumbleEvent {
        let channel = currentChannel
        return .users(users.filter { $0.value.channel == channel }.mapValues(\.name))
    }

    mutating func handle(_ frame: MumbleFrame) throws -> [MumbleEvent] {
        switch frame.kind {
        case .reject:
            let rejection = try ControlFields(frame.body)
            let reason: String
            switch rejection.uint(1) {
            case 2: reason = String(localized: "El nombre de usuario no es válido.")
            case 3, 4: reason = String(localized: "Contraseña incorrecta.")
            case 5: reason = String(localized: "Ese nombre de usuario ya está en uso.")
            case 6: reason = String(localized: "El servidor está lleno.")
            case 7: reason = String(localized: "El servidor requiere un certificado de cliente.")
            default: reason = rejection.string(2) ?? String(localized: "El servidor rechazó la conexión.")
            }
            return [.disconnected(reason)]
        case .sync:
            guard !synced, let id = try ControlFields(frame.body).uint(1) else {
                throw MumbleWireError.malformed
            }
            ownID = id
            return [.connected, channelList, roster, .canSpeak(!muted)]
        case .channelState:
            let state = try ControlFields(frame.body)
            if let id = state.uint(1), let name = state.string(3) ?? channels[id]?.name {
                var room = channels[id] ?? MumbleChannel(id: id, name: name)
                room.name = name
                // ChannelState.can_enter is optional, and updates may omit the name.
                if let allowed = state.uint(13) { room.canEnter = allowed != 0 }
                guard channels[id] != room else { break }
                channels[id] = room
                if synced { return [channelList] }
            }
        case .channelRemove:
            if let id = try ControlFields(frame.body).uint(1) {
                channels.removeValue(forKey: id)
                if synced { return [channelList] }
            }
        case .userState:
            let state = try ControlFields(frame.body)
            guard let id = state.uint(1) else { break }
            let previous = currentChannel
            let wasMuted = muted
            var user = users[id] ?? User()
            if let name = state.string(3) { user.name = name }
            if let channel = state.uint(5) { user.channel = channel }
            if let mute = state.uint(6) { user.muted = mute != 0 }
            if let suppress = state.uint(8) { user.suppressed = suppress != 0 }
            users[id] = user
            if synced {
                var events = previous == currentChannel ? [roster] : [channelList, roster]
                if muted != wasMuted { events.append(.canSpeak(!muted)) }
                return events
            }
        case .userRemove:
            let state = try ControlFields(frame.body)
            guard let id = state.uint(1) else { break }
            if ownID == id { return [.disconnected(state.string(3) ?? String(localized: "El servidor cerró tu sesión."))] }
            users.removeValue(forKey: id)
            if synced { return [roster] }
        case .permissionDenied:
            let denial = try ControlFields(frame.body)
            return [.message(denial.string(4) ?? String(localized: "El servidor no permite esta acción."))]
        case .tunnel:
            // Drop individual invalid audio packets without tearing down the channel.
            guard synced, let audio = try? OpusTunnel.receive(frame.body) else { break }
            return [.voice(session: audio.session, data: audio.data, end: audio.end)]
        default: break
        }
        return []
    }
}
