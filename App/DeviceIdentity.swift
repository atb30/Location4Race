import Foundation
import Security
import UIKit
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
        if let storedIdentifier = try read() {
            return storedIdentifier
        }

        // iOS does not expose the IMEI to third-party applications. IDFV is the
        // closest privacy-preserving device value Apple provides. The Keychain
        // remains the primary store; IDFV only makes a brand-new identity
        // deterministic when iOS still knows this vendor on the device.
        let id = UIDevice.current.identifierForVendor
            .map(DeviceIdentifier.make(from:)) ?? DeviceIdentifier.make()
        try save(id)
        return id
    }

    private static func read() throws -> String? {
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
        if result == errSecItemNotFound {
            return nil
        }
        guard result == errSecSuccess else {
            throw DeviceIdentityError.keychain(result)
        }

        // Replace malformed legacy data instead of repeatedly attempting to
        // insert another item with the same service/account pair.
        try delete()
        return nil
    }

    private static func save(_ id: String) throws {
        let insert: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecValueData as String: Data(id.utf8),
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
        ]
        let insertResult = SecItemAdd(insert as CFDictionary, nil)
        if insertResult == errSecSuccess { return }
        if insertResult == errSecDuplicateItem {
            let updateQuery: [String: Any] = [
                kSecClass as String: kSecClassGenericPassword,
                kSecAttrService as String: service,
                kSecAttrAccount as String: account,
            ]
            let attributes: [String: Any] = [
                kSecValueData as String: Data(id.utf8),
                kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
            ]
            let updateResult = SecItemUpdate(updateQuery as CFDictionary, attributes as CFDictionary)
            if updateResult == errSecSuccess { return }
            throw DeviceIdentityError.keychain(updateResult)
        }
        throw DeviceIdentityError.keychain(insertResult)
    }

    private static func delete() throws {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        let result = SecItemDelete(query as CFDictionary)
        guard result == errSecSuccess || result == errSecItemNotFound else {
            throw DeviceIdentityError.keychain(result)
        }
    }
}
