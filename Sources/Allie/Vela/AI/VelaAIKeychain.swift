import DroppyKit
//
//  ThunderstormAIKeychain.swift
//  Droppy
//
//  The only place AI secrets live: providers' API keys, MCP servers' header
//  and environment values, and their sign-in tokens. Generic passwords in
//  the login Keychain, readable after first unlock on this Mac only, never
//  in a preference, a file or a backup. The same shape as Droppy's other
//  credential stores (Dropbox, Google Drive, extension sign-ins).
//

import Foundation
import Security

struct ThunderstormAIKeychain: Sendable {
    /// Providers' API keys, by provider id.
    static let providerKeys = ThunderstormAIKeychain(service: "app.getdroppy.Droppy.Thunderstorm.AI")
    /// MCP servers' secrets, by "<server id>|<kind>|<name>".
    static let mcpSecrets = ThunderstormAIKeychain(service: "app.getdroppy.Droppy.Thunderstorm.MCP")

    let service: String

    func read(_ account: String) -> String? {
        var query = baseQuery(account)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    func contains(_ account: String) -> Bool {
        var query = baseQuery(account)
        query[kSecReturnAttributes as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        return SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess
    }

    /// Stores `value`, or removes the entry for an empty one.
    @discardableResult
    func write(_ account: String, value: String, label: String? = nil) -> Bool {
        delete(account)
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let data = trimmed.data(using: .utf8) else { return true }
        var query = baseQuery(account)
        query[kSecValueData as String] = data
        query[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        if let label { query[kSecAttrLabel as String] = label }
        return SecItemAdd(query as CFDictionary, nil) == errSecSuccess
    }

    func delete(_ account: String) {
        SecItemDelete(baseQuery(account) as CFDictionary)
    }

    /// Every entry whose account starts with `prefix` goes (a removed MCP
    /// server's secrets).
    func deleteAll(withPrefix prefix: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecReturnAttributes as String: true,
            kSecMatchLimit as String: kSecMatchLimitAll,
        ]
        var items: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &items) == errSecSuccess,
              let list = items as? [[String: Any]] else { return }
        for attributes in list {
            guard let account = attributes[kSecAttrAccount as String] as? String, account.hasPrefix(prefix) else { continue }
            delete(account)
        }
    }

    private func baseQuery(_ account: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
    }
}
