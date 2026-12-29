import AppKit
import Foundation
import ImageIO
import NotesCore
import UniformTypeIdentifiers

public enum PastedImageSource: Equatable, Sendable {
    case fileURL(URL)
    case data(Data, preferredName: String, fileExtension: String)
}

public enum NotesImagePasteboard {
    public static let supportedContentTypes: [UTType] = {
        var types: [UTType] = [.png, .jpeg, .gif, .tiff, .bmp]
        if let webp = UTType("org.webmproject.webp") { types.append(webp) }
        if let heic = UTType("public.heic") { types.append(heic) }
        return types
    }()

    private static let rawPasteboardTypes: [(NSPasteboard.PasteboardType, String)] = [
        (.png, "png"),
        (NSPasteboard.PasteboardType(UTType.jpeg.identifier), "jpg"),
        (NSPasteboard.PasteboardType(UTType.gif.identifier), "gif"),
        (NSPasteboard.PasteboardType("org.webmproject.webp"), "webp"),
        (NSPasteboard.PasteboardType("public.heic"), "heic")
    ]

    public static func extractImages(from pasteboard: NSPasteboard = .general) -> [PastedImageSource] {
        // 1. Check Finder/file URLs first. If file URLs are present on the pasteboard,
        // NEVER fall through to Finder's TIFF file-icon preview representation.
        let fileURLs = extractFileURLs(from: pasteboard)
        if !fileURLs.isEmpty {
            var seen: Set<URL> = []
            var valid: [PastedImageSource] = []
            for url in fileURLs {
                let standardized = url.standardizedFileURL
                guard !seen.contains(standardized),
                      isSupportedReadableImageFile(at: standardized) else {
                    continue
                }
                seen.insert(standardized)
                valid.append(.fileURL(standardized))
            }
            return valid
        }

        // 2. Inspect raw image pasteboard items in fidelity order.
        var extracted: [PastedImageSource] = []
        for item in pasteboard.pasteboardItems ?? [] {
            var matched = false
            for (pbType, ext) in rawPasteboardTypes {
                if let rawData = item.data(forType: pbType),
                   NotesLibraryStore.isValidImageData(rawData) {
                    extracted.append(.data(rawData, preferredName: "pasted-image", fileExtension: ext))
                    matched = true
                    break
                }
            }
            if !matched,
               let tiffData = item.data(forType: .tiff),
               let pngData = pngData(fromTIFF: tiffData),
               NotesLibraryStore.isValidImageData(pngData) {
                extracted.append(.data(pngData, preferredName: "pasted-image", fileExtension: "png"))
            }
        }
        if !extracted.isEmpty {
            return extracted
        }

        // 3. Fallback for legacy/custom NSImage pasteboard writers.
        if let image = NSImage(pasteboard: pasteboard),
           let pngData = pngData(from: image),
           NotesLibraryStore.isValidImageData(pngData) {
            return [.data(pngData, preferredName: "pasted-image", fileExtension: "png")]
        }

        return []
    }

    public static func hasImage(on pasteboard: NSPasteboard = .general) -> Bool {
        !extractImages(from: pasteboard).isEmpty
    }

    @discardableResult
    public static func copyImage(at url: URL, to pasteboard: NSPasteboard = .general) -> Bool {
        guard let image = NSImage(contentsOf: url) else { return false }
        let item = NSPasteboardItem()
        var wroteAny = false

        if url.pathExtension.lowercased() == "png",
           let raw = try? Data(contentsOf: url),
           NotesLibraryStore.isValidImageData(raw) {
            item.setData(raw, forType: .png)
            wroteAny = true
        } else if let png = pngData(from: image) {
            item.setData(png, forType: .png)
            wroteAny = true
        }

        if let tiff = image.tiffRepresentation {
            item.setData(tiff, forType: .tiff)
            wroteAny = true
        }

        guard wroteAny else { return false }
        pasteboard.clearContents()
        return pasteboard.writeObjects([item])
    }

    public static func isSupportedReadableImageFile(at url: URL) -> Bool {
        var isDir: ObjCBool = false
        guard url.isFileURL,
              FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir),
              !isDir.boolValue,
              NotesLibraryStore.normalizedImageExtension(url.pathExtension) != nil,
              let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              CGImageSourceGetCount(source) > 0,
              CGImageSourceCreateImageAtIndex(source, 0, nil) != nil else {
            return false
        }
        return true
    }

    private static func extractFileURLs(from pasteboard: NSPasteboard) -> [URL] {
        var urls: [URL] = []
        if let objects = pasteboard.readObjects(
            forClasses: [NSURL.self],
            options: [.urlReadingFileURLsOnly: true]
        ) as? [URL], !objects.isEmpty {
            urls.append(contentsOf: objects)
        }
        if urls.isEmpty {
            for item in pasteboard.pasteboardItems ?? [] {
                if let raw = item.string(forType: .fileURL),
                   let url = URL(string: raw),
                   url.isFileURL {
                    urls.append(url)
                }
            }
        }
        return urls
    }

    private static func pngData(fromTIFF data: Data) -> Data? {
        if let rep = NSBitmapImageRep(data: data),
           let png = rep.representation(using: .png, properties: [:]) {
            return png
        }
        if let image = NSImage(data: data) {
            return pngData(from: image)
        }
        return nil
    }

    private static func pngData(from image: NSImage) -> Data? {
        guard let tiff = image.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff) else {
            return nil
        }
        return rep.representation(using: .png, properties: [:])
    }
}
