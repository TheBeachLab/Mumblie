import AVFAudio
import SwiftUI

@MainActor
@Observable
final class Radio {
    static let shared = Radio()
    let morse = MorseDesk()

    enum Link { case off, connecting, online }
    enum Panel: Int, Identifiable {
        case settings, channels
        var id: Int { rawValue }
    }
    enum Trigger { case touch, shortcut }

    private(set) var link: Link = .off
    private(set) var savedStation: Station
    private var guestStation: Station?
    private var openingRoom: PublicRoom?
    var station: Station { guestStation ?? savedStation }
    private(set) var channels: [MumbleChannel] = []
    private(set) var pendingChannelID: UInt32?
    private(set) var channelID: UInt32 = 0
    private(set) var users: [UInt32: String] = [:]
    private(set) var speaker: String?
    private(set) var canSpeak = true
    private(set) var trigger: Trigger?
    private(set) var beganAt: Date?
    var panel: Panel? {
        didSet { if panel != nil { release(); morse.stop() } }
    }
    var notice: String?
    var certificate: String?
    private(set) var previousPin: String?

    @ObservationIgnored private let client: MumbleClient
    @ObservationIgnored private let audio: any RadioSound
    @ObservationIgnored private var moveTimeout: Task<Void, Never>?
    @ObservationIgnored private var timeout: Task<Void, Never>?
    @ObservationIgnored private var speakerTimeout: Task<Void, Never>?
    @ObservationIgnored private var lastSpeaker: UInt32?
    @ObservationIgnored private var foreground = false

    var canUseMorse: Bool {
        foreground && !talking && panel == nil && certificate == nil && notice == nil && link != .connecting
    }
    var canSendMorse: Bool { canUseMorse && online && canSpeak && openingRoom == nil && pendingChannelID == nil }

    func sendMorse(_ packet: Data, end: Bool) {
        guard online, morse.transmitting, end || canSendMorse else { return }
        client.sendOpus(packet, end: end)
    }

    var online: Bool { link == .online }
    var talking: Bool { trigger != nil }
    var channel: MumbleChannel? { channels.first { $0.id == channelID } }
    var number: String {
        guard let index = channels.firstIndex(where: { $0.id == channelID }) else { return "– –" }
        return String(format: "%02d", index + 1)
    }

    convenience init(station: Station = Station.load()) {
        self.init(station: station, client: MumbleClient(), audio: RadioAudio())
    }

    init(station: Station, client: MumbleClient, audio: any RadioSound) {
        self.savedStation = station
        self.client = client
        self.audio = audio
        morse.radio = self
        audio.onPCM = { [weak self] id, pcm in self?.morse.receive(pcm, from: id, end: false) }
        client.onEvent = { [weak self] in self?.receive($0) }
        audio.onPacket = { [weak self] packet in
            guard let self, self.online, self.talking else { return }
            self.client.sendOpus(packet, end: false)
        }
        audio.onError = { [weak self] error in
            self?.disconnect()
            self?.notice = error
        }
    }

    func sceneChanged(_ phase: ScenePhase) {
        foreground = phase == .active
        if !foreground { release(); morse.stop() }
        // An ordinary Mumble server cannot wake a suspended iOS app via APNs.
        if phase == .background { disconnect() }
        UIApplication.shared.isIdleTimerDisabled = foreground && online
    }

    func power() {
        guard link == .off else { disconnect(); return }
        guard station.valid else { panel = .settings; return }
        connect()
    }

    func saveAndConnect(_ updated: Station, password: String) throws {
        let saved = updated.normalized
        guard saved.valid else { return }
        try RadioKeychain.put(password, for: "pass/" + saved.account)
        try saved.save()
        savedStation = saved
        panel = nil
        connect()
    }

    func connectAsGuest(to room: PublicRoom, alias: String) {
        let guest = room.server.guest(alias: alias)
        guard guest.valid, room.server.rooms.contains(room.name) else { return }
        panel = nil
        disconnect()
        notice = nil
        certificate = nil
        previousPin = nil
        guestStation = guest
        openingRoom = room
        link = .connecting
        // Guest mode never sends saved credentials, even on a matching account.
        // Require system TLS trust and respect any stricter pin already saved.
        do {
            let pin = try RadioKeychain.get("pin/" + guest.endpoint) ?? guest.verifiedPin
            client.connect(host: guest.host, port: room.server.port, username: guest.username,
                           password: "", fingerprint: pin, requireSystemTrust: true)
        } catch {
            disconnect()
            notice = error.localizedDescription
        }
    }

    private func connect() {
        disconnect()
        notice = nil
        certificate = nil
        do {
            previousPin = try RadioKeychain.get("pin/" + station.endpoint) ?? station.verifiedPin
            let password = try RadioKeychain.get("pass/" + station.account) ?? ""
            guard let port = UInt16(station.port), station.valid else { panel = .settings; return }
            link = .connecting
            client.connect(host: station.host, port: port, username: station.username,
                           password: password, fingerprint: previousPin)
        } catch { notice = error.localizedDescription }
    }

    func acceptCertificate(_ pin: String) {
        do {
            try RadioKeychain.put(pin, for: "pin/" + station.endpoint)
            connect()
        } catch { notice = error.localizedDescription }
    }

