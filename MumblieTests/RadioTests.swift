import AVFAudio
import XCTest
@testable import Mumblie

@MainActor
private final class TestSound: RadioSound {
    var permission = AVAudioApplication.recordPermission.granted
    var onPacket: ((Data) -> Void)?
    var onError: ((String) -> Void)?
    var onPCM: ((UInt32, AVAudioPCMBuffer) -> Void)?
    var starts = 0
    var capturing = false
    func startListening() throws {}
    func startTransmitting() throws { starts += 1; capturing = true }
    func stopTransmitting() { capturing = false }
    func play(_ data: Data, session: UInt32, end: Bool) {}
    func stop() { stopTransmitting() }
}

final class RadioTests: XCTestCase {
    @MainActor private func setupRadio() -> (Radio, MumbleClient, TestSound) {
        let client = MumbleClient()
        let audio = TestSound()
        let radio = Radio(station: Station(), client: client, audio: audio)
        radio.sceneChanged(.active)
        client.onEvent?(.connected)
        client.onEvent?(.channels([MumbleChannel(id: 0, name: "A"), MumbleChannel(id: 1, name: "B")], current: 0))
        return (radio, client, audio)
    }

    @MainActor func testActionButtonTogglesAndTouchCanAlwaysStopIt() {
        let (radio, _, audio) = setupRadio()
        defer { radio.disconnect() }
        radio.toggleShortcut()
        XCTAssertTrue(audio.capturing)
        radio.toggleShortcut()
        XCTAssertFalse(audio.capturing)
        radio.toggleShortcut()
        radio.press(.touch)
        XCTAssertFalse(audio.capturing)
        XCTAssertEqual(audio.starts, 2)
    }

    @MainActor func testHoldIsIdempotentAndLosingFocusClosesTheMicrophone() {
        let (radio, _, audio) = setupRadio()
        defer { radio.disconnect() }
        radio.press(.touch)
        radio.press(.touch)
        XCTAssertEqual(audio.starts, 1)
        radio.release()
        XCTAssertFalse(audio.capturing)
        radio.press(.touch)
        radio.sceneChanged(.inactive)
        XCTAssertFalse(audio.capturing)
        radio.toggleShortcut()
        XCTAssertFalse(audio.capturing)
        radio.sceneChanged(.active)
        XCTAssertFalse(audio.capturing)
        radio.sceneChanged(.background)
        XCTAssertFalse(radio.online)
    }

    @MainActor func testNoSpeechUntilTheMoveIsConfirmedAndMuteCutsTransmission() {
        let (radio, client, audio) = setupRadio()
        defer { radio.disconnect() }
        radio.join(1)
        radio.press(.touch)
        XCTAssertFalse(audio.capturing)
        client.onEvent?(.channels(radio.channels, current: 1))
        radio.press(.touch)
        XCTAssertTrue(audio.capturing)
        client.onEvent?(.canSpeak(false))
        XCTAssertFalse(audio.capturing)
        radio.toggleShortcut()
        XCTAssertFalse(audio.capturing)
    }

    @MainActor func testPermissionAndAudioFailure() {
        let (radio, _, audio) = setupRadio()
        defer { radio.disconnect() }
        audio.permission = .denied
        radio.press(.touch)
        XCTAssertEqual(audio.starts, 0)
        XCTAssertNotNil(radio.notice)
        radio.notice = nil
        audio.permission = .granted
        radio.toggleShortcut()
        audio.onError?("Interrupción")
        XCTAssertFalse(audio.capturing)
        XCTAssertFalse(radio.online)
        XCTAssertEqual(radio.notice, "Interrupción")
    }

    @MainActor func testArrowsSkipLockedChannelsInBothDirections() {
        let (radio, client, _) = setupRadio()
        defer { radio.disconnect() }
        let list = [MumbleChannel(id: 0, name: "Base"),
                    MumbleChannel(id: 1, name: "Staff", canEnter: false),
                    MumbleChannel(id: 2, name: "Taller")]
        client.onEvent?(.channels(list, current: 0))
        radio.join(1)
        XCTAssertNil(radio.pendingChannelID)
        radio.step(1)
        XCTAssertEqual(radio.pendingChannelID, 2)
        client.onEvent?(.channels(list, current: 2))
        radio.step(-1)
        XCTAssertEqual(radio.pendingChannelID, 0)
    }

    func testPublicRoomsUseLiveIDsAndRejectAmbiguousOrUnavailableChannels() {
        let servers = PublicServer.suggestions
        XCTAssertGreaterThanOrEqual(servers.count, 2)
        XCTAssertEqual(Set(servers.map(\.id)).count, servers.count)
        for server in servers {
            XCTAssertFalse(server.guest(alias: "  ").valid)
            XCTAssertEqual(server.guest(alias: " Guest ").username, "Guest")
            XCTAssertFalse(server.rooms.isEmpty)
            for name in server.rooms {
                let room = PublicRoom(server: server, name: name)
                let first = MumbleChannel(id: 8, name: name)
                let moved = MumbleChannel(id: 99, name: name)
                XCTAssertEqual(room.resolve(in: [first]), 8)
                XCTAssertEqual(room.resolve(in: [moved]), 99)
                XCTAssertNil(room.resolve(in: [first, moved]))
                XCTAssertNil(room.resolve(in: [MumbleChannel(id: 8, name: "Lobby")]))
                XCTAssertNil(room.resolve(in: [MumbleChannel(id: 8, name: name, canEnter: false)]))
            }
        }
    }

