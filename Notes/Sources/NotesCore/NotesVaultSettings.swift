import CryptoKit
import Darwin
import Foundation

public enum NotesVaultSource: String, Equatable, Sendable {
    case defaultVault
    case savedPreference
    case environmentOverride
}

public enum NotesVaultValidationError: LocalizedError, Equatable, Sendable {
    case invalidPath(String)
    case missing(URL)
    case notADirectory(URL)
    case notReadable(URL, String?)
    case notWritable(URL)

    public var url: URL? {
        switch self {
        case .invalidPath:
            return nil
        case let .missing(url),
             let .notADirectory(url),
             let .notReadable(url, _),
             let .notWritable(url):
            return url
        }
    }

    public var errorDescription: String? {
        switch self {
        case let .invalidPath(path):
            return "“\(path)” is not a valid vault folder."
        case let .missing(url):
            return "The folder “\(url.path)” could not be found."
        case let .notADirectory(url):
            return "“\(url.path)” is a file, not a folder."
        case let .notReadable(url, detail):
            if let detail, !detail.isEmpty {
                return "Notes does not have permission to read “\(url.path)” (\(detail))."
            }
            return "Notes does not have permission to read “\(url.path)”."
        case let .notWritable(url):
            return "Notes does not have permission to write to “\(url.path)”."
        }
    }

    public var recoverySuggestion: String? {
        switch self {
        case .invalidPath:
            return "Choose a readable, writable folder to open as your Notes vault."
        case .missing:
            return "If this folder is on an external drive or network volume, reconnect it and click Retry, or choose another folder. Notes did not recreate the missing folder."
        case .notADirectory:
            return "Choose a folder instead of a file, or switch back to the default ~/Notes folder."
        case .notReadable, .notWritable:
            return "Check the folder's permissions in Finder and click Retry, or choose another writable folder."
        }
    }
}

public struct NotesVaultConfiguration: Equatable, Sendable {
    public let rootURL: URL
    public let source: NotesVaultSource
    public let stateURL: URL
    public let historyDirectoryURL: URL
    public let isDefaultVault: Bool
    public let environmentOverrideURL: URL?

    public init(
        rootURL: URL,
        source: NotesVaultSource,
        stateURL: URL,
        historyDirectoryURL: URL,
        isDefaultVault: Bool,
        environmentOverrideURL: URL?
    ) {
        self.rootURL = rootURL
        self.source = source
        self.stateURL = stateURL
        self.historyDirectoryURL = historyDirectoryURL
        self.isDefaultVault = isDefaultVault
        self.environmentOverrideURL = environmentOverrideURL
    }
}

/// Manages Notes vault location persistence (stored in `UserDefaults` outside the notes library),
/// `NOTES_ROOT` launch override precedence, per-vault `XDG_STATE_HOME` state/history scoping,
/// and non-destructive readability/writability validation.
public final class NotesVaultSettings: @unchecked Sendable {
    public static let vaultRootDefaultsKey = "com.dotfiles.notes.vaultRootPath"

    private let userDefaults: UserDefaults
    private let environment: [String: String]
    public let homeDirectory: URL
    private let fileManager: FileManager

    public init(
        userDefaults: UserDefaults = .standard,
        environment: [String: String] = ProcessInfo.processInfo.environment,
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
        fileManager: FileManager = .default
    ) {
        self.userDefaults = userDefaults
        self.environment = environment
        self.homeDirectory = homeDirectory.standardizedFileURL
        self.fileManager = fileManager
    }

    public var defaultVaultRootURL: URL {
        homeDirectory.appendingPathComponent("Notes", isDirectory: true).standardizedFileURL
    }

    public var environmentOverrideRootURL: URL? {
        guard let raw = environment["NOTES_ROOT"]?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty else {
            return nil
        }
        return URL(fileURLWithPath: Self.expandingTilde(raw, homeDirectory: homeDirectory), isDirectory: true)
            .standardizedFileURL
    }

    public var savedCustomRootURL: URL? {
        guard let raw = userDefaults.string(forKey: Self.vaultRootDefaultsKey)?
            .trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty else {
            return nil
        }
        return URL(fileURLWithPath: Self.expandingTilde(raw, homeDirectory: homeDirectory), isDirectory: true)
            .standardizedFileURL
    }

    public func isDefaultVault(_ url: URL) -> Bool {
        Self.canonicalPath(for: url) == Self.canonicalPath(for: defaultVaultRootURL)
    }

    public func resolveLaunchConfiguration() -> NotesVaultConfiguration {
        let envOverride = environmentOverrideRootURL
        if let envOverride {
            return configuration(for: envOverride, source: .environmentOverride, environmentOverrideURL: envOverride)
        }
        if let saved = savedCustomRootURL {
            let source: NotesVaultSource = isDefaultVault(saved) ? .defaultVault : .savedPreference
            return configuration(for: saved, source: source, environmentOverrideURL: nil)
        }
        return configuration(for: defaultVaultRootURL, source: .defaultVault, environmentOverrideURL: nil)
    }

    public func configuration(
        for rootURL: URL,
        source: NotesVaultSource,
        environmentOverrideURL: URL? = nil
    ) -> NotesVaultConfiguration {
        let standardized = rootURL.standardizedFileURL
        let isDefault = isDefaultVault(standardized)
        let state = stateURL(for: standardized)
        return NotesVaultConfiguration(
            rootURL: standardized,
            source: source,
            stateURL: state,
            historyDirectoryURL: NotesStateStore.historyDirectoryURL(forStateURL: state),
            isDefaultVault: isDefault,
            environmentOverrideURL: environmentOverrideURL ?? self.environmentOverrideRootURL
        )
    }

