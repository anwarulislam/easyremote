import Foundation
import CryptoKit
import Security

enum InternetError: Error { case invalid, unavailable }
struct DeviceKey {
    typealias Key = P256.Signing.PrivateKey
    static let query: [String: Any] = [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: "bd.anwar.easyremote.internet.v1",
        kSecAttrAccount as String: "identity"
    ]
    let key: Key
    var publicKey: String { key.publicKey.x963Representation.base64EncodedString() }
    func sign(_ parts: String...) throws -> String {
        let bytes = Data((["easyremote-v1"] + parts).joined(separator: "\n").utf8)
        return try key.signature(for: bytes).rawRepresentation.base64EncodedString()
    }
    static func load() throws -> DeviceKey {
        var search = query
        search[kSecReturnData as String] = true
        var result: CFTypeRef?
        switch SecItemCopyMatching(search as CFDictionary, &result) {
        case errSecSuccess:
            guard let data = result as? Data else { throw InternetError.invalid }
            return try DeviceKey(key: Key(rawRepresentation: data))
        case errSecItemNotFound:
            let key = Key()
            var item = query
            item[kSecValueData as String] = key.rawRepresentation
            item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            guard SecItemAdd(item as CFDictionary, nil) == errSecSuccess else { throw InternetError.unavailable }
            UserDefaults.standard.removeObject(forKey: "InternetID")
            return DeviceKey(key: key)
        default: throw InternetError.unavailable
        }
    }
    static func erase() throws {
        let result = SecItemDelete(query as CFDictionary)
        guard result == errSecSuccess || result == errSecItemNotFound else { throw InternetError.unavailable }
        UserDefaults.standard.removeObject(forKey: "InternetID")
    }
}
