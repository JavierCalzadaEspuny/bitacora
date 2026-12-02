import Foundation
import LocalAuthentication
import Security

/// A separate Keychain item avoids putting credentials in settings or logs.
enum OpenRouterKeychain {
    static let defaultService = "com.diary.app.openrouter"
    private static let account = "api-key"

    private static func query(service: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: account]
    }

    static func load(service: String = defaultService) throws -> String? {
        var attributes = query(service: service)
        attributes[kSecReturnData as String] = true
        attributes[kSecMatchLimit as String] = kSecMatchLimitOne
        // Never block a background schedule with an invisible access prompt.
        let context = LAContext()
        context.interactionNotAllowed = true
        attributes[kSecUseAuthenticationContext as String] = context
        var result: CFTypeRef?
        let status = SecItemCopyMatching(attributes as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else { throw failure(status) }
        guard let data = result as? Data, let key = String(data: data, encoding: .utf8), !key.isEmpty else {
            throw SettingsError.message("The saved OpenRouter key could not be read. Save it again in Settings.")
        }
        return key
    }

    static func save(_ value: String, service: String = defaultService) throws {
        let key = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty, !key.contains("\n"), !key.contains("\r") else {
            throw SettingsError.message("Enter a valid OpenRouter API key.")
        }
        let baseQuery = query(service: service)
        let deleted = SecItemDelete(baseQuery as CFDictionary)
        guard deleted == errSecSuccess || deleted == errSecItemNotFound else {
            throw failure(deleted)
        }
        var attributes = baseQuery
        attributes[kSecValueData as String] = Data(key.utf8)
        let added = SecItemAdd(attributes as CFDictionary, nil)
        guard added == errSecSuccess else { throw failure(added) }
    }

    static func delete(service: String = defaultService) throws {
        let status = SecItemDelete(query(service: service) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw failure(status) }
    }

    private static func failure(_ status: OSStatus) -> SettingsError {
        if status == errSecInteractionNotAllowed || status == errSecAuthFailed || status == errSecUserCanceled {
            return SettingsError.message("OpenRouter key in Keychain could not be accessed (common after updating Bitácora). Re-enter and save your key in Settings.")
        }
        return SettingsError.message("Could not access the OpenRouter key in Keychain (\(status)). Unlock Keychain or save the key again.")
    }
}
