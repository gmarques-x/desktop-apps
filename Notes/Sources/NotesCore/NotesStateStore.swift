import Foundation

public final class NotesStateStore: @unchecked Sendable {
    public let stateURL: URL
    private let fileManager: FileManager

    public init(
        stateURL: URL = NotesStateStore.defaultStateURL(),
        fileManager: FileManager = .default
    ) {
        self.stateURL = stateURL
        self.fileManager = fileManager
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
        try fileManager.createDirectory(at: dir, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(state)
        try data.write(to: stateURL, options: .atomic)
    }
}
