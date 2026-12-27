import Foundation

/// Lightweight recursive DispatchSource watcher covering `~/Notes`, books, and chapters.
public final class NotesDirectoryWatcher: @unchecked Sendable {
    public let rootURL: URL
    public let debounceInterval: TimeInterval
    private let onChange: @Sendable () -> Void

    private let lock = NSLock()
    private var sources: [DispatchSourceFileSystemObject] = []
    private var debounceWorkItem: DispatchWorkItem?
    private let queue = DispatchQueue(label: "com.dotfiles.notes.directory-watcher", qos: .utility)
    private var isRunning = false

    public init(
        rootURL: URL,
        debounceInterval: TimeInterval = 0.25,
        onChange: @escaping @Sendable () -> Void
    ) {
        self.rootURL = rootURL.standardizedFileURL
        self.debounceInterval = debounceInterval
        self.onChange = onChange
    }

    deinit {
        stop()
    }

    public func start() {
        lock.withLock {
            isRunning = true
        }
        rebuildWatchers()
    }

    public func stop() {
        let oldSources = lock.withLock { () -> [DispatchSourceFileSystemObject] in
            isRunning = false
            debounceWorkItem?.cancel()
            debounceWorkItem = nil
            let prev = sources
            sources = []
            return prev
        }
        for src in oldSources {
            src.cancel()
        }
    }

    private func rebuildWatchers() {
        let running = lock.withLock { isRunning }
        guard running else { return }

        let fm = FileManager.default
        let maxWatchedDirectories = 64
        var directories: [URL] = [rootURL]
        if let books = try? fm.contentsOfDirectory(
            at: rootURL,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) {
            for book in books where (try? book.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
                guard directories.count < maxWatchedDirectories else { break }
                directories.append(book)
                if let chapters = try? fm.contentsOfDirectory(
                    at: book,
                    includingPropertiesForKeys: [.isDirectoryKey],
                    options: [.skipsHiddenFiles]
                ) {
                    for ch in chapters where (try? ch.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
                        guard directories.count < maxWatchedDirectories else { break }
                        directories.append(ch)
                        let assetsURL = ch.appendingPathComponent(NotesLibraryStore.assetsFolderName, isDirectory: true)
                        if directories.count < maxWatchedDirectories, fm.fileExists(atPath: assetsURL.path) {
                            directories.append(assetsURL)
                        }
                    }
                }
            }
        }

        var newSources: [DispatchSourceFileSystemObject] = []
        for dir in directories {
            let fd = open(dir.path, O_EVTONLY)
            guard fd >= 0 else { continue }
            let src = DispatchSource.makeFileSystemObjectSource(
                fileDescriptor: fd,
                eventMask: [.write, .rename, .delete, .extend, .attrib, .link],
                queue: queue
            )
            src.setEventHandler { [weak self] in
                self?.scheduleNotification()
            }
            src.setCancelHandler {
                close(fd)
            }
            newSources.append(src)
        }

        let (oldSources, shouldResume) = lock.withLock { () -> ([DispatchSourceFileSystemObject], Bool) in
            let prev = sources
            if isRunning {
                sources = newSources
                return (prev, true)
            } else {
                sources = []
                return (prev, false)
            }
        }
        for old in oldSources { old.cancel() }
        // Always resume a newly created DispatchSource before cancelling to avoid libdispatch traps.
        for src in newSources {
            src.resume()
            if !shouldResume {
                src.cancel()
            }
        }
    }

    private func scheduleNotification() {
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            guard self.lock.withLock({ self.isRunning }) else { return }
            self.rebuildWatchers()
            self.onChange()
        }
        let previous = lock.withLock { () -> DispatchWorkItem? in
            let prev = debounceWorkItem
            debounceWorkItem = work
            return prev
        }
        previous?.cancel()
        queue.asyncAfter(deadline: .now() + debounceInterval, execute: work)
    }
}
