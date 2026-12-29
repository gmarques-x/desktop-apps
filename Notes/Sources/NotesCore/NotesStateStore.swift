import Foundation

public final class NotesStateStore: @unchecked Sendable {
    public let stateURL: URL
    private let fileManager: FileManager

    /// Private sibling directory next to `stateURL` used for version snapshots and deleted-page recovery.
    public var historyDirectoryURL: URL {
        Self.historyDirectoryURL(forStateURL: stateURL)
    }

    public init(
        stateURL: URL = NotesStateStore.defaultStateURL(),
        fileManager: FileManager = .default
    ) {
        self.stateURL = stateURL.standardizedFileURL
        self.fileManager = fileManager
    }

    public static func historyDirectoryURL(forStateURL stateURL: URL) -> URL {
        let standardized = stateURL.standardizedFileURL
        let rawStem = standardized.deletingPathExtension().lastPathComponent
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanStem = rawStem.isEmpty ? "notes-state" : rawStem.trimmingCharacters(in: CharacterSet(charactersIn: "."))
        let dirName = ".\(cleanStem.isEmpty ? "notes-state" : cleanStem)-history"
        return standardized
            .deletingLastPathComponent()
            .appendingPathComponent(dirName, isDirectory: true)
            .standardizedFileURL
    }

    public static func defaultStateURL(
        environment: [String: String] = ProcessInfo.processInfo.environment,
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> URL {
        let base: URL
        if let raw = environment["XDG_STATE_HOME"]?.trimmingCharacters(in: .whitespacesAndNewlines),
           !raw.isEmpty {
            base = URL(fileURLWithPath: (raw as NSString).expandingTildeInPath, isDirectory: true)
        } else {
            base = homeDirectory
                .appendingPathComponent(".local", isDirectory: true)
                .appendingPathComponent("state", isDirectory: true)
        }
        return base
            .appendingPathComponent("dotfiles", isDirectory: true)
            .appendingPathComponent("notes-state.json", isDirectory: false)
    }

    public func load() -> NotesPersistedState {
        guard let data = try? Data(contentsOf: stateURL),
              let state = try? JSONDecoder().decode(NotesPersistedState.self, from: data) else {
            return NotesPersistedState()
        }
        return state
    }

    public func save(_ state: NotesPersistedState) throws {
        let dir = stateURL.deletingLastPathComponent()
        try fileManager.createDirectory(
            at: dir,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(state)
        try data.write(to: stateURL, options: .atomic)
        try? fileManager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: stateURL.path)
    }
}
