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
