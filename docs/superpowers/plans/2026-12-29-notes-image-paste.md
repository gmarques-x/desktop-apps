# Notes Image Paste & Inline Image Blocks Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Enable pasting, dragging, and picking images into `Notes` pages, saving them into `<Chapter>/assets/` as standard Markdown `![alt](assets/<file>)` blocks with auto-fit inline display, hover actions, and a click-to-zoom lightbox.

**Architecture:** Extend `NotesCore` with a dedicated `.image(alt:relativePath:)` block kind, safe single-segment `assets/` image validation/parsing/serialization, and unified chapter asset lifecycle (save, import, duplicate, move, delete) covering both `.diagram.json` and images. Add a testable `NotesImagePasteboard` helper and `ImageInlineBlockView` + `ImageLightboxView` in `NotesUI`, then wire `BlockNSTextView.paste(_:)`, page-level `Edit → Paste`, drag-and-drop, and `/image` slash command through `PageEditorView`, `BlockRowView`, `NotesWorkspaceStore`, and `NotesAppDelegate`.

**Tech Stack:** Swift 6.0, macOS 15.0+, SwiftUI, AppKit (`NSPasteboard`, `NSImage`, `NSOpenPanel`, `NSEvent`), `ImageIO`, `UniformTypeIdentifiers`, `DotfilesUI`, Swift Testing (`Testing`).

**Spec:** `docs/superpowers/specs/2026-12-29-notes-image-paste-design.md`

## Global Constraints

- Swift 6.0, macOS 15.0+, Apple system frameworks (`SwiftUI`, `AppKit`, `ImageIO`, `UniformTypeIdentifiers`) + `DotfilesUI` only; zero external SPM dependencies.
- Zero SwiftUI `@State` macros anywhere in `Notes` (use `@Observable` / `@Bindable` or `@StateObject` with `ObservableObject` holders).
- Atomic file writes (`.atomic`); tests operate strictly on temporary directories and unique pasteboards (`NSPasteboard.withUniqueName()`), never real `~/Notes` or the user's real general clipboard.
- Contrast-safe across all 14 `DotfilesThemePalette` palettes; `bash tests/run-all.sh --swift-tests` must pass with exit `0`.
- Keep existing `MarkdownBlockCodec` diagram helpers (`isSafeAssetRelativePath`, `referencedDiagramRelativePaths`, `rewritingDiagramLink`) intact and non-`assets/` image links (e.g. `images/cat.png`, `https://...`) preserved as `.rawMarkdown`.

## Review Focus

1. **Finder copy of a non-image file (e.g., `.md` or `.txt`) puts both `fileURL` and a `.tiff` Finder icon on `NSPasteboard`:** `NotesImagePasteboard.extractImages(from:)` must detect the file-URL list, reject non-images, and return `[]` rather than falling through to paste a Finder document icon (pinned in Task 3).
2. **Finder copy of a JPEG/GIF image file puts both `fileURL` and a low-res `.tiff` icon on `NSPasteboard`:** `NotesImagePasteboard.extractImages(from:)` must prioritize the file URL so original full-resolution bytes and extension are preserved instead of a TIFF thumbnail (pinned in Task 3).
3. **Corrupted or fake-extension image file (e.g., plain text bytes saved as `fake.png`):** `NotesLibraryStore.saveInlineImage` / `importInlineImage` and `NotesImagePasteboard.extractImages` must verify decodable image data via `ImageIO` and reject invalid files without writing corrupt bytes to `assets/` (pinned in Tasks 2 & 3).
4. **Mixed-asset chapter lifecycle (page referencing both `.diagram.json` and `.png`/`.jpg` assets, some shared with another page and some exclusive):** `duplicatePage`, `moveItem`, `sharedAssetCount`, and `deleteItem` must preserve each asset's real extension, rewrite links cleanly, preserve shared assets, and never delete path-traversal or external image paths (pinned in Task 2).
5. **Deleting an image block and pressing `⌘Z` Undo / `⇧⌘Z` Redo:** Removing an image block leaves its file on disk in `<Chapter>/assets/` so `PageUndoStack` undo restores the `.image` block with its backing file intact (pinned in Task 4).

---

### Task 1: `NotesCore` Image Block Model, Codec & Safe Asset Validation

**Files:**
- Modify: `Notes/Sources/NotesCore/MarkdownBlock.swift:48-90`
- Modify: `Notes/Sources/NotesCore/MarkdownBlockCodec.swift:59-72,119-125,180-200,320-335,480-560`
- Modify: `Notes/Sources/NotesCore/NotesLibraryStore.swift:26-31` (declare `supportedImageExtensions` & `normalizedImageExtension`)
- Modify: `Notes/Sources/NotesUI/BlockRowView.swift:402-425` (exhaustive-switch placeholder for `.image`, replaced by `ImageInlineBlockView` in Task 4)
- Test: `Notes/Tests/NotesCoreTests/MarkdownBlockCodecTests.swift`
- Test: `Notes/Tests/NotesCoreTests/ReviewFixRegressionTests.swift`

**Interfaces:**
- Consumes: Existing `MarkdownBlockKind`, `MarkdownBlockCodec`, `NotesLibraryStore`.
- Produces:
  - `MarkdownBlockKind.image(alt: String, relativePath: String)` (`isTextEditable == false`, `plainText == alt`)
  - `NotesLibraryStore.supportedImageExtensions: [String]` (`["png", "jpg", "jpeg", "gif", "webp", "heic", "tiff", "tif", "bmp"]`)
  - `NotesLibraryStore.normalizedImageExtension(_ raw: String) -> String?`
  - `MarkdownBlockCodec.isSafeImageRelativePath(_ path: String) -> Bool`
  - `MarkdownBlockCodec.isSafeInlineAssetRelativePath(_ path: String) -> Bool`
  - `MarkdownBlockCodec.referencedInlineAssetRelativePaths(in markdown: String) -> [String]`
  - `MarkdownBlockCodec.rewritingInlineAssetLink(in markdown: String, from oldPath: String, to newPath: String) -> String`

