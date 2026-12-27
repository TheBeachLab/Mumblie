import Foundation
import Security

struct Station: Codable, Equatable {
    var host = Station.defaultHost
    var port = Station.defaultPort
    var username = ""

    var normalized: Station {
        Station(host: host.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
                port: UInt16(port).map(String.init) ?? port,
                username: username.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    var valid: Bool {
        guard let port = UInt16(port), port > 0 else { return false }
        let invalid = CharacterSet.whitespacesAndNewlines.union(.controlCharacters)
            .union(CharacterSet(charactersIn: "/@?#"))
        return !host.isEmpty && host.rangeOfCharacter(from: invalid) == nil &&
            !username.isEmpty && username.rangeOfCharacter(from: .controlCharacters) == nil
    }

    var endpoint: String { "[\(host)]:\(port)" }
    var account: String { "\(endpoint)/\(username)" }

    private static let defaultHost = setting("MumblieHost").lowercased()
    private static let defaultPort = UInt16(setting("MumbliePort")).map(String.init) ?? "64738"

    private static func setting(_ name: String) -> String {
        (Bundle.main.object(forInfoDictionaryKey: name) as? String ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var verifiedPin: String? {
        matchingPin(host: Self.defaultHost, port: Self.defaultPort, fingerprint: Self.setting("MumbliePin"))
    }

    func matchingPin(host: String, port: String, fingerprint: String) -> String? {
        guard !host.isEmpty, self.host == host, self.port == port, !fingerprint.isEmpty else { return nil }
        return fingerprint
    }

    static func load() -> Station {
        guard let data = UserDefaults.standard.data(forKey: "station"),
              let saved = try? JSONDecoder().decode(Station.self, from: data) else { return Station() }
        return saved
    }

    func save() throws {
        UserDefaults.standard.set(try JSONEncoder().encode(self), forKey: "station")
    }
}

/// Bundled choices. Browsing them needs neither a directory request nor a login.
struct PublicServer: Identifiable, Hashable {
    let name: String
    let host: String
    let port: UInt16
    let rooms: [String]
    let info: URL
    var id: String { host }

    static let suggestions = [
        PublicServer(name: "GameMania", host: "mumble.gamemania.org", port: 42069,
                     rooms: ["Talk 1", "Talk 2", "Talk 3"],
                     info: URL(string: "https://gamemania.org/en/mumble-en/")!),
        PublicServer(name: "Chapril", host: "mumble.chapril.org", port: 64738,
                     rooms: ["Bol", "Caprera", "El Nido"],
                     info: URL(string: "https://www.chapril.org/mumble")!)
    ]

    func guest(alias: String) -> Station {
        Station(host: host, port: String(port), username: alias).normalized
    }
}

struct PublicRoom: Equatable {
    let server: PublicServer
    let name: String

    // Channel IDs can change between visits. Never guess between duplicate names.
    func resolve(in channels: [MumbleChannel]) -> UInt32? {
        let matches = channels.filter { $0.name == name }
        guard matches.count == 1, let room = matches.first, room.canEnter else { return nil }
        return room.id
    }
}

enum RadioKeychain {
    enum Failure: LocalizedError {
        case access
        var errorDescription: String? { String(localized: "No se ha podido acceder al llavero del iPhone.") }
    }

    private static func query(_ key: String) -> [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: "org.beachlab.mumblie",
         kSecAttrAccount: key]
    }

    static func get(_ key: String) throws -> String? {
        var request = query(key)
        request[kSecReturnData] = true
        var result: CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data,
              let text = String(data: data, encoding: .utf8) else { throw Failure.access }
        return text
    }

    static func put(_ value: String, for key: String) throws {
        let request = query(key)
        if value.isEmpty {
            let status = SecItemDelete(request as CFDictionary)
            guard status == errSecSuccess || status == errSecItemNotFound else { throw Failure.access }
            return
        }
        let fields: [CFString: Any] = [kSecValueData: Data(value.utf8),
                                      kSecAttrAccessible: kSecAttrAccessibleWhenUnlockedThisDeviceOnly]
        var status = SecItemUpdate(request as CFDictionary, fields as CFDictionary)
        if status == errSecItemNotFound {
            status = SecItemAdd(request.merging(fields) { _, value in value } as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw Failure.access }
    }
}
