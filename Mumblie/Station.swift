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