    func disconnect() {
        morse.reset()
        release()
        clearSpeaker()
        client.disconnect()
        audio.stop()
        link = .off
        guestStation = nil
        openingRoom = nil
        users = [:]
        channels = []
        clearMove()
        channelID = 0
        canSpeak = true
        UIApplication.shared.isIdleTimerDisabled = false
        if panel == .channels { panel = nil }
    }

    func join(_ id: UInt32) {
        guard online, !talking, !morse.running, pendingChannelID == nil else { return }
        panel = nil
        guard id != channelID, channels.contains(where: { $0.id == id && $0.canEnter }) else { return }
        // Keep the mic closed until the server confirms the new destination.
        pendingChannelID = id
        moveTimeout = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(10)) } catch { return }
            self?.disconnect()
            self?.notice = String(localized: "El servidor no ha confirmado el cambio de canal.")
        }
        client.join(channelID: id)
    }

    private func clearMove() {
        moveTimeout?.cancel()
        moveTimeout = nil
        pendingChannelID = nil
    }

    func step(_ delta: Int) {
        let available = channels.filter { $0.canEnter || $0.id == channelID }
        guard let i = available.firstIndex(where: { $0.id == channelID }), available.count > 1 else { return }
        join(available[(i + available.count + delta) % available.count].id)
    }

    private func enterPublicRoom(_ room: PublicRoom) {
        guard let target = room.resolve(in: channels),
              pendingChannelID == nil || pendingChannelID == target else {
            disconnect()
            notice = String(localized: "El canal público no está disponible. Elige otro canal.")
            return
        }
        if target == channelID {
            openingRoom = nil
        } else if pendingChannelID == nil {
            join(target)
        }
    }

    private func receive(_ event: MumbleEvent) {
        switch event {
        case .connected:
            do {
                try audio.startListening()
                link = .online
                UIApplication.shared.isIdleTimerDisabled = foreground
            } catch {
                disconnect()
                notice = error.localizedDescription
            }
        case .disconnected(let reason):
            disconnect()
            notice = reason
        case .untrusted(let presented):
            let isGuest = guestStation != nil
            disconnect()
            if isGuest {
                notice = String(localized: "No se pudo verificar el certificado del servidor público.")
            } else {
                certificate = presented
            }
        case .channels(let list, let current):
            if pendingChannelID == current { clearMove() }
            if current != channelID {
                morse.reset()
                release()
                clearSpeaker()
            }
            channels = list
            channelID = current
            if let openingRoom { enterPublicRoom(openingRoom) }
        case .users(let present):
            users = present
        case .voice(let id, let data, let end):
            guard online, !talking, !morse.running, morse.mode != .practice else { return }
            audio.play(data, session: id, end: end)
            if end { morse.receive(nil, from: id, end: true) }
            guard online, !data.isEmpty || lastSpeaker == id else { return }
            if !data.isEmpty {
                lastSpeaker = id
                speaker = users[id] ?? String(localized: "Voz")
            }
            speakerTimeout?.cancel()
            speakerTimeout = Task { [weak self] in
                do { try await Task.sleep(for: .milliseconds(end ? 280 : 800)) } catch { return }
                self?.clearSpeaker()
            }
        case .canSpeak(let allowed):
            canSpeak = allowed
            if !allowed { release(); if morse.transmitting { morse.stop() } }
        case .message(let text):
            if openingRoom != nil { disconnect() }
            morse.stop()
            clearMove()
            release()
            notice = text
        }
    }

    private func clearSpeaker() {
        speakerTimeout?.cancel()
        speakerTimeout = nil
        lastSpeaker = nil
        speaker = nil
    }

    func toggleShortcut() {
        if morse.mode != nil { morse.stop(); return }
        if talking { release(); return }
        if link == .off { power(); return }
        press(.shortcut)
    }

    func press(_ source: Trigger) {
        if trigger == .shortcut && source == .touch { release(); return }
        guard morse.mode == nil, foreground, panel == nil, notice == nil, certificate == nil,
              !talking, online, openingRoom == nil, pendingChannelID == nil else { return }
        guard canSpeak else { notice = String(localized: "Solo puedes escuchar en este canal."); return }
        switch audio.permission {
        case .granted: break
        case .undetermined:
            // A permission sheet cancels the gesture. Never open the mic after a delayed grant.
            Task { [weak self] in
                let allowed = await AVAudioApplication.requestRecordPermission()
                if !allowed { self?.showMicrophoneHelp() }
            }
            return
        default:
            showMicrophoneHelp()
            return
        }
        do {
            try audio.startTransmitting()
            clearSpeaker()
            trigger = source
            beganAt = Date()
            timeout = Task { [weak self] in
                do { try await Task.sleep(for: .seconds(60)) } catch { return }
                self?.release()
                self?.notice = String(localized: "Transmisión detenida al llegar a un minuto.")
            }
        } catch { notice = error.localizedDescription }
    }

    private func showMicrophoneHelp() {
        notice = String(localized: "Activa el micrófono en Ajustes → Apps → Mumblie para poder hablar.")
    }

    func release() {
        guard talking else { return }
        timeout?.cancel()
        timeout = nil
        trigger = nil
        beganAt = nil
        audio.stopTransmitting()
        client.sendOpus(Data(), end: true)
    }
}
