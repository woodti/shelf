import Foundation
import Security

/// 敏感凭证存储抽象（生产环境使用系统钥匙串，单测使用内存实现）。
public protocol SecretStore: Sendable {
    func saveSecret(_ secret: String, for account: String) throws
    func loadSecret(for account: String) throws -> String?
    func deleteSecret(for account: String) throws
}

public enum SecretStoreError: Error, LocalizedError, Sendable {
    case unexpectedStatus(OSStatus)
    case encodingFailed

    public var errorDescription: String? {
        switch self {
        case .unexpectedStatus(let status):
            if let message = SecCopyErrorMessageString(status, nil) as String? {
                return "钥匙串操作失败（\(status)）：\(message)"
            }
            return "钥匙串操作失败（状态码 \(status)）"
        case .encodingFailed:
            return "凭证编码失败"
        }
    }
}

/// 基于 macOS 系统钥匙串的敏感密钥存储。
public struct KeychainSecretStore: SecretStore {
    public let service: String

    public init(service: String = "app.shelf.mac.oss") {
        self.service = service
    }

    public func saveSecret(_ secret: String, for account: String) throws {
        guard let data = secret.data(using: .utf8) else {
            throw SecretStoreError.encodingFailed
        }

        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]

        let attributes: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock,
        ]

        let updateStatus = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if updateStatus == errSecSuccess {
            return
        }
        if updateStatus != errSecItemNotFound {
            throw SecretStoreError.unexpectedStatus(updateStatus)
        }

        var insertItem = query
        insertItem[kSecValueData as String] = data
        insertItem[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        let addStatus = SecItemAdd(insertItem as CFDictionary, nil)
        guard addStatus == errSecSuccess else {
            throw SecretStoreError.unexpectedStatus(addStatus)
        }
    }

    public func loadSecret(for account: String) throws -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound {
            return nil
        }
        guard status == errSecSuccess else {
            throw SecretStoreError.unexpectedStatus(status)
        }
        guard let data = result as? Data else {
            return nil
        }
        return String(data: data, encoding: .utf8)
    }

    public func deleteSecret(for account: String) throws {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        let status = SecItemDelete(query as CFDictionary)
        if status == errSecSuccess || status == errSecItemNotFound {
            return
        }
        throw SecretStoreError.unexpectedStatus(status)
    }
}

/// 线程安全的内存凭证存储（用于单元测试与无钥匙串沙盒环境）。
public final class InMemorySecretStore: SecretStore, @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [String: String] = [:]

    public init(initial: [String: String] = [:]) {
        self.storage = initial
    }

    public func saveSecret(_ secret: String, for account: String) throws {
        lock.lock()
        defer { lock.unlock() }
        storage[account] = secret
    }

    public func loadSecret(for account: String) throws -> String? {
        lock.lock()
        defer { lock.unlock() }
        return storage[account]
    }

    public func deleteSecret(for account: String) throws {
        lock.lock()
        defer { lock.unlock() }
        storage.removeValue(forKey: account)
    }
}

/// Profile 级别的凭证读写帮助器。
public struct ProfileCredentialManager: Sendable {
    public let store: any SecretStore

    public init(store: any SecretStore = KeychainSecretStore()) {
        self.store = store
    }

    public func secretAccount(for profileID: UUID) -> String {
        "profile.\(profileID.uuidString).secret"
    }

    public func tokenAccount(for profileID: UUID) -> String {
        "profile.\(profileID.uuidString).sts"
    }

    public func save(accessKeySecret: String, securityToken: String? = nil, for profileID: UUID) throws {
        let trimmedSecret = accessKeySecret.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmedSecret.isEmpty {
            try store.deleteSecret(for: secretAccount(for: profileID))
        } else {
            try store.saveSecret(trimmedSecret, for: secretAccount(for: profileID))
        }

        let trimmedToken = securityToken?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if trimmedToken.isEmpty {
            try store.deleteSecret(for: tokenAccount(for: profileID))
        } else {
            try store.saveSecret(trimmedToken, for: tokenAccount(for: profileID))
        }
    }

    public func loadCredentials(for profile: OSSProfile, allowEnvFallback: Bool = true) -> OSSCredentials {
        let keychainSecret = (try? store.loadSecret(for: secretAccount(for: profile.id))) ?? nil
        let keychainToken = (try? store.loadSecret(for: tokenAccount(for: profile.id))) ?? nil

        if let secret = keychainSecret, !secret.isEmpty {
            return OSSCredentials(
                accessKeyID: profile.accessKeyID,
                accessKeySecret: secret,
                securityToken: keychainToken
            )
        }

        if allowEnvFallback {
            let env = EnvCredentialLoader.load()
            let keyID = profile.accessKeyID.isEmpty ? (env["ALIYUN_OSS_ACCESS_KEY_ID"] ?? "") : profile.accessKeyID
            let secret = env["ALIYUN_OSS_ACCESS_KEY_SECRET"] ?? ""
            let token = keychainToken ?? env["ALIYUN_OSS_SECURITY_TOKEN"]
            return OSSCredentials(accessKeyID: keyID, accessKeySecret: secret, securityToken: token)
        }

        return OSSCredentials(accessKeyID: profile.accessKeyID, accessKeySecret: "", securityToken: keychainToken)
    }

    public func hasStoredSecret(for profileID: UUID) -> Bool {
        guard let secret = try? store.loadSecret(for: secretAccount(for: profileID)) else {
            return false
        }
        return !secret.isEmpty
    }

    public func delete(for profileID: UUID) throws {
        try store.deleteSecret(for: secretAccount(for: profileID))
        try store.deleteSecret(for: tokenAccount(for: profileID))
    }
}
