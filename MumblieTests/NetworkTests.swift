import Foundation
import XCTest
@testable import Mumblie

final class NetworkTests: XCTestCase {
    private let channels = [
        MumbleChannel(id: 0, name: "Root"),
        MumbleChannel(id: 7, name: "Radio")
    ]

    func testSplitHeaderSplitPayloadAndMultipleFramesInOneRead() throws {
        var stream = MumbleFrame.Stream()
        stream.append(Data([0, 5, 0, 0, 0]))
        XCTAssertNil(try stream.next())
        stream.append(Data([2, 8]))
        XCTAssertNil(try stream.next())
        stream.append(Data([42, 0, 3, 0, 0, 0, 0]))
        XCTAssertEqual(try stream.next(), MumbleFrame(.sync, Data([8, 42])))
        XCTAssertEqual(try stream.next(), MumbleFrame(.ping, Data()))
        XCTAssertNil(try stream.next())
    }

    func testRejectOversizedFrameAndInvalidControlFields() {
        var stream = MumbleFrame.Stream()
        stream.append(Data([0, 1, 0, 0x80, 0, 0]))
        XCTAssertThrowsError(try stream.next())
        XCTAssertThrowsError(try ControlFields(Data([8, 0x80])))
        XCTAssertThrowsError(try ControlFields(Data([10, 4, 97, 98])))
        XCTAssertThrowsError(try ControlFields(Data([0])))
        XCTAssertThrowsError(try ControlFields(Data([8] + Array(repeating: 0xff, count: 10))))
        XCTAssertThrowsError(try ControlFields(Data([10] + Array(repeating: 0xff, count: 9) + [1])))
    }

    func testVersionAndUTF8AuthDeclareOpus() throws {
        let frames = MumbleSession.hello(username: "Á", password: "p")
        XCTAssertEqual(frames.map(\.kind), [.version, .authenticate])
        XCTAssertEqual(try ControlFields(frames[0].body).uint(1), 0x010400)
        XCTAssertEqual(frames[1].encoded,
                       Data([0, 2, 0, 0, 0, 9, 10, 2, 0xc3, 0x81, 18, 1, 112, 40, 1]))
        let anon = MumbleSession.hello(username: "A", password: "")
        XCTAssertNil(try ControlFields(anon[1].body).string(2))
        XCTAssertEqual(MumbleSession.ping(timestamp: 300).body, Data([8, 0xac, 2]))
    }

    private func synchronizedSession() throws -> MumbleSession {
        var state = MumbleSession()
        XCTAssertNil(state.speech(Data([1]), end: false))
        XCTAssertNil(state.join(channelID: 0))
        let initial: [MumbleFrame] = [
            .init(.channelState, Data([8, 7, 26, 5]) + Data("Radio".utf8)),
            .init(.channelState, Data([8, 0, 26, 4]) + Data("Root".utf8)),
            .init(.userState, Data([8, 42, 26, 1, 65, 40, 7])),
            .init(.userState, Data([8, 12, 26, 1, 66])),
            .init(.userState, Data([8, 19, 26, 1, 67, 40, 7]))
        ]
        for frame in initial {
            XCTAssertEqual(try state.handle(frame), [])
        }
        let sync = try state.handle(.init(.sync, Data([8, 42])))
        XCTAssertEqual(sync, [.connected, .channels(channels, current: 7),
                              .users([42: "A", 19: "C"]), .canSpeak(true)])
        return state
    }

    func testMoveOnlyAfterServerConfirmsAndKeepFieldsFromPreviousUpdates() throws {
        var state = try synchronizedSession()
        XCTAssertNil(state.join(channelID: 7))
        XCTAssertNil(state.join(channelID: 999))
        XCTAssertEqual(state.join(channelID: 0), MumbleFrame(.userState, Data([8, 42, 40, 0])))
        let denied = try state.handle(.init(.permissionDenied, Data([34, 2, 78, 111])))
        XCTAssertEqual(denied, [.message("No")])
        let left = try state.handle(.init(.userRemove, Data([8, 19])))
        XCTAssertEqual(left, [.users([42: "A"])])
        let moved = try state.handle(.init(.userState, Data([8, 42, 40, 0])))
        XCTAssertEqual(moved, [.channels(channels, current: 0), .users([42: "A", 12: "B"])])
        let removed = try state.handle(.init(.channelRemove, Data([8, 7])))
        XCTAssertEqual(removed, [.channels([channels[0]], current: 0)])
        let kicked = try state.handle(.init(.userRemove, Data([8, 42, 26, 3, 98, 121, 101])))
        XCTAssertEqual(kicked, [.disconnected("bye")])
    }

