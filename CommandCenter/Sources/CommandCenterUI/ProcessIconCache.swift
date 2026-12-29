import AppKit
import CommandCenterCore
import SwiftUI

/// Bounded main-actor cache of real macOS application icons resolved safely from
/// bundle identifiers and `.app` bundle paths (never probing live PIDs for historical records).
@MainActor
public final class ProcessIconCache {
    public static let shared = ProcessIconCache()

    private enum CacheEntry {
        case image(NSImage)
        case missing
    }

    private var cache: [String: CacheEntry] = [:]
    private var insertionOrder: [String] = []
    private let maxEntries = 256

    public init() {}

    public func icon(bundleIdentifier: String?, binaryPath: String) -> NSImage? {
        let key = cacheKey(bundleIdentifier: bundleIdentifier, binaryPath: binaryPath)
        guard !key.isEmpty else { return nil }

        if let cached = cache[key] {
            switch cached {
            case .image(let img): return img
            case .missing: return nil
            }
        }

        let resolved = resolveRealIcon(bundleIdentifier: bundleIdentifier, binaryPath: binaryPath)
        store(resolved, forKey: key)
        return resolved
    }

    private func cacheKey(bundleIdentifier: String?, binaryPath: String) -> String {
        if let bundleIdentifier, !bundleIdentifier.isEmpty {
            return "bid:\(bundleIdentifier)"
        }
        if let appPath = extractAppBundlePath(from: binaryPath) {
            return "app:\(appPath)"
        }
        return ""
    }

    private func resolveRealIcon(bundleIdentifier: String?, binaryPath: String) -> NSImage? {
        if let bundleIdentifier, !bundleIdentifier.isEmpty,
           let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleIdentifier) {
            return NSWorkspace.shared.icon(forFile: appURL.path)
        }
        if let appPath = extractAppBundlePath(from: binaryPath),
           FileManager.default.fileExists(atPath: appPath) {
            return NSWorkspace.shared.icon(forFile: appPath)
        }
        return nil
    }

    private func extractAppBundlePath(from binaryPath: String) -> String? {
        guard !binaryPath.isEmpty else { return nil }
        guard let range = binaryPath.range(of: ".app/") else {
            return binaryPath.hasSuffix(".app") ? binaryPath : nil
        }
        return String(binaryPath[..<range.upperBound].dropLast())
    }

    private func store(_ image: NSImage?, forKey key: String) {
        if cache[key] == nil {
            insertionOrder.append(key)
        }
        cache[key] = image.map { .image($0) } ?? .missing

        if insertionOrder.count > maxEntries {
            let overflow = insertionOrder.count - maxEntries
            for oldKey in insertionOrder.prefix(overflow) {
                cache.removeValue(forKey: oldKey)
            }
            insertionOrder.removeFirst(overflow)
        }
    }
}

public struct ProcessAppIconView: View {
    let bundleIdentifier: String?
    let binaryPath: String
    let category: ProcessCategory
    let size: CGFloat
    let theme: DotfilesThemePalette

    public init(
        bundleIdentifier: String?,
        binaryPath: String,
        category: ProcessCategory,
        size: CGFloat = 16,
        theme: DotfilesThemePalette
    ) {
        self.bundleIdentifier = bundleIdentifier
        self.binaryPath = binaryPath
        self.category = category
        self.size = size
        self.theme = theme
    }

    public var body: some View {
        if let nsImage = ProcessIconCache.shared.icon(
            bundleIdentifier: bundleIdentifier,
            binaryPath: binaryPath
        ) {
            Image(nsImage: nsImage)
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fit)
                .frame(width: size, height: size)
                .accessibilityHidden(true)
        } else {
            let symbolName: String = {
                switch category {
                case .app: return "app"
                case .dev: return "terminal"
                case .system: return "gearshape"
                case .all, .issues: return "cpu"
                }
            }()
            Image(systemName: symbolName)
                .font(.system(size: max(10, size * 0.68), weight: .medium))
                .foregroundStyle(theme.fgSubtleColor)
                .frame(width: size, height: size)
                .accessibilityHidden(true)
        }
    }
}