    public func stateURL(for rootURL: URL) -> URL {
        if isDefaultVault(rootURL) {
            return NotesStateStore.defaultStateURL(environment: environment, homeDirectory: homeDirectory)
                .standardizedFileURL
        }
        let stateBase = Self.xdgStateBaseURL(environment: environment, homeDirectory: homeDirectory)
        let hash = Self.stableVaultHash(for: rootURL)
        return stateBase
            .appendingPathComponent("dotfiles", isDirectory: true)
            .appendingPathComponent("notes-vaults", isDirectory: true)
            .appendingPathComponent(hash, isDirectory: true)
            .appendingPathComponent("notes-state.json", isDirectory: false)
            .standardizedFileURL
    }

    public func saveCustomRootURL(_ url: URL) {
        let canonical = Self.canonicalRootURL(for: url)
        if isDefaultVault(canonical) {
            clearCustomRootURL()
        } else {
            userDefaults.set(canonical.path, forKey: Self.vaultRootDefaultsKey)
        }
    }

    public func clearCustomRootURL() {
        userDefaults.removeObject(forKey: Self.vaultRootDefaultsKey)
    }

    public func validateVaultDirectory(
        at url: URL,
        allowCreateIfDefault: Bool = false
    ) -> Result<URL, NotesVaultValidationError> {
        let standardized = url.standardizedFileURL
        let rawPath = standardized.path
        guard !rawPath.isEmpty, rawPath != "/" else {
            return .failure(.invalidPath(rawPath.isEmpty ? "(empty)" : rawPath))
        }

        var isDir: ObjCBool = false
        if !fileManager.fileExists(atPath: rawPath, isDirectory: &isDir) {
            if allowCreateIfDefault && isDefaultVault(standardized) {
                if let ancestor = nearestExistingAncestor(of: standardized) {
                    var ancestorIsDir: ObjCBool = false
                    guard fileManager.fileExists(atPath: ancestor.path, isDirectory: &ancestorIsDir),
                          ancestorIsDir.boolValue else {
                        return .failure(.notADirectory(ancestor))
                    }
                    guard fileManager.isWritableFile(atPath: ancestor.path),
                          Darwin.access(ancestor.path, W_OK | X_OK) == 0 else {
                        return .failure(.notWritable(standardized))
                    }
                    return .success(standardized)
                }
            }
            return .failure(.missing(standardized))
        }

        guard isDir.boolValue else {
            return .failure(.notADirectory(standardized))
        }

        let canonical = Self.canonicalRootURL(for: standardized)
        let path = canonical.path

        guard fileManager.isReadableFile(atPath: path),
              Darwin.access(path, R_OK | X_OK) == 0 else {
            return .failure(.notReadable(canonical, nil))
        }

        do {
            _ = try fileManager.contentsOfDirectory(atPath: path)
        } catch {
            return .failure(.notReadable(canonical, error.localizedDescription))
        }

        guard fileManager.isWritableFile(atPath: path),
              Darwin.access(path, W_OK) == 0 else {
            return .failure(.notWritable(canonical))
        }

        return .success(canonical)
    }

    public func displayPath(for url: URL) -> String {
        let path = url.standardizedFileURL.path
        let homePath = homeDirectory.standardizedFileURL.path
        if path == homePath {
            return "~"
        }
        let prefix = homePath.hasSuffix("/") ? homePath : homePath + "/"
        if path.hasPrefix(prefix) {
            return "~/" + String(path.dropFirst(prefix.count))
        }
        return path
    }

    // MARK: - Canonicalization & Hashing

    public static func canonicalRootURL(for url: URL) -> URL {
        URL(fileURLWithPath: canonicalPath(for: url), isDirectory: true).standardizedFileURL
    }

    public static func canonicalPath(for url: URL) -> String {
        let resolved = url.standardizedFileURL.resolvingSymlinksInPath().standardizedFileURL
        var path = resolved.path
        while path.count > 1 && path.hasSuffix("/") {
            path.removeLast()
        }
        return path
    }

    /// Deterministic 16-hex-character SHA-256 prefix of the canonical vault root path.
    public static func stableVaultHash(for rootURL: URL) -> String {
        let canonical = canonicalPath(for: rootURL)
        let digest = SHA256.hash(data: Data(canonical.utf8))
        return digest.prefix(8).map { String(format: "%02x", $0) }.joined()
    }

    private static func xdgStateBaseURL(
        environment: [String: String],
        homeDirectory: URL
    ) -> URL {
        if let raw = environment["XDG_STATE_HOME"]?.trimmingCharacters(in: .whitespacesAndNewlines),
           !raw.isEmpty {
            return URL(fileURLWithPath: expandingTilde(raw, homeDirectory: homeDirectory), isDirectory: true)
                .standardizedFileURL
        }
        return homeDirectory
            .appendingPathComponent(".local", isDirectory: true)
            .appendingPathComponent("state", isDirectory: true)
            .standardizedFileURL
    }

    private static func expandingTilde(_ raw: String, homeDirectory: URL) -> String {
        if raw == "~" {
            return homeDirectory.path
        }
        if raw.hasPrefix("~/") {
            return homeDirectory.appendingPathComponent(String(raw.dropFirst(2))).path
        }
        return (raw as NSString).expandingTildeInPath
    }

    private func nearestExistingAncestor(of url: URL) -> URL? {
        var current = url.deletingLastPathComponent().standardizedFileURL
        while true {
            if fileManager.fileExists(atPath: current.path) {
                return current
            }
            let parent = current.deletingLastPathComponent().standardizedFileURL
            if parent.path == current.path {
                return nil
            }
            current = parent
        }
    }
}
