import Foundation
import Security

public enum NetworkAddressKind: Equatable, Sendable {
    case mountableNetFS(scheme: String)
    case sftp(host: String, port: Int)
    case unsupported(scheme: String)
    case invalid
}

/// Validates and sanitizes network share addresses so inline credentials (`user:pass@`)
/// are never accepted, displayed, or persisted in `state.json`.
public enum NetworkShareAddress {
    public static let mountableSchemes: Set<String> = [
        "smb", "afp", "nfs", "cifs", "http", "https", "webdav"
    ]

    public static func hasEmbeddedCredentials(_ raw: String) -> Bool {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let components = URLComponents(string: trimmed) else {
            // Catch malformed URLs that still embed user:pass@ before host
            if let schemeRange = trimmed.range(of: "://") {
                let afterScheme = trimmed[schemeRange.upperBound...]
                let authority = afterScheme.split(separator: "/", maxSplits: 1).first ?? afterScheme
                return authority.contains("@")
            }
            return false
        }
        return components.user != nil || components.password != nil
    }

    /// Strips any embedded `user` or `password` from a share URL while preserving scheme, host, port, and path.
    public static func stripEmbeddedCredentials(from raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }

        if var components = URLComponents(string: trimmed), components.scheme != nil {
            components.user = nil
            components.password = nil
            var cleaned = components.string ?? trimmed
            while cleaned.hasSuffix("/") && cleaned.count > 8 {
                cleaned.removeLast()
            }
            return cleaned
        }

        // Fallback string sanitization for malformed legacy addresses with `scheme://user:pass@host/...`
        if let schemeRange = trimmed.range(of: "://") {
            let prefix = String(trimmed[..<schemeRange.upperBound])
            let remainder = String(trimmed[schemeRange.upperBound...])
            let slashIndex = remainder.firstIndex(of: "/")
            let authority = slashIndex.map { String(remainder[..<$0]) } ?? remainder
            let tail = slashIndex.map { String(remainder[$0...]) } ?? ""
            if let atIndex = authority.lastIndex(of: "@") {
                let cleanHost = String(authority[authority.index(after: atIndex)...])
                var cleaned = prefix + cleanHost + tail
                while cleaned.hasSuffix("/") && cleaned.count > 8 {
                    cleaned.removeLast()
                }
                return cleaned
            }
        }

        var cleaned = trimmed
        while cleaned.hasSuffix("/") && cleaned.count > 8 {
            cleaned.removeLast()
        }
        return cleaned
    }

    public static func classify(_ raw: String) -> NetworkAddressKind {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let components = URLComponents(string: trimmed),
              let scheme = components.scheme?.lowercased(),
              let host = components.host, !host.isEmpty else {
            return .invalid
        }
        if mountableSchemes.contains(scheme) {
            return .mountableNetFS(scheme: scheme)
        }
        if scheme == "sftp" || scheme == "ssh" {
            return .sftp(host: host, port: components.port ?? 22)
        }
        return .unsupported(scheme: scheme)
    }

    /// Returns a user-facing validation error message, or `nil` if the address is valid for NetFS mounting.
    public static func validationError(for raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty || trimmed == "smb://" || trimmed == "afp://" || trimmed == "nfs://" {
            return "Enter a server hostname (e.g. smb://server.local/share)."
        }
        if hasEmbeddedCredentials(trimmed) {
            return "Do not include username or password in the server URL. Enter credentials in the fields below."
        }
        switch classify(trimmed) {
        case .mountableNetFS:
            return nil
        case .sftp:
            return "SFTP servers cannot be mounted with macOS NetFS. Use “Open in SFTP Client / Terminal” instead."
        case let .unsupported(scheme):
            return "Unsupported protocol “\(scheme)”. Use smb://, afp://, nfs://, cifs://, or webdav://."
        case .invalid:
            guard let url = URL(string: trimmed), url.scheme != nil else {
                return "Enter a valid URL such as smb://server.local/share."
            }
            return "Server address must include a hostname."
        }
    }
}

public struct NetworkShareCredential: Equatable, Sendable {
    public let username: String
    public let password: String

    public init(username: String, password: String) {
        self.username = username
        self.password = password
    }
}

