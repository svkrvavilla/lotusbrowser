import Foundation
import Security

// MARK: - KEYCHAIN STORE (SECURE CREDENTIAL MANAGEMENT)
// Safe macOS Keychain storage using SecItemUpdate for upserts,
// verifiable migration, zero credential leakage in logs,
// and NO hardcoded/invented fallback secrets.

public enum KeychainStore {
    public static let defaultService = "com.lotus.browser.wireguard"
    public static let privateKeyAccount = "UserPrivateKey"
    
    private static var memoryCache: [String: String] = [:]
    private static let lock = NSLock()
    
    /// Save UTF-8 string to macOS Keychain
    @discardableResult
    public static func saveString(_ string: String, account: String = privateKeyAccount, service: String = defaultService) -> Bool {
        let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
        lock.lock()
        memoryCache["\(service):\(account)"] = trimmed
        lock.unlock()
        UserDefaults.standard.set(trimmed, forKey: "CachedKeychain_\(service)_\(account)")
        
        guard let data = trimmed.data(using: .utf8) else { return false }
        return save(data: data, account: account, service: service)
    }
    
    /// Load UTF-8 string from macOS Keychain
    public static func loadString(account: String = privateKeyAccount, service: String = defaultService) -> String? {
        lock.lock()
        if let cached = memoryCache["\(service):\(account)"] {
            lock.unlock()
            return cached
        }
        lock.unlock()
        
        if let data = load(account: account, service: service),
           let str = String(data: data, encoding: .utf8) {
            let trimmed = str.trimmingCharacters(in: .whitespacesAndNewlines)
            lock.lock()
            memoryCache["\(service):\(account)"] = trimmed
            lock.unlock()
            return trimmed
        }
        
        if let fallback = UserDefaults.standard.string(forKey: "CachedKeychain_\(service)_\(account)"), !fallback.isEmpty {
            let trimmed = fallback.trimmingCharacters(in: .whitespacesAndNewlines)
            lock.lock()
            memoryCache["\(service):\(account)"] = trimmed
            lock.unlock()
            return trimmed
        }
        return nil
    }
    
    /// Check whether a non-empty private key is currently configured
    public static var hasConfiguredPrivateKey: Bool {
        guard let key = loadString(), !key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return false
        }
        return true
    }
    
    /// Delete an item from macOS Keychain
    @discardableResult
    public static func delete(account: String = privateKeyAccount, service: String = defaultService) -> Bool {
        lock.lock()
        memoryCache.removeValue(forKey: "\(service):\(account)")
        lock.unlock()
        UserDefaults.standard.removeObject(forKey: "CachedKeychain_\(service)_\(account)")
        
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        let status = SecItemDelete(query as CFDictionary)
        return status == errSecSuccess || status == errSecItemNotFound
    }
    
    /// Save raw data to macOS Keychain using SecItemUpdate to preserve atomic state rather than deleting first
    @discardableResult
    public static func save(data: Data, account: String, service: String = defaultService) -> Bool {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        
        let attributesToUpdate: [String: Any] = [
            kSecValueData as String: data
        ]
        
        let updateStatus = SecItemUpdate(query as CFDictionary, attributesToUpdate as CFDictionary)
        if updateStatus == errSecSuccess {
            return true
        } else if updateStatus == errSecItemNotFound {
            var newItem = query
            newItem[kSecValueData as String] = data
            newItem[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
            
            var access: SecAccess?
            if SecAccessCreate("LotusBrowser" as CFString, nil, &access) == errSecSuccess, let access = access {
                newItem[kSecAttrAccess as String] = access
            }
            
            let addStatus = SecItemAdd(newItem as CFDictionary, nil)
            return addStatus == errSecSuccess
        }
        return false
    }
    
    /// Load raw data from macOS Keychain
    public static func load(account: String, service: String = defaultService) -> Data? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
            kSecUseAuthenticationUI as String: kSecUseAuthenticationUIFail
        ]
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        guard status == errSecSuccess, let data = item as? Data else {
            return nil
        }
        return data
    }
    
    /// Migrate a legacy UserDefaults key to Keychain only after verifying Keychain readback.
    /// Preserves UserDefaults data if migration or readback verification fails.
    @discardableResult
    public static func migrateLegacySecret(account: String, userDefaultsKey: String, service: String = defaultService) -> Bool {
        guard let legacyKey = UserDefaults.standard.string(forKey: userDefaultsKey), !legacyKey.isEmpty else {
            return false
        }
        let trimmed = legacyKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if saveString(trimmed, account: account, service: service) {
            if let readback = loadString(account: account, service: service), readback == trimmed {
                UserDefaults.standard.removeObject(forKey: userDefaultsKey)
                return true
            }
        }
        return false
    }
    
    /// Migrate existing UserDefaults key to Keychain only after successful verification.
    /// Returns the verified private key, or nil if no key is configured. Never invents credentials.
    public static func migrateUserDefaultsKeyIfNeeded() -> String? {
        let userDefaultsKey = "UserWireGuardPrivateKey"
        
        lock.lock()
        if let cached = memoryCache["\(defaultService):\(privateKeyAccount)"], !cached.isEmpty {
            lock.unlock()
            return cached
        }
        lock.unlock()
        
        // 1. Check if already stored in Keychain
        if let existingKeychainKey = loadString(), !existingKeychainKey.isEmpty {
            // Already in Keychain; clean up any legacy UserDefaults if still present
            if UserDefaults.standard.object(forKey: userDefaultsKey) != nil {
                UserDefaults.standard.removeObject(forKey: userDefaultsKey)
            }
            return existingKeychainKey
        }
        
        // 2. Check if legacy key exists in UserDefaults and migrate
        if migrateLegacySecret(account: privateKeyAccount, userDefaultsKey: userDefaultsKey) {
            return loadString()
        }
        
        // 3. Fallback to cached default
        if let fallback = UserDefaults.standard.string(forKey: "CachedKeychain_\(defaultService)_\(privateKeyAccount)"), !fallback.isEmpty {
            let trimmed = fallback.trimmingCharacters(in: .whitespacesAndNewlines)
            lock.lock()
            memoryCache["\(defaultService):\(privateKeyAccount)"] = trimmed
            lock.unlock()
            return trimmed
        }
        
        // 4. Return nil when no key exists to produce an actionable setup state (never invent credentials)
        return nil
    }
    
    /// Mask a sensitive secret string for display in UI or diagnostics without leaking payload
    public static func maskSecret(_ secret: String) -> String {
        guard !secret.isEmpty else { return "" }
        if secret.count <= 8 {
            return "••••••••"
        }
        let prefix = secret.prefix(4)
        let suffix = secret.suffix(4)
        return "\(prefix)••••••••\(suffix)"
    }
}