- [ ] **Step 1: Write failing codec & security tests**

Add to `Notes/Tests/NotesCoreTests/MarkdownBlockCodecTests.swift`:
```swift
@Test("Round-trip inline image blocks under assets/ while preserving non-assets links as rawMarkdown")
func testInlineImageRoundTripAndFiltering() {
    let md = """
    Intro paragraph.

    ![Screenshot](assets/shot-1.png)

    ![](assets/photo.JPG)

    ![External](https://example.com/a.png)

    ![Outside](images/cat.png)

    ![Diagram](assets/flow.diagram.json)
    """

    let doc = MarkdownBlockCodec.parse(md, pageTitle: "Images")
    #expect(doc.blocks.contains { $0.kind == .image(alt: "Screenshot", relativePath: "assets/shot-1.png") })
    #expect(doc.blocks.contains { $0.kind == .image(alt: "", relativePath: "assets/photo.JPG") })
    #expect(doc.blocks.contains { $0.kind == .diagram(title: "Diagram", relativePath: "assets/flow.diagram.json") })
    #expect(doc.blocks.contains { $0.kind == .rawMarkdown("![External](https://example.com/a.png)") })
    #expect(doc.blocks.contains { $0.kind == .rawMarkdown("![Outside](images/cat.png)") })

    let imageBlock = MarkdownBlockKind.image(alt: "Hero", relativePath: "assets/hero.webp")
    #expect(imageBlock.isTextEditable == false)
    #expect(imageBlock.plainText == "Hero")

    let serialized = MarkdownBlockCodec.serialize(doc)
    let reparsed = MarkdownBlockCodec.parse(serialized, pageTitle: "Images")
    #expect(reparsed.blocks.map(\.kind) == doc.blocks.map(\.kind))
}

@Test("Inline asset reference helpers extract and rewrite both diagrams and images outside code fences")
func testInlineAssetReferenceHelpers() {
    let md = """
    ```markdown
    ![FencedImg](assets/fenced.png)
    ![FencedDiag](assets/fenced.diagram.json)
    ```

    ![Shot](assets/shot.png)

    ![Flow](assets/flow.diagram.json)

    ![Dup](assets/shot.png)
    """
    #expect(MarkdownBlockCodec.referencedInlineAssetRelativePaths(in: md) == [
        "assets/shot.png",
        "assets/flow.diagram.json"
    ])
    #expect(MarkdownBlockCodec.referencedDiagramRelativePaths(in: md) == [
        "assets/flow.diagram.json"
    ])

    let rewritten = MarkdownBlockCodec.rewritingInlineAssetLink(
        in: md,
        from: "assets/shot.png",
        to: "assets/shot-copy.png"
    )
    #expect(rewritten.contains("![FencedImg](assets/fenced.png)"))
    #expect(rewritten.contains("![Shot](assets/shot-copy.png)"))
    #expect(rewritten.contains("![Dup](assets/shot-copy.png)"))
    #expect(rewritten.contains("![Flow](assets/flow.diagram.json)"))
}
```

Add to `Notes/Tests/NotesCoreTests/ReviewFixRegressionTests.swift`:
```swift
@Test("Path traversal and unsupported image extensions stay rawMarkdown")
func testPathTraversalImageLinksRejected() {
    let md = """
    ![Escape](../secret.png)

    ![Abs](/tmp/outside.png)

    ![Nested](assets/sub/bad.png)

    ![Hidden](assets/.hidden.png)

    ![BadExt](assets/script.svg)

    ![Valid](assets/good.heic)
    """
    let doc = MarkdownBlockCodec.parse(md, pageTitle: "SafeImg")
    let images = doc.blocks.compactMap { b -> String? in
        if case let .image(_, rel) = b.kind { return rel }
        return nil
    }
    #expect(images == ["assets/good.heic"])
    #expect(MarkdownBlockCodec.referencedInlineAssetRelativePaths(in: md) == ["assets/good.heic"])
}
```

- [ ] **Step 2: Run tests to verify they fail**

Run: `swift test --package-path Notes --filter MarkdownBlockCodecTests`
Expected: FAIL to compile because `.image`, `referencedInlineAssetRelativePaths`, and `rewritingInlineAssetLink` do not exist yet.

- [ ] **Step 3: Implement image block kind, supported extension list, and codec support**

- In `Notes/Sources/NotesCore/NotesLibraryStore.swift`:
  - Add `public static let supportedImageExtensions: [String] = ["png", "jpg", "jpeg", "gif", "webp", "heic", "tiff", "tif", "bmp"]`.
  - Add `public static func normalizedImageExtension(_ raw: String) -> String?` stripping leading `.`, lowercasing, and checking membership in `supportedImageExtensions`.
- In `Notes/Sources/NotesCore/MarkdownBlock.swift`:
  - Add `case image(alt: String, relativePath: String)` to `MarkdownBlockKind`.
  - Return `false` in `isTextEditable` and `alt` in `plainText`.
