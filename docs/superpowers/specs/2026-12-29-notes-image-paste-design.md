# Notes Image Paste & Inline Image Blocks Design

- **Date:** 2026-12-29
- **App:** `Notes` (`NotesCore` + `NotesUI`)
- **Status:** Approved

## Intent & Why

Users want to paste images (screenshots, copied web images, or copied Finder image files) straight into a Notes page and see them rendered inline as native blocks—not collapsed raw Markdown cards—while keeping notes plain, Obsidian-compatible Markdown files on disk.

## Goals, Non-Goals & Anti-Goals

### Goals
- Paste images via `⌘V` (both while typing inside a block and at the page level when no text block is focused) from macOS screenshots, clipboard bitmaps/PNG/JPEG/TIFF/GIF/WebP/HEIC, or copied Finder image files (including multi-file paste).
- Save pasted/imported images into `<Chapter>/assets/<slug>.<ext>` (preserving original file bytes for copied image files; PNG encoding for raw clipboard bitmaps/TIFF) and embed via standard Markdown `![alt](assets/<file>)`.
- Render inline `.image` blocks cleanly at page column width (aspect-fit, capped height) with hover actions (**Copy Image**, **Reveal in Finder**, **Delete**) and a **click-to-zoom lightbox** modal (`Esc` or click outside to dismiss).
- Support drag-and-drop image files onto the page and a `/image` slash command (`NSOpenPanel` picker).
- Extend `NotesLibraryStore`'s existing chapter asset lifecycle (duplicate, move across chapters, delete shared/exclusive check) so inline images behave identically to inline diagrams.

### Non-Goals
- Per-image drag-to-resize widths or custom HTML `<img width="...">` / Obsidian `![alt|400]` extensions.
- Image editing/cropping/annotation inside Notes or pasting images inside diagram shapes.
- Downloading or caching remote `https://` image URLs (external image links remain safely preserved as `.rawMarkdown`).

### Anti-Goals
- Showing raw `![](assets/...)` Markdown syntax in the normal editing flow.
- Allowing path traversal (`../`, absolute paths, nested subfolders) when resolving or deleting image assets.
- Breaking `⌘Z` undo (removing an image block keeps the file in `assets/` until page deletion so undo/redo restores it losslessly).
- Using SwiftUI `@State` macros or adding external SPM dependencies.

## Constraints

- Swift 6.0, macOS 15.0+, Apple system frameworks (`SwiftUI`, `AppKit`, `UniformTypeIdentifiers`) + `DotfilesUI` only.
- Zero `@State` macros (use `@Observable` / `@Bindable` and `ObservableObject` holders).
- Atomic file writes (`.atomic`); tests run strictly against temporary directories (never real `~/Notes`).
- Contrast safe across all 14 `DotfilesThemePalette` palettes; `bash tests/run-all.sh --swift-tests` must pass.

## Approaches Considered

1. **Standard Markdown `![alt](assets/<file>)` + auto-fit inline image block + click-to-zoom lightbox *(Chosen)***
   - Saves image files into the existing `<Chapter>/assets/` folder and renders a dedicated `.image` block with hover actions, lightbox preview, drag-and-drop, and `/image` picker.
   - *Trade-off:* No custom per-image display width, in exchange for 100% standard Markdown that works cleanly in `Editor`'s Markdown preview, Obsidian, and Git.
2. **Per-image drag-to-resize width**
   - Adds an inline width drag handle, requiring non-standard `![alt|400](assets/...)` or `<img width="400">` HTML in `.md` files.
   - *Rejected:* Adds syntax drift and complexity the user did not want.
3. **Inline base64 data URIs inside `.md`**
   - Keeps everything in one file, but bloats Markdown files and makes them unreadable in text editors and Git diffs.
   - *Rejected:* Conflicts with Notes' human-readable Markdown design.

## Design Summary

