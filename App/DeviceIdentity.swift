import Foundation
import Security
import Location4RaceCore

enum DeviceIdentityError: LocalizedError {
    case unreadable
    case keychain(OSStatus)

    var errorDescription: String? {
        switch self {
        case .unreadable: return "No se pudo leer el identificador de este dispositivo."
        case .keychain(let status): return "No se pudo guardar el identificador del dispositivo (\(status))."
        }
    }
}

enum DeviceIdentity {
    private static let service = "com.track4race.location4race"
    private static let account = "tracking-device-id"

    static func readOrCreate() throws -> String {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var item: CFTypeRef?
        let result = SecItemCopyMatching(query as CFDictionary, &item)
        if result == errSecSuccess,
           let data = item as? Data,
           let id = String(data: data, encoding: .utf8),
           DeviceIdentifier.isValid(id) {
            return id
        }
        guard result == errSecItemNotFound || result == errSecSuccess else {
            throw DeviceIdentityError.keychain(result)
        }

        let id = DeviceIdentifier.make()
        let insert: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecValueData as String: Data(id.utf8),
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
        ]
        let insertResult = SecItemAdd(insert as CFDictionary, nil)
        if insertResult == errSecSuccess { return id }
        if insertResult == errSecDuplicateItem { return try readOrCreate() }
        throw DeviceIdentityError.keychain(insertResult)
    }
}