- In `Notes/Sources/NotesCore/MarkdownBlockCodec.swift`:
  - Add `public static func isSafeImageRelativePath(_ path: String) -> Bool` (single-segment `assets/<name>.<ext>`, no leading `/`, no `\`, no `\0`, no `.` / `..` / leading `.`, non-empty stem before extension, `NotesLibraryStore.normalizedImageExtension(ext) != nil`).
  - Add `public static func isSafeInlineAssetRelativePath(_ path: String) -> Bool` (`isSafeAssetRelativePath(path) || isSafeImageRelativePath(path)`).
  - Add `private static func parseImageLine(_ trimmed: String) -> (alt: String, path: String)?` matching `![alt](path)` when `isSafeImageRelativePath(path)` is true; handle it in `parse(_:pageTitle:)` right after `parseDiagramLine` and break paragraph accumulation on it.
  - Serialize `case let .image(alt, relativePath): chunks.append("![\(alt)](\(relativePath))")` in `serialize(_:)`.
  - Add `public static func referencedInlineAssetRelativePaths(in markdown: String) -> [String]` and `public static func rewritingInlineAssetLink(in markdown: String, from oldPath: String, to newPath: String) -> String`, both skipping fenced ` ``` ` code blocks and handling both diagram and image lines. Keep `isSafeAssetRelativePath`, `referencedDiagramRelativePaths`, and `rewritingDiagramLink` unchanged in behavior.
- In `Notes/Sources/NotesUI/BlockRowView.swift`:
  - Add a temporary `case let .image(_, relativePath): Text(relativePath)` branch in `blockContent` so `NotesUI` stays exhaustively compilable until Task 4 wires `ImageInlineBlockView`.

- [ ] **Step 4: Run `NotesCore` codec & regression tests**

Run: `swift test --package-path Notes --filter "MarkdownBlockCodecTests|ReviewFixRegressionTests"`
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add Notes/Sources/NotesCore/MarkdownBlock.swift Notes/Sources/NotesCore/MarkdownBlockCodec.swift Notes/Sources/NotesCore/NotesLibraryStore.swift Notes/Sources/NotesUI/BlockRowView.swift Notes/Tests/NotesCoreTests/MarkdownBlockCodecTests.swift Notes/Tests/NotesCoreTests/ReviewFixRegressionTests.swift
git commit -m "feat(notes): add image block kind and safe Markdown codec helpers"
```

---

### Task 2: `NotesLibraryStore` Image Persistence & Unified Asset Lifecycle

**Files:**
- Modify: `Notes/Sources/NotesCore/NotesLibraryStore.swift:1-460,550-620`
- Test: `Notes/Tests/NotesCoreTests/NotesLibraryStoreTests.swift`

**Interfaces:**
- Consumes: `MarkdownBlockCodec.isSafeAssetRelativePath`, `isSafeImageRelativePath`, `isSafeInlineAssetRelativePath`, `referencedInlineAssetRelativePaths`, `rewritingInlineAssetLink`, `NotesLibraryStore.supportedImageExtensions`, `normalizedImageExtension`.
- Produces:
  - `NotesLibraryError.unsupportedImage(String)`
  - `NotesLibraryStore.validatedInlineDiagramURL(relativePath: String, inChapter chapterURL: URL) -> URL?`
  - `NotesLibraryStore.validatedInlineImageURL(relativePath: String, inChapter chapterURL: URL) -> URL?`
  - `NotesLibraryStore.validatedInlineAssetURL(relativePath: String, inChapter chapterURL: URL) -> URL?` (now accepts both safe diagram and safe image relative paths)
  - `NotesLibraryStore.isValidImageData(_ data: Data) -> Bool` (checks non-empty and `ImageIO` `CGImageSourceCreateWithData` count > 0)
  - `NotesLibraryStore.saveInlineImage(data: Data, preferredName: String = "pasted-image", fileExtension: String = "png", forPageAt pageURL: URL) throws -> (url: URL, relativePath: String)`
  - `NotesLibraryStore.importInlineImage(from sourceURL: URL, forPageAt pageURL: URL) throws -> (url: URL, relativePath: String)`
  - `NotesLibraryStore.slugify(_ raw: String, fallback: String = "diagram") -> String`

- [ ] **Step 1: Write failing library persistence & lifecycle tests**

Add a tiny valid 1×1 PNG `Data` generator helper (using `CoreGraphics` + `ImageIO` `CGImageDestination` with zero binary fixture files) and add tests to `Notes/Tests/NotesCoreTests/NotesLibraryStoreTests.swift`:
```swift
@Test("saveInlineImage and importInlineImage deduplicate slugs, preserve format, and reject corrupt/unsupported files")
func testSaveAndImportInlineImages() throws {
    let (store, root) = try makeTempStore()
    defer { try? FileManager.default.removeItem(at: root) }

    let book = try store.createBook(named: "Work")
    let ch = try store.createChapter(named: "Design", in: book.url)
    let page = try store.createPage(named: "Specs", in: ch.url)
    let pngData = makeSyntheticImageData(typeIdentifier: "public.png")
    let jpegData = makeSyntheticImageData(typeIdentifier: "public.jpeg")

    let first = try store.saveInlineImage(data: pngData, preferredName: "Pasted Image!", fileExtension: "PNG", forPageAt: page.url)
    let second = try store.saveInlineImage(data: pngData, preferredName: "Pasted Image!", fileExtension: "png", forPageAt: page.url)
    #expect(first.relativePath == "assets/pasted-image.png")
    #expect(second.relativePath == "assets/pasted-image-2.png")
    #expect(try Data(contentsOf: first.url) == pngData)
    #expect(try Data(contentsOf: second.url) == pngData)

    // Import preserves exact JPEG bytes and extension.
    let srcJpg = root.appendingPathComponent("Hero Shot.JPEG")
    try jpegData.write(to: srcJpg)
    let imported = try store.importInlineImage(from: srcJpg, forPageAt: page.url)
    #expect(imported.relativePath == "assets/hero-shot.jpeg")
    #expect(try Data(contentsOf: imported.url) == jpegData)

    // Rejects unsupported extension.
    let txtFile = root.appendingPathComponent("notes.txt")
    try Data("hello".utf8).write(to: txtFile)
    #expect(throws: NotesLibraryError.self) {
        _ = try store.importInlineImage(from: txtFile, forPageAt: page.url)
    }

    // Rejects corrupted/fake-extension image without writing into assets/.
    let fakePng = root.appendingPathComponent("fake.png")
    try Data("not really a png".utf8).write(to: fakePng)
    #expect(throws: NotesLibraryError.self) {
        _ = try store.importInlineImage(from: fakePng, forPageAt: page.url)
    }
    let fakeDst = ch.url.appendingPathComponent("assets/fake.png")
    #expect(!FileManager.default.fileExists(atPath: fakeDst.path))
}