    func testRoomPermissionCanChangeWithoutRenamingTheChannel() throws {
        var state = try synchronizedSession()
        var locked = channels
        locked[0].canEnter = false
        let denied = try state.handle(.init(.channelState, Data([8, 0, 104, 0])))
        XCTAssertEqual(denied, [.channels(locked, current: 7)])
        XCTAssertNil(state.join(channelID: 0))
        let allowed = try state.handle(.init(.channelState, Data([8, 0, 104, 1])))
        XCTAssertEqual(allowed, [.channels(channels, current: 7)])
        XCTAssertNotNil(state.join(channelID: 0))
    }

    func testAuthRejectAndMissingSyncSession() throws {
        var state = MumbleSession()
        let rejection = try state.handle(.init(.reject, Data([8, 4])))
        XCTAssertEqual(rejection, [.disconnected(String(localized: "Contraseña incorrecta."))])
        XCTAssertThrowsError(try state.handle(.init(.sync, Data())))
        XCTAssertFalse(state.synced)
    }

    func testMuteAndSuppressAreIndependentAndBlockAudio() throws {
        var state = try synchronizedSession()
        let muted = try state.handle(.init(.userState, Data([8, 42, 48, 1, 64, 1])))
        XCTAssertEqual(muted.last, .canSpeak(false))
        XCTAssertNil(state.speech(Data([1]), end: false))
        _ = try state.handle(.init(.userState, Data([8, 42, 48, 0])))
        XCTAssertNil(state.speech(Data([1]), end: false))
        let released = try state.handle(.init(.userState, Data([8, 42, 64, 0])))
        XCTAssertEqual(released.last, .canSpeak(true))
        XCTAssertNotNil(state.speech(Data([1]), end: false))
    }

    func testOpusLegacyHeaderSequenceAndTerminator() throws {
        var state = try synchronizedSession()
        let speech = try XCTUnwrap(state.speech(Data([1, 2]), end: false))
        XCTAssertEqual(speech.encoded, Data([0, 1, 0, 0, 0, 5, 0x80, 0, 2, 1, 2]))
        let last = try XCTUnwrap(state.speech(Data(), end: true))
        XCTAssertEqual(last.body, Data([0x80, 2, 0xa0, 3, 0xf8, 0xff, 0xfe]))
        let inbound = Data([0x81, 0x81, 0x2c, 0xc0, 0x40, 0, 0xa0, 1, 42]) + Data(count: 12)
        let received = try state.handle(.init(.tunnel, inbound))
        XCTAssertEqual(received, [.voice(session: 300, data: Data([42]), end: true)])
    }

    func testLongTransmissionAndLargeAudioLengths() throws {
        XCTAssertNil(OpusTunnel.send(Data(count: 1023), sequence: 0, end: false))
        let payload = Data(repeating: 99, count: 200)
        for index: UInt32 in [127, 128, 16_383, 16_384, 2_097_152, 0x1000_0000, UInt32.max] {
            let frame = try XCTUnwrap(OpusTunnel.send(payload, sequence: index, end: false))
            let relayed = Data([0x80, 42]) + frame.body.dropFirst()
            let audio = try XCTUnwrap(OpusTunnel.receive(relayed))
            XCTAssertEqual(audio.session, 42)
            XCTAssertEqual(audio.data, payload)
            XCTAssertFalse(audio.end)
        }
    }

    func testMalformedOrUnsupportedVoiceDoesNotDisconnect() throws {
        var state = try synchronizedSession()
        let malformed: [[UInt8]] = [[], [0], [0x80, 0xf8], [0x80, 1, 0, 2, 42], [0x80, 1, 0, 1, 42, 0]]
        for bytes in malformed {
            XCTAssertEqual(try state.handle(.init(.tunnel, Data(bytes))), [])
        }
        XCTAssertTrue(state.synced)
    }
}

extension NetworkTests {
    func testAppLanguagesAndSystemPrompts() throws {
        let bundle = Bundle.main
        let languages = ["es", "en", "de", "fr", "it", "ja", "ko"]
        for table in ["Localizable", "AppShortcuts", "InfoPlist"] {
            func strings(_ language: String) throws -> [String: String] {
                let url = bundle.bundleURL.appendingPathComponent("\(language).lproj/\(table).strings")
                let data = try Data(contentsOf: url)
                let values = try XCTUnwrap(PropertyListSerialization.propertyList(
                    from: data, format: nil
                ) as? [String: String])
                XCTAssertTrue(values.values.allSatisfy { !$0.isEmpty }, "\(language) \(table)")
                return values
            }
            let source = try strings("es")
            for language in languages {
                let translated = try strings(language)
                XCTAssertEqual(Set(source.keys), Set(translated.keys), "\(language) \(table)")
                if table == "AppShortcuts" {
                    XCTAssertEqual(translated.count, 2)
                    XCTAssertTrue(translated.values.allSatisfy { $0.contains("${applicationName}") })
                } else if table == "InfoPlist" {
                    XCTAssertNotNil(translated["NSMicrophoneUsageDescription"])
                    XCTAssertNotNil(translated["NSLocalNetworkUsageDescription"])
                }
            }
        }
    }
}