    @MainActor func testGuestWaitsForChannelBeforePTTAndLeavesSavedStationIntact() {
        let (radio, client, audio) = setupRadio()
        defer { radio.disconnect() }
        let original = radio.savedStation
        // All events are injected on the same actor before network callbacks can run.
        let server = PublicServer(name: "Loopback", host: "127.0.0.1", port: 64738, rooms: ["Taller"],
                                  info: URL(string: "https://example.com")!)
        let room = PublicRoom(server: server, name: "Taller")
        let channels = [MumbleChannel(id: 0, name: "Base"), MumbleChannel(id: 42, name: "Taller")]
        radio.connectAsGuest(to: room, alias: "Visitor")
        XCTAssertEqual(radio.station, server.guest(alias: "Visitor"))
        client.onEvent?(.connected)
        radio.press(.touch)
        XCTAssertFalse(audio.capturing)
        XCTAssertFalse(radio.canSendMorse)
        client.onEvent?(.channels(channels, current: 0))
        XCTAssertEqual(radio.pendingChannelID, 42)
        radio.press(.touch)
        XCTAssertFalse(audio.capturing)
        client.onEvent?(.channels(channels, current: 42))
        XCTAssertNil(radio.pendingChannelID)
        XCTAssertTrue(radio.canSendMorse)
        radio.press(.touch)
        XCTAssertTrue(audio.capturing)
        radio.disconnect()
        XCTAssertEqual(radio.station, original)
        radio.connectAsGuest(to: room, alias: "Visitor")
        client.onEvent?(.connected)
        client.onEvent?(.channels([channels[0]], current: 0))
        XCTAssertEqual(radio.link, .off)
        XCTAssertNotNil(radio.notice)
        XCTAssertEqual(radio.station, original)
        radio.connectAsGuest(to: room, alias: "Visitor")
        client.onEvent?(.untrusted("untrusted"))
        XCTAssertEqual(radio.link, .off)
        XCTAssertNil(radio.certificate)
        XCTAssertNotNil(radio.notice)
        XCTAssertEqual(radio.station, original)
    }

    #if targetEnvironment(simulator)
    @MainActor func testGuestAccessToPublicServersWhenRequested() async throws {
        guard ProcessInfo.processInfo.environment["MUMBLIE_VERIFY_PUBLIC"] == "1" else {
            throw XCTSkip("Opt in to one silent guest connection per suggested server.")
        }
        for server in PublicServer.suggestions {
            let audio = TestSound()
            let radio = Radio(station: Station(), client: MumbleClient(), audio: audio)
            defer { radio.disconnect() }
            radio.sceneChanged(.active)
            let room = PublicRoom(server: server, name: try XCTUnwrap(server.rooms.last))
            radio.connectAsGuest(to: room, alias: "Radio" + UUID().uuidString.prefix(8))
            let deadline = ContinuousClock.now.advanced(by: .seconds(25))
            while radio.link != .off && radio.channel?.name != room.name && ContinuousClock.now < deadline {
                try await Task.sleep(for: .milliseconds(50))
            }
            XCTAssertTrue(radio.online, server.name)
            XCTAssertEqual(radio.channel?.name, room.name, server.name)
            XCTAssertNil(radio.pendingChannelID)
            for name in server.rooms {
                XCTAssertNotNil(PublicRoom(server: server, name: name).resolve(in: radio.channels), name)
            }
            XCTAssertEqual(audio.starts, 0)
        }
    }
    #endif

    func testCredentialsAndCertificateAreBoundToTheirDestination() {
        let saved = Station(host: "radio.example", port: "64738", username: "Nombre")
        let pin = String(repeating: "AB", count: 32)
        XCTAssertEqual(saved.matchingPin(host: "radio.example", port: "64738", fingerprint: pin), pin)
        XCTAssertNil(saved.matchingPin(host: "other.example", port: "64738", fingerprint: pin))
        XCTAssertNil(saved.matchingPin(host: "radio.example", port: "64739", fingerprint: pin))
        XCTAssertNil(saved.matchingPin(host: "radio.example", port: "64738", fingerprint: ""))
        XCTAssertNotEqual(saved.account, Station(host: "radio.example", port: "64738", username: "Otro").account)
        XCTAssertNotEqual(saved.account, Station(host: "radio.example", port: "64739", username: "Nombre").account)
        XCTAssertTrue(saved.valid)
        XCTAssertFalse(Station(port: "0", username: "Nombre").valid)
        XCTAssertFalse(Station(host: "https://example.com", username: "Nombre").valid)
        XCTAssertFalse(Station(username: "  ").normalized.valid)
    }
}
