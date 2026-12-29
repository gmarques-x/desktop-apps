import AppKit
import FilesCore
import Foundation

@MainActor
@Observable
public final class FilesClipboard {
    public static let shared = FilesClipboard()

    public private(set) var items: [URL] = []
    public private(set) var itemPaths: Set<String> = []
    public private(set) var isCut = false
    @ObservationIgnored private var pasteboardChangeCount: Int = -1

    private init() {}

    public func copy(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        let std = urls.map(FileEntry.standardize)
        items = std
        itemPaths = Set(std.map(\.path))
        isCut = false
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.writeObjects(std as [NSURL])
        pasteboardChangeCount = pb.changeCount
    }

    public func cut(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        let std = urls.map(FileEntry.standardize)
        items = std
        itemPaths = Set(std.map(\.path))
        isCut = true
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.writeObjects(std as [NSURL])
        pasteboardChangeCount = pb.changeCount
    }

    public func clear() {
        items.removeAll()
        itemPaths.removeAll()
        isCut = false
    }

    public func resolveForPaste() -> (urls: [URL], isCut: Bool) {
        let pb = NSPasteboard.general
        if pb.changeCount == pasteboardChangeCount && !items.isEmpty {
            return (items, isCut)
        }
        if let urls = pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL],
           !urls.isEmpty {
            return (urls, false)
        }
        return ([], false)
    }
}