### 1. Model & Markdown Codec (`NotesCore`)
- Add `case image(alt: String, relativePath: String)` to `MarkdownBlockKind` (`isTextEditable == false`, `plainText == alt`).
- Add `NotesLibraryStore.supportedImageExtensions`: `["png", "jpg", "jpeg", "gif", "webp", "heic", "tiff", "tif", "bmp"]`.
- Add `MarkdownBlockCodec.isSafeImageRelativePath(_:)` (single-segment `assets/<name>.<supportedImageExt>`, no `/`, `\`, `..`, leading dot, or `\0`) alongside existing `isSafeAssetRelativePath(_:)` (kept for diagrams) and a combined `isSafeInlineAssetRelativePath(_:)` used by asset lifecycle helpers (`referencedInlineAssetRelativePaths(in:)` and `rewritingInlineAssetLink(in:from:to:)`).
- Parse standalone `![alt](assets/<safeImage>)` lines into `.image(alt:, relativePath:)` and serialize back as `![\(alt)](\(relativePath))`. Non-`assets/` image links (e.g. `images/cat.png`, `https://...`) remain `.rawMarkdown`.

### 2. Storage & Asset Lifecycle (`NotesLibraryStore`)
- `saveInlineImage(data:preferredName:fileExtension:forPageAt:) -> (url: URL, relativePath: String)`: writes atomically into `<Chapter>/assets/` with slugified stem and numeric collision suffix (`pasted-image.png`, `pasted-image 2.png`).
- `importInlineImage(from sourceURL: URL, forPageAt pageURL: URL) -> (url: URL, relativePath: String)`: validates supported image extension and copies original file bytes into `<Chapter>/assets/` with collision deduplication.
- Extend `validatedInlineAssetURL`, `duplicatePage`, `moveItem`, `sharedAssetCount`, and `deleteItem` to handle both `.diagram.json` and inline image files in `assets/` (preserving original file extension on copy/rename). Update delete confirmation copy in `NotesRootView` to describe embedded diagrams/images accurately.

### 3. Pasteboard, Drag-and-Drop & `/image` Picker (`NotesUI`)
- `NotesImagePasteboard` helper extracts images from `NSPasteboard`:
  1. File URLs pointing to existing supported image files (preserves original bytes & extension, supports multi-file paste).
  2. Raw image data on pasteboard (`.png` directly, or JPEG/GIF/WebP/HEIC/TIFF converted to PNG via `NSBitmapImageRep` / `NSImage`).
- **Paste triggers:**
  - `BlockNSTextView.paste(_:)` checks `NotesImagePasteboard` first; if image(s) are found, invokes `onPasteImages` instead of pasting text/filenames.
  - `NotesAppDelegate` / page-level `Edit → Paste` intercepts `⌘V` when a Notes page is active and no non-block text input (like sidebar/search/title/modal) owns focus, pasting clipboard images directly onto the page.
- **Insertion flow:**
  - Empty focused paragraph → replace it with the `.image` block(s) and insert + focus a fresh paragraph below (`.start`).
  - Non-empty focused block → insert `.image` block(s) immediately below and focus a fresh/next paragraph below.
  - No focused block → append `.image` block(s) + trailing empty paragraph and focus it.
  - All mutations go through `store.updateActiveDocument(..., coalesceKey: nil)` for clean single-step `⌘Z` / `⇧⌘Z` undo/redo.
- **Drag-and-drop & `/image`:**
  - Dropping image file URLs (`UTType.fileURL`) onto a `BlockRowView` or `PageEditorView` imports them into `assets/` and inserts `.image` block(s) at that row (or end of page), while internal block-reorder drags continue working cleanly.
  - Add `"image"` (`Image`, SF Symbol `photo`) to `SlashCommandItem.all`, opening an `NSOpenPanel` filtered to supported image types.

### 4. Inline Image Card & Lightbox (`ImageInlineBlockView` + `PageEditorView`)
- **Inline block (`ImageInlineBlockView`):** Displays the image aspect-fit up to the page column width (`maxHeight: 520`), rounded corner border (`cardRadius`, `cardBorderColor`), subtle `bg1` backing for transparent images, and a hover top-right pill with **Copy Image**, **Reveal in Finder**, and **Delete** buttons. If the file is missing on disk, shows a clean fallback card with **Reveal Assets Folder** and **Remove Block**.
- **Lightbox overlay:** Clicking the image opens a full-window modal overlay inside `PageEditorView`'s outer `ZStack` (dimmed backdrop, aspect-fit full-resolution image, filename/alt caption, Copy / Reveal / Close buttons; dismissed by clicking backdrop, clicking Close, or pressing `Esc`).

## What's Left to the Builder
- Exact slug naming format for unnamed clipboard screenshots (e.g., `image-<timestamp>.png` vs `pasted-image.png` with numeric suffixes) and thumbnail caching details in `ImageInlineBlockView`.
- Unit test fixtures in `NotesCoreTests` (tiny synthetic in-memory PNG generation so tests need zero committed binary fixtures).