public protocol NetworkCredentialStoring: Sendable {
    func save(credential: NetworkShareCredential, forShareAddress address: String) throws
    func load(forShareAddress address: String) throws -> NetworkShareCredential?
    func delete(forShareAddress address: String) throws
}

public enum NetworkCredentialError: LocalizedError, Sendable {
    case keychainFailure(OSStatus)
    case invalidAddress

    public var errorDescription: String? {
        switch self {
        case let .keychainFailure(status):
            if let msg = SecCopyErrorMessageString(status, nil) as String? {
                return "Keychain error: \(msg)"
            }
            return "Keychain error (\(status))."
        case .invalidAddress:
            return "Cannot store credentials for an empty server address."
        }
    }
}

/// macOS Keychain-backed credential store used ONLY when the user explicitly opts in
/// to remembering credentials for a saved network share.
public final class KeychainNetworkCredentialStore: NetworkCredentialStoring, Sendable {
    private let service: String

    public init(service: String = "com.dotfiles.files.network-share") {
        self.service = service
    }

    private func canonicalAccount(for address: String) throws -> String {
        let sanitized = NetworkShareAddress.stripEmbeddedCredentials(from: address).lowercased()
        guard !sanitized.isEmpty else {
            throw NetworkCredentialError.invalidAddress
        }
        return sanitized
    }

    public func save(credential: NetworkShareCredential, forShareAddress address: String) throws {
        let account = try canonicalAccount(for: address)
        let payload = try JSONEncoder().encode([
            "u": credential.username,
            "p": credential.password
        ])

        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]

        let attributes: [String: Any] = [
            kSecValueData as String: payload,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        ]

        let updateStatus = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if updateStatus == errSecSuccess {
            return
        }
        if updateStatus == errSecItemNotFound {
            var insert = query
            insert[kSecValueData as String] = payload
            insert[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            let addStatus = SecItemAdd(insert as CFDictionary, nil)
            if addStatus != errSecSuccess {
                throw NetworkCredentialError.keychainFailure(addStatus)
            }
            return
        }
        throw NetworkCredentialError.keychainFailure(updateStatus)
    }

    public func load(forShareAddress address: String) throws -> NetworkShareCredential? {
        let account = try canonicalAccount(for: address)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound {
            return nil
        }
        guard status == errSecSuccess else {
            throw NetworkCredentialError.keychainFailure(status)
        }
        guard let data = result as? Data,
              let dict = try? JSONDecoder().decode([String: String].self, from: data),
              let username = dict["u"],
              let password = dict["p"] else {
            return nil
        }
        return NetworkShareCredential(username: username, password: password)
    }

    public func delete(forShareAddress address: String) throws {
        let account = try canonicalAccount(for: address)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        let status = SecItemDelete(query as CFDictionary)
        if status != errSecSuccess && status != errSecItemNotFound {
            throw NetworkCredentialError.keychainFailure(status)
        }
    }
}

/// Deterministic in-memory credential store for tests so tests never touch the user's real macOS Keychain.
public final class InMemoryNetworkCredentialStore: NetworkCredentialStoring, @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [String: NetworkShareCredential] = [:]

    public init() {}

    public func save(credential: NetworkShareCredential, forShareAddress address: String) throws {
        let key = NetworkShareAddress.stripEmbeddedCredentials(from: address).lowercased()
        guard !key.isEmpty else { throw NetworkCredentialError.invalidAddress }
        lock.lock()
        storage[key] = credential
        lock.unlock()
    }

    public func load(forShareAddress address: String) throws -> NetworkShareCredential? {
        let key = NetworkShareAddress.stripEmbeddedCredentials(from: address).lowercased()
        guard !key.isEmpty else { return nil }
        lock.lock()
        let value = storage[key]
        lock.unlock()
        return value
    }

    public func delete(forShareAddress address: String) throws {
        let key = NetworkShareAddress.stripEmbeddedCredentials(from: address).lowercased()
        lock.lock()
        storage.removeValue(forKey: key)
        lock.unlock()
    }

    public var count: Int {
        lock.lock()
        defer { lock.unlock() }
        return storage.count
    }
}