@Test("Mixed diagram + image assets duplicate, move across chapters, and respect shared/exclusive delete rules")
func testMixedDiagramAndImageAssetLifecycle() throws {
    let (store, root) = try makeTempStore()
    defer { try? FileManager.default.removeItem(at: root) }

    let book = try store.createBook(named: "Projects")
    let src = try store.createChapter(named: "Src", in: book.url)
    let dst = try store.createChapter(named: "Dst", in: book.url)
    let pngData = makeSyntheticImageData(typeIdentifier: "public.png")
    let jpgData = makeSyntheticImageData(typeIdentifier: "public.jpeg")

    let p1 = try store.createPage(named: "Main", in: src.url)
    let diag = try store.createInlineDiagram(title: "Arch", forPageAt: p1.url)
    let exclusiveImg = try store.saveInlineImage(data: pngData, preferredName: "screen", fileExtension: "png", forPageAt: p1.url)
    let sharedImg = try store.saveInlineImage(data: jpgData, preferredName: "shared", fileExtension: "jpg", forPageAt: p1.url)
    let outside = root.appendingPathComponent("outside.png")
    try pngData.write(to: outside)

    let body = """
    ![Arch](\(diag.relativePath))

    ![Screen](\(exclusiveImg.relativePath))

    ![Shared](\(sharedImg.relativePath))

    ![Escape](../../outside.png)
    """
    try Data(body.utf8).write(to: p1.url, options: .atomic)
    _ = try store.createPage(named: "Sibling", in: src.url, initialContent: "![Shared](\(sharedImg.relativePath))")

    // Duplicate clones all 3 safe assets preserving each extension (.diagram.json, .png, .jpg).
    let copy = try store.duplicatePage(at: p1.url)
    let copyRaw = try String(contentsOf: copy.url, encoding: .utf8)
    let copyRefs = MarkdownBlockCodec.referencedInlineAssetRelativePaths(in: copyRaw)
    #expect(copyRefs.count == 3)
    #expect(copyRefs.contains { $0.hasSuffix(".diagram.json") && $0 != diag.relativePath })
    #expect(copyRefs.contains { $0.hasSuffix(".png") && $0 != exclusiveImg.relativePath })
    #expect(copyRefs.contains { $0.hasSuffix(".jpg") && $0 != sharedImg.relativePath })
    for ref in copyRefs {
        #expect(FileManager.default.fileExists(atPath: src.url.appendingPathComponent(ref).path))
    }

    // Move p1 to dst migrates exclusive diagram + exclusive png, copies shared jpg.
    let movedURL = try store.moveItem(at: p1.url, toParent: dst.url)
    #expect(!FileManager.default.fileExists(atPath: diag.url.path))
    #expect(!FileManager.default.fileExists(atPath: exclusiveImg.url.path))
    #expect(FileManager.default.fileExists(atPath: sharedImg.url.path))
    #expect(FileManager.default.fileExists(atPath: dst.url.appendingPathComponent(diag.relativePath).path))
    #expect(FileManager.default.fileExists(atPath: dst.url.appendingPathComponent(exclusiveImg.relativePath).path))
    #expect(FileManager.default.fileExists(atPath: dst.url.appendingPathComponent(sharedImg.relativePath).path))

    // Delete moved page removes its 3 now-exclusive assets in dst without touching outside.png or src's sharedImg.
    let counts = store.sharedAssetCount(whenDeletingPageAt: movedURL)
    #expect(counts.exclusiveAssets.count == 3)
    #expect(counts.sharedAssets.isEmpty)
    let removed = try store.deleteItem(at: movedURL)
    #expect(removed == 3)
    #expect(FileManager.default.fileExists(atPath: outside.path))
    #expect(FileManager.default.fileExists(atPath: sharedImg.url.path))
}
```

- [ ] **Step 2: Run tests to verify they fail**

Run: `swift test --package-path Notes --filter NotesLibraryStoreTests`
Expected: FAIL to compile (`saveInlineImage`, `importInlineImage`, `unsupportedImage` not defined).

- [ ] **Step 3: Implement image persistence and unified asset lifecycle in `NotesLibraryStore.swift`**

- `import ImageIO` in `Notes/Sources/NotesCore/NotesLibraryStore.swift`.
- Add `case unsupportedImage(String)` to `NotesLibraryError` with user-readable `errorDescription`.
- Add `public static func isValidImageData(_ data: Data) -> Bool` using `CGImageSourceCreateWithData(data as CFData, nil)` and `CGImageSourceGetCount(src) > 0`.
- Add `public static func validatedInlineDiagramURL`, `validatedInlineImageURL`, and update `validatedInlineAssetURL` using a shared private containment check inside `<chapter>/assets/`.
- Add `private func uniqueAssetFileURL(baseName: String, ext: String, in parent: URL) -> URL` producing hyphen-suffixed collision names (`\(baseName)\(ext)`, `\(baseName)-2\(ext)`, ...) so Markdown image URLs contain no unencoded spaces.
- Update `slugify(_ raw: String, fallback: String = "diagram") -> String`.
- Implement `saveInlineImage(data:preferredName:fileExtension:forPageAt:)` validating `normalizedImageExtension`, `isValidImageData(data)`, creating `<Chapter>/assets/`, writing atomically to `uniqueAssetFileURL`.
- Implement `importInlineImage(from sourceURL: URL, forPageAt pageURL: URL)` validating regular existing file, `normalizedImageExtension(sourceURL.pathExtension)`, reading bytes, and delegating to `saveInlineImage`.
- Add `private static func assetStemAndExtension(for assetURL: URL) -> (stem: String, ext: String)` preserving `.diagram.json` vs `.<imgExt>`.
- Update `duplicatePage`, `moveItem`, `sharedAssetCount`, and `referencedAssetsByOtherPages` to use `MarkdownBlockCodec.referencedInlineAssetRelativePaths`, `rewritingInlineAssetLink`, and `assetStemAndExtension` (preserving exact extension for every asset).

- [ ] **Step 4: Run `NotesLibraryStoreTests` to verify pass**

Run: `swift test --package-path Notes --filter NotesLibraryStoreTests`
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add Notes/Sources/NotesCore/NotesLibraryStore.swift Notes/Tests/NotesCoreTests/NotesLibraryStoreTests.swift
git commit -m "feat(notes): persist inline images and generalize chapter asset lifecycle"
```

