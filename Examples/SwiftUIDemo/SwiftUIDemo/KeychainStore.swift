//
//  KeychainStore.swift
//  SwiftUIDemo
//
//  Persists the demo's API key in the iOS keychain so it survives relaunches —
//  the TestFlight-friendly replacement for the old `AIAUTOCOMPLETE_API_KEY`
//  environment variable (designers/PMs can't set scheme env vars).
//

import Foundation
import Security

/// A tiny generic-password keychain wrapper for a single string value.
///
/// Scoped to the demo: one `service` (the app's bundle id) + one `account`
/// (`"apiKey"`). All calls are synchronous — keychain access is fast and the
/// demo only touches it on launch and on Save/Remove.
enum KeychainStore {
    private static let service = "com.magicx.autocomplete.SwiftUIDemo"
    private static let account = "apiKey"

    /// Base query identifying the single item this store owns.
    private static var baseQuery: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
    }

    /// Writes `value`, replacing any existing item. Update-then-add is
    /// idempotent and never leaves the store empty: unlike delete-then-add, a
    /// failed write keeps the previous key intact rather than dropping it.
    /// Returns `false` on keychain failure — rare, but if it happens the key
    /// wouldn't survive relaunch, so the demo trips an assertion in debug.
    @discardableResult
    static func save(_ value: String) -> Bool {
        let data = Data(value.utf8)

        var status = SecItemUpdate(
            baseQuery as CFDictionary,
            [kSecValueData as String: data] as CFDictionary
        )
        if status == errSecItemNotFound {
            var addQuery = baseQuery
            addQuery[kSecValueData as String] = data
            status = SecItemAdd(addQuery as CFDictionary, nil)
        }

        let ok = status == errSecSuccess
        assert(ok, "KeychainStore.save failed with OSStatus \(status)")
        return ok
    }

    /// Returns the stored value, or `nil` if none is set (or the bytes aren't
    /// valid UTF-8 — treated as absent rather than crashing the demo).
    static func read() -> String? {
        var query = baseQuery
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne

        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data else {
            return nil
        }
        return String(data: data, encoding: .utf8)
    }

    /// Removes the stored value, if any.
    static func delete() {
        SecItemDelete(baseQuery as CFDictionary)
    }
}