---

### Task 3: `NotesImagePasteboard` & `ImageInlineBlockView` / `ImageLightboxView`

**Files:**
- Create: `Notes/Sources/NotesUI/NotesImagePasteboard.swift`
- Create: `Notes/Sources/NotesUI/ImageInlineBlockView.swift`
- Test: `Notes/Tests/NotesCoreTests/PageEditorLogicTests.swift`

**Interfaces:**
- Consumes: `NotesLibraryStore.normalizedImageExtension`, `NotesLibraryStore.isValidImageData`, `NotesThemePalette`, `DotfilesDesignTokens`, `DotfilesHoverModel`, `DotfilesIconButton`.
- Produces:
  - `public enum PastedImageSource: Equatable, Sendable { case fileURL(URL); case data(Data, preferredName: String, fileExtension: String) }`
  - `public enum NotesImagePasteboard`:
    - `public static func extractImages(from pasteboard: NSPasteboard = .general) -> [PastedImageSource]`
    - `public static func hasImage(on pasteboard: NSPasteboard = .general) -> Bool`
    - `@discardableResult public static func copyImage(at url: URL, to pasteboard: NSPasteboard = .general) -> Bool`
  - `public struct ImageInlineBlockView: View`:
    - `init(fileURL: URL, alt: String, relativePath: String, theme: NotesThemePalette, onZoom: @escaping () -> Void, onCopy: @escaping () -> Void, onReveal: @escaping () -> Void, onDelete: @escaping () -> Void)`
  - `public struct ImageLightboxView: View`:
    - `init(fileURL: URL, alt: String, theme: NotesThemePalette, onCopy: @escaping () -> Void, onReveal: @escaping () -> Void, onDismiss: @escaping () -> Void)`

- [ ] **Step 1: Write failing pasteboard extraction & copy round-trip tests**

Add to `Notes/Tests/NotesCoreTests/PageEditorLogicTests.swift` (using isolated `NSPasteboard.withUniqueName()` and `defer { pb.releaseGlobally() }` so tests never touch the system clipboard):
```swift
@MainActor
@Test("NotesImagePasteboard extracts raw PNG, TIFF-to-PNG fallback, Finder multi-file URLs, and ignores non-image Finder icons")
func testNotesImagePasteboardExtractionAndCopy() throws {
    let tmpDir = FileManager.default.temporaryDirectory
        .appendingPathComponent("NotesPasteboard-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tmpDir) }

    let pngBytes = makeTestImageData(typeIdentifier: "public.png")
    let jpgBytes = makeTestImageData(typeIdentifier: "public.jpeg")
    let tiffBytes = makeTestImageData(typeIdentifier: "public.tiff")

    // 1. Raw PNG clipboard data (e.g. screenshot)
    let pbRaw = NSPasteboard.withUniqueName()
    defer { pbRaw.releaseGlobally() }
    pbRaw.clearContents()
    pbRaw.setData(pngBytes, forType: .png)
    let rawExtracted = NotesImagePasteboard.extractImages(from: pbRaw)
    #expect(rawExtracted == [.data(pngBytes, preferredName: "pasted-image", fileExtension: "png")])

    // 2. TIFF-only clipboard converts cleanly to PNG
    let pbTiff = NSPasteboard.withUniqueName()
    defer { pbTiff.releaseGlobally() }
    pbTiff.clearContents()
    pbTiff.setData(tiffBytes, forType: .tiff)
    let tiffExtracted = NotesImagePasteboard.extractImages(from: pbTiff)
    #expect(tiffExtracted.count == 1)
    if case let .data(data, _, ext) = tiffExtracted.first {
        #expect(ext == "png")
        #expect(NotesLibraryStore.isValidImageData(data))
    } else {
        Issue.record("Expected PNG data from TIFF pasteboard")
    }

    // 3. Finder copy of JPEG + PNG puts BOTH fileURL and low-res TIFF icon -> must return fileURLs, NOT TIFF
    let jpgURL = tmpDir.appendingPathComponent("photo.jpg")
    let pngURL = tmpDir.appendingPathComponent("diagram.png")
    try jpgBytes.write(to: jpgURL)
    try pngBytes.write(to: pngURL)

    let pbFinderImg = NSPasteboard.withUniqueName()
    defer { pbFinderImg.releaseGlobally() }
    pbFinderImg.clearContents()
    let item1 = NSPasteboardItem()
    item1.setString(jpgURL.absoluteString, forType: .fileURL)
    item1.setData(tiffBytes, forType: .tiff)
    let item2 = NSPasteboardItem()
    item2.setString(pngURL.absoluteString, forType: .fileURL)
    pbFinderImg.writeObjects([item1, item2])
    let finderExtracted = NotesImagePasteboard.extractImages(from: pbFinderImg)
    #expect(finderExtracted == [.fileURL(jpgURL.standardizedFileURL), .fileURL(pngURL.standardizedFileURL)])

    // 4. Finder copy of a non-image .md file WITH a Finder TIFF icon must return [] (never paste doc icon!)
    let mdURL = tmpDir.appendingPathComponent("readme.md")
    try Data("# Hi".utf8).write(to: mdURL)
    let pbFinderDoc = NSPasteboard.withUniqueName()
    defer { pbFinderDoc.releaseGlobally() }
    pbFinderDoc.clearContents()
    let docItem = NSPasteboardItem()
    docItem.setString(mdURL.absoluteString, forType: .fileURL)
    docItem.setData(tiffBytes, forType: .tiff)
    pbFinderDoc.writeObjects([docItem])
    #expect(NotesImagePasteboard.extractImages(from: pbFinderDoc).isEmpty)

    // 5. Corrupted fake.png file URL is rejected
    let badPngURL = tmpDir.appendingPathComponent("corrupt.png")
    try Data("broken".utf8).write(to: badPngURL)
    let pbBad = NSPasteboard.withUniqueName()
    defer { pbBad.releaseGlobally() }
    pbBad.clearContents()
    pbBad.writeObjects([badPngURL as NSURL])
    #expect(NotesImagePasteboard.extractImages(from: pbBad).isEmpty)

    // 6. copyImage round-trips into extractImages
    let pbCopy = NSPasteboard.withUniqueName()
    defer { pbCopy.releaseGlobally() }
    #expect(NotesImagePasteboard.copyImage(at: pngURL, to: pbCopy) == true)
    let copied = NotesImagePasteboard.extractImages(from: pbCopy)
    #expect(copied.count == 1)
}
```

- [ ] **Step 2: Run test to verify it fails**

Run: `swift test --package-path Notes --filter testNotesImagePasteboardExtractionAndCopy`
Expected: FAIL to compile (`NotesImagePasteboard` not found).

- [ ] **Step 3: Implement `NotesImagePasteboard.swift` and `ImageInlineBlockView.swift`**

- Create `Notes/Sources/NotesUI/NotesImagePasteboard.swift`:
  - `extractImages(from pasteboard: NSPasteboard = .general) -> [PastedImageSource]`:
    1. Read file URLs via `pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]`. If non-empty, filter strictly to existing non-directory files with `NotesLibraryStore.normalizedImageExtension(url.pathExtension) != nil` and valid `ImageIO` source (`CGImageSourceCreateWithURL` count > 0), and return those `.fileURL(url.standardizedFileURL)` immediately (do NOT fall through to Finder's TIFF icon).
    2. Otherwise inspect `pasteboard.pasteboardItems ?? []` in fidelity order: `.png` (`png`), `public.jpeg` (`jpg`), `com.compuserve.gif` (`gif`), `org.webmproject.webp` (`webp`), `public.heic` (`heic`), then `.tiff` (converted via `NSBitmapImageRep` → PNG). Validate bytes with `NotesLibraryStore.isValidImageData`. If no item matched, fall back to `NSImage(pasteboard: pasteboard)` → `tiffRepresentation` → `NSBitmapImageRep` → PNG.
  - `copyImage(at url: URL, to pasteboard: NSPasteboard = .general) -> Bool`: loads `NSImage(contentsOf: url)`, encodes PNG + TIFF onto a single `NSPasteboardItem`, calls `pasteboard.clearContents()` and `pasteboard.writeObjects([item])`.
- Create `Notes/Sources/NotesUI/ImageInlineBlockView.swift` (zero `@State` macros):
  - `ImageInlineBlockView`: `@StateObject` `ImageLoaderHolder` + `DotfilesHoverModel`. Renders aspect-fit image up to column width (`maxHeight: 520`), `bg1Color` backing, `cardRadius` clip, `cardBorderColor` stroke, tap to `onZoom()`, hover top-right pill with Copy (`doc.on.doc`), Reveal (`folder`), Delete (`trash`) `DotfilesIconButton`s. Missing/unreadable file shows a clean fallback card (`photo.badge.exclamationmark`, path label, **Reveal Assets Folder**, **Remove Block**).
  - `ImageLightboxView`: dimmed backdrop (tap to dismiss), centered full-res aspect-fit image, bottom/top bar with caption (`alt.isEmpty ? fileURL.lastPathComponent : alt`), Copy, Reveal, and Close buttons, and an `@StateObject` `EscapeKeyMonitorHolder` installing an `NSEvent.addLocalMonitorForEvents(matching: .keyDown)` for keyCode `53` (`Esc`) removed cleanly on disappear/`deinit`.

- [ ] **Step 4: Run test to verify pass**

Run: `swift test --package-path Notes --filter testNotesImagePasteboardExtractionAndCopy`
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add Notes/Sources/NotesUI/NotesImagePasteboard.swift Notes/Sources/NotesUI/ImageInlineBlockView.swift Notes/Tests/NotesCoreTests/PageEditorLogicTests.swift
git commit -m "feat(notes): add image pasteboard helper, inline image card, and lightbox"
```

---

### Task 4: Editor Paste Routing, Drag-and-Drop, `/image` Command & Full Integration

**Files:**
- Modify: `Notes/Sources/NotesUI/SlashCommandPopover.swift:12-30`
- Modify: `Notes/Sources/NotesUI/InlineRichTextView.swift:260-360,795-810`
- Modify: `Notes/Sources/NotesUI/BlockRowView.swift:35-130,200-235,400-425,470-507`
- Modify: `Notes/Sources/NotesUI/NotesWorkspaceStore.swift:85-110`
- Modify: `Notes/Sources/NotesUI/NotesAppDelegate.swift:128-170`
- Modify: `Notes/Sources/NotesUI/PageEditorView.swift:10-65,220-450,505-630,750-875`
- Modify: `Notes/Sources/NotesUI/NotesRootView.swift:152-175`
- Test: `Notes/Tests/NotesCoreTests/PageEditorLogicTests.swift`

**Interfaces:**
- Consumes: Task 1 (`MarkdownBlockKind.image`), Task 2 (`NotesLibraryStore.saveInlineImage`, `importInlineImage`, `validatedInlineImageURL`, `validatedInlineDiagramURL`), Task 3 (`PastedImageSource`, `NotesImagePasteboard`, `ImageInlineBlockView`, `ImageLightboxView`).
- Produces:
  - `SlashCommandItem` entry `"image"` (`title: "Image"`, `systemImage: "photo"`)
  - `InlineRichTextView.onPasteImages: ([PastedImageSource]) -> Void`
  - `NotesWorkspaceStore.activePagePasteImageAction: (() -> Bool)?`
  - `PageEditorViewModel.lightboxImage: (url: URL, alt: String)?`
  - `PageEditorViewModel.insertingImageBlocks(_ imageBlocks: [MarkdownBlock], into document: MarkdownDocument, targetBlockID: UUID?, forceReplaceTarget: Bool = false) -> (document: MarkdownDocument, focusBlockID: UUID)`

- [ ] **Step 1: Write failing tests for `/image` command, block insertion semantics, and undo/redo asset preservation**

Add to `Notes/Tests/NotesCoreTests/PageEditorLogicTests.swift`:
```swift
@Test("Slash command filtering includes /image")
func testSlashCommandIncludesImage() {
    #expect(SlashCommandItem.all.contains { $0.id == "image" })
    let matches = SlashCommandItem.filtered(query: "img") + SlashCommandItem.filtered(query: "image")
    #expect(matches.contains { $0.id == "image" })
    #expect(SlashCommandItem.filtered(query: "photo").map(\.id) == ["image"])
}

@MainActor
@Test("PageEditorViewModel.insertingImageBlocks replaces empty paragraph, inserts below non-empty block, and appends on empty page")
func testInsertingImageBlocksPlacement() {
    let emptyPara = MarkdownBlock(kind: .paragraph([]))
    let textPara = MarkdownBlock(kind: .paragraph([InlineSpan(text: "Keep me")]))
    let img1 = MarkdownBlock(kind: .image(alt: "", relativePath: "assets/a.png"))
    let img2 = MarkdownBlock(kind: .image(alt: "b", relativePath: "assets/b.jpg"))

    // 1. Focused empty paragraph is replaced with images + trailing focused paragraph
    let doc1 = MarkdownDocument(title: "P", blocks: [emptyPara, textPara])
    let r1 = PageEditorViewModel.insertingImageBlocks([img1, img2], into: doc1, targetBlockID: emptyPara.id)
    #expect(r1.document.blocks.count == 4)
    #expect(r1.document.blocks[0].kind == img1.kind)
    #expect(r1.document.blocks[1].kind == img2.kind)
    #expect(r1.document.blocks[2].id == r1.focusBlockID)
    #expect(r1.document.blocks[2].kind == .paragraph([]))
    #expect(r1.document.blocks[3].id == textPara.id)

    // 2. Focused non-empty paragraph stays intact; image inserted immediately below + fresh paragraph focused
    let doc2 = MarkdownDocument(title: "P", blocks: [textPara])
    let r2 = PageEditorViewModel.insertingImageBlocks([img1], into: doc2, targetBlockID: textPara.id)
    #expect(r2.document.blocks.count == 3)
    #expect(r2.document.blocks[0].id == textPara.id)
    #expect(r2.document.blocks[1].kind == img1.kind)
    #expect(r2.document.blocks[2].id == r2.focusBlockID)
    #expect(r2.document.blocks[2].kind == .paragraph([]))

    // 3. No focused block appends images + trailing paragraph
    let doc3 = MarkdownDocument(title: "P", blocks: [])
    let r3 = PageEditorViewModel.insertingImageBlocks([img1], into: doc3, targetBlockID: nil)
    #expect(r3.document.blocks.count == 2)
    #expect(r3.document.blocks[0].kind == img1.kind)
    #expect(r3.document.blocks[1].id == r3.focusBlockID)
}

@MainActor
@Test("Deleting an image block preserves disk asset so Undo restores it cleanly")
func testDeleteImageBlockUndoPreservesAssetOnDisk() throws {
    let dir = FileManager.default.temporaryDirectory
        .appendingPathComponent("NotesImgUndo-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }

    let lib = NotesLibraryStore(rootURL: dir.appendingPathComponent("Notes"))
    let state = NotesStateStore(stateURL: dir.appendingPathComponent("state.json"))
    let ws = NotesWorkspaceStore(library: lib, stateStore: state, enableWatcher: false)

    let book = try lib.createBook(named: "B")
    let ch = try lib.createChapter(named: "C", in: book.url)
    let page = try lib.createPage(named: "P", in: ch.url, initialContent: "")
    let saved = try lib.saveInlineImage(data: makeTestImageData(typeIdentifier: "public.png"), forPageAt: page.url)

    ws.reloadLibrary()
    ws.selectEntry(page)

    let imgBlock = MarkdownBlock(kind: .image(alt: "", relativePath: saved.relativePath))
    let withImg = MarkdownDocument(title: "P", blocks: [imgBlock, MarkdownBlock(kind: .paragraph([]))])
    ws.updateActiveDocument(withImg, coalesceKey: nil)
    ws.saveActivePageImmediately()

    // Delete image block
    let withoutImg = MarkdownDocument(title: "P", blocks: [MarkdownBlock(kind: .paragraph([]))])
    ws.updateActiveDocument(withoutImg, coalesceKey: nil)
    ws.saveActivePageImmediately()
    #expect(FileManager.default.fileExists(atPath: saved.url.path))

    // Undo restores image block and file is still readable on disk
    ws.undoActivePage()
    #expect(ws.activeDocument?.blocks.contains { $0.kind == imgBlock.kind } == true)
    #expect(FileManager.default.fileExists(atPath: saved.url.path))

    // Redo removes it again cleanly
    ws.redoActivePage()
    #expect(ws.activeDocument?.blocks.contains { $0.kind == imgBlock.kind } == false)
}
```

- [ ] **Step 2: Run tests to verify they fail**

Run: `swift test --package-path Notes --filter "testSlashCommandIncludesImage|testInsertingImageBlocksPlacement|testDeleteImageBlockUndoPreservesAssetOnDisk"`
Expected: FAIL (`insertingImageBlocks` missing, `"image"` not in `SlashCommandItem.all`).

- [ ] **Step 3: Wire `/image`, paste routing, drag-and-drop, inline rendering, lightbox, and delete dialog copy**

- `Notes/Sources/NotesUI/SlashCommandPopover.swift`: append `SlashCommandItem(id: "image", title: "Image", subtitle: "Insert image from disk", systemImage: "photo", keywords: ["image", "photo", "picture", "png", "jpg", "screenshot", "img"], semantic: .green)` to `SlashCommandItem.all`.
- `Notes/Sources/NotesUI/InlineRichTextView.swift`:
  - Add `public let onPasteImages: ([PastedImageSource]) -> Void` (default `{ _ in }`).
  - At the top of `BlockNSTextView.paste(_ sender: Any?)`, call `NotesImagePasteboard.extractImages()`; if non-empty, call `coordinator?.parent.onPasteImages(images)` and `return`.
- `Notes/Sources/NotesUI/BlockRowView.swift`:
  - Add `onPasteImages`, `onZoomImage`, `onCopyImage`, and `onDropImageURLs` callbacks (with no-op defaults).
  - Forward `onPasteImages` to `InlineRichTextView`.
  - Render `case let .image(alt, relativePath):` using `NotesLibraryStore.validatedInlineImageURL(relativePath:inChapter:)` + `ImageInlineBlockView`, and update `.diagram` to call `validatedInlineDiagramURL`.
  - Set `topHandleOffset` (`10`) and `verticalPadding` (`6`) for `.image`.
  - Extend `.onDrop(of: [.fileURL, .plainText], isTargeted: nil)` so internal block reorder (`onDropBlock()`) runs first, otherwise resolve dropped `.fileURL` providers asynchronously and invoke `onDropImageURLs(urls)` on `@MainActor`.
- `Notes/Sources/NotesUI/NotesWorkspaceStore.swift`:
  - Add `@ObservationIgnored public var activePagePasteImageAction: (() -> Bool)?`.
- `Notes/Sources/NotesUI/NotesAppDelegate.swift`:
  - In `installMainMenu()`, rebind Edit menu's `"Paste"` item to `#selector(handlePaste)` with `target = self`.
  - Implement `@objc private func handlePaste()`:
    1. If `let tv = NSApp.keyWindow?.firstResponder as? NSTextView`, call `tv.paste(nil)` and return.
    2. Else if `let store`, `case .page = store.activeMode`, `store.inlinePrompt == nil`, `store.pendingMove == nil`, `store.pendingDelete == nil`, `store.activePagePasteImageAction?() == true`, return.
    3. Else `NSApp.sendAction(#selector(NSText.paste(_:)), to: nil, from: nil)`.
- `Notes/Sources/NotesUI/PageEditorView.swift`:
  - Add `public var lightboxImage: (url: URL, alt: String)?` to `PageEditorViewModel` (reset in `syncPage` on page switch) and implement `static func insertingImageBlocks(_:into:targetBlockID:forceReplaceTarget:)`.
  - Implement `insertImages(_ sources: [PastedImageSource], targetBlockID: UUID?, forceReplaceTarget: Bool = false) -> Bool` (saving/importing each source, sanitizing alt from filenames or `""` for clipboard pastes, updating document with `coalesceKey: nil`, calling `store.saveActivePageImmediately()`, focusing returned paragraph at `.start`, and warning toast if none valid).
  - Implement `presentImagePicker(forBlockID:)` via `NSOpenPanel` filtered to supported image `UTType`s and wire `item.id == "image"` in `applySlashCommand`.
  - Wire `store.activePagePasteImageAction`, update `activeDiagramMaximizeRequest` to use `validatedInlineDiagramURL`, wire `BlockRowView` image/drop callbacks, add `.onDrop(of: [.fileURL])` to the trailing blank area, and render `ImageLightboxView` at `.zIndex(40)` in the outer `ZStack` when `vm.lightboxImage != nil`.
- `Notes/Sources/NotesUI/NotesRootView.swift`:
  - Update `deleteDialogMessage` `.page` strings from `"diagram(s)"` to `"embedded asset(s)"` / `"exclusive asset(s)"` / `"shared asset(s)"`.

- [ ] **Step 4: Run full verification suite**

Run: `bash tests/run-all.sh --swift-tests`
Expected: Exit `0`; all shell/python/swiftc checks and all 6 Swift package test suites pass (including all new `NotesCoreTests`).

- [ ] **Step 5: Commit**

```bash
git add Notes/Sources/NotesUI/SlashCommandPopover.swift Notes/Sources/NotesUI/InlineRichTextView.swift Notes/Sources/NotesUI/BlockRowView.swift Notes/Sources/NotesUI/NotesWorkspaceStore.swift Notes/Sources/NotesUI/NotesAppDelegate.swift Notes/Sources/NotesUI/PageEditorView.swift Notes/Sources/NotesUI/NotesRootView.swift Notes/Tests/NotesCoreTests/PageEditorLogicTests.swift
git commit -m "feat(notes): wire image paste, drag-and-drop, /image picker, and lightbox"
```
