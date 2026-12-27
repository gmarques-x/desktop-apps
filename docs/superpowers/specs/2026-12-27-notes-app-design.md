# Notes App Design Specification

- **Date:** 2026-12-27
- **Suite:** `desktop-apps` (`Notes.app`, bundle ID `com.dotfiles.notes`)
- **Status:** Draft — awaiting approval

## 1. Intent & Why

Add a native macOS notes and diagramming app (**Notes**) to the `desktop-apps` suite (`Core`, `VPN`, `Files`, `Editor`, `CommandCenter`). The user wants an Obsidian-like **local-first** library rooted at `~/Notes`, structured strictly as **Books → Chapters → Pages** (for example: Book `Projects` → Chapter `Atlas` → multiple Pages), paired with a **Notion-like visual editing experience** where raw Markdown syntax is never shown, plus **built-in simple diagram design** (shapes, lines, connectors) that works both inline inside a page and maximized inside the app. Visually and structurally, Notes must follow the existing `desktop-apps` design language closely.

## 2. Goals, Non-Goals & Anti-Goals

### Goals
- Local-only filesystem library at `~/Notes` using human-readable Markdown (`.md`) files and sidecar diagram files (`.diagram.json`).
- Three-level hierarchy in both disk structure and sidebar UI: **Books → Chapters → Pages** (plus optional standalone diagrams inside a chapter).
- Notion-style block editor where users never see `#`, `**`, `*`, `- [ ]`, `>`, or ```` ``` ```` syntax while editing.
- Built-in native vector diagram editor supporting shapes, straight/orthogonal/curved lines, and port-snapped connectors — usable both **inline inside a page** and **maximized in the app's main workspace**.
- Full visual and architectural parity with `DotfilesUI`, `Editor`, `Files`, and `CommandCenter` (live theme syncing via `theme.json`, Everforest Dark fallback, 40pt top bar, 220pt collapsible sidebar, hairline dividers, toast feedback, zero-`@State` state management, `"Dotfiles Local"` signing).
- Seamless integration into `build-app.sh`, `install.sh`, `tests/run-all.sh`, and `tests/install.test.sh`.

### Non-Goals (v1)
- Cloud sync, accounts, mobile companion, or real-time collaboration.
- Bi-directional `[[wikilink]]` knowledge graphs, canvas whiteboards spanning multiple notes, or plugins.
- Complex diagramming features (UML stereotypes, auto-layout engines, freehand pressure brushes, image pasting inside shapes, multi-page diagram tabs).
- Rich database tables, Kanban boards, multi-column nested layouts, or arbitrary per-block CSS styling.
- Editing unrelated apps in the suite (`Core`, `VPN`, `Files`, `Editor`, `CommandCenter`) or changing `DotfilesUI` public APIs unless genuinely required.

### Anti-Goals (Failure even if it technically compiles)
- Showing raw Markdown characters (`##`, `**`, ```` ``` ````, raw JSON) in the normal page view or editing flow.
- Wrapping a WebView / Electron-style JS editor (ProseMirror, Excalidraw, Mermaid) instead of native SwiftUI/AppKit rendering.
- Corrupting or silently stripping unrecognized Markdown constructs when opening and saving an existing `.md` file.
- Departing from the `desktop-apps` chrome/palette/spacing system so the app feels foreign next to `Files`, `Editor`, and `CommandCenter`.
- Mutating the user's real `~/Notes` during automated tests.

## 3. Constraints

- **Platform & Toolchain:** Swift 6.0, macOS 15.0+ (`platforms: [.macOS(.v15)]`), standalone SwiftPM package `Notes/` depending on local `../DotfilesUI`.
- **Zero `@State` Macros:** Match the suite's established convention (`DotfilesPrimitives.swift`, `Editor`, `Files`, `CommandCenter`) by using `@Observable` stores / `@Bindable` and lightweight `ObservableObject` holders (`DotfilesHoverModel`, per-view models) instead of SwiftUI `@State`.
- **Suite Integration:**
  - Bundle ID: `com.dotfiles.notes`, display name: `Notes`, signed with `"Dotfiles Local"` (or ad-hoc fallback).
  - Registered in `build-app.sh`, `install.sh` (token `notes`), `tests/run-all.sh`, `tests/install.test.sh`, `README.md`, and `AGENTS.md`.
  - Bash 3.2 compatible scripts; Python 3.9+ stdlib only.
- **No External Dependencies:** Only system frameworks (`SwiftUI`, `AppKit`, `UniformTypeIdentifiers`) and `DotfilesUI`.
- **Theme Harmony:** Observe `$XDG_STATE_HOME/dotfiles/theme.json` (default `~/.local/state/dotfiles/theme.json`) via `DotfilesThemeMonitor` with built-in `.everforestDark` fallback; all prose, chrome, callouts, and diagram color swatches resolve against `DotfilesThemePalette` so contrast stays safe across all 14 suite palettes.
- **Data Safety:** Atomic file writes (`.atomic`), graceful handling when `~/Notes` does not yet exist, never silently overwrite external edits without reload/warning.

## 4. Approaches Considered

1. **Markdown-backed Notion block editor + sidecar `.diagram.json` *(Chosen)***
   - Folders mirror `~/Notes/<Book>/<Chapter>/<Page>.md`, with diagrams saved at `~/Notes/<Book>/<Chapter>/assets/<id>.diagram.json` and embedded via `![<title>](assets/<id>.diagram.json)`.
   - Native AppKit/SwiftUI block editor hides all Markdown syntax behind styled blocks and slash commands.
   - *Trade-off:* Slightly constrains exotic Notion-only layouts (like arbitrary nested multi-column grids) to what cleanly maps to Markdown, while keeping every note plain, git-friendly, Obsidian-compatible, and openable in `Editor`.
2. **Structured JSON pages (`.page.json`) + `.diagram.json`**
   - Same local folder hierarchy, but pages store a pure JSON block tree.
   - *Trade-off:* Zero lossy round-tripping for arbitrary Notion metadata, toggles, and multi-column grids, but notes stop being plain readable Markdown outside this app.
3. **Embedded WebView rich-text / diagram editor**
   - *Dropped:* Conflicts with the native Swift/AppKit `desktop-apps` architecture, breaks seamless `theme.json`/keyboard/font parity, and introduces heavy web assets and dependencies.

The user selected **Approach 1**.

## 5. On-Disk Storage Schema (`~/Notes`)

```text
~/Notes/
  .notes-meta.json                    # Optional: book ordering, book/chapter SF Symbols
  Projects/                           # Book (top-level directory)
    .notes-meta.json                  # Optional: chapter ordering, icon metadata
    Atlas/                            # Chapter (second-level directory)
      .notes-meta.json                # Optional: page ordering, standalone diagram ordering, icons
      01-overview.md                  # Page (or "Overview.md" — human-readable title filename)
      API Design.md                   # Page
      System Flow.diagram.json        # Standalone diagram (visible alongside Pages in sidebar)
      assets/                         # Hidden from sidebar tree
        arch-diagram.diagram.json     # Inline diagram referenced from a page
  Education/
    Distributed Systems/
      Week 1 Notes.md
```

### Filename & Ordering Rules
- **Library root:** Defaults to `~/Notes` (configurable via `NotesLibraryStore` initializer so tests always pass a temporary directory; optional `NOTES_ROOT` env override for local preview). On first launch, if `~/Notes` does not exist, create it cleanly without injecting unwanted clutter. Offer a clean empty state with **"Create Your First Book"** and an optional **"Create Starter Book"** action.
- **Hidden entries ignored in sidebar:** dotfiles (`.DS_Store`, `.git`, `.notes-meta.json`), and `assets/` folders inside chapters.
- **Human-readable filenames:** Strip path-unsafe characters (`/`, `:`, `\0`) and trim whitespace. Deduplicate collisions with numeric suffixes (`Untitled.md`, `Untitled 2.md`). Page title in the editor matches the H1 / display title; renaming the page renames the `.md` file cleanly while preserving its `assets/` references.
- **Custom ordering & icons:** Stored in optional `.notes-meta.json` per directory (array of entry names + optional SF Symbol / emoji icon map). If `.notes-meta.json` is absent or incomplete (e.g., user created folders/files in `Files` or Finder), items still appear sorted alphabetically after any explicitly ordered entries.
- **Standalone vs. inline diagrams *(builder call)*:**
  - **Inline diagrams** live in `<Chapter>/assets/<slug>.diagram.json` and are referenced inside a `.md` page using standard Markdown image syntax: `![System Overview](assets/system-overview.diagram.json)`.
  - **Standalone diagrams** created directly inside a chapter live at `<Chapter>/<Name>.diagram.json` so they appear directly in the sidebar alongside Pages and open straight into the maximized diagram workspace. No `standaloneDiagrams` metadata array is needed.
  - Because `assets/*.diagram.json` lives inside `assets/`, inline diagrams never clutter the sidebar tree, yet stay easy to inspect or version-control in Git.
- **Inline diagram asset ownership & lifecycle *(builder call)*:**
  - Inline diagrams are owned by the page that created them, while staying safe against accidental loss:
    - Removing an inline diagram block from a page removes the Markdown reference immediately (reversible via page undo); the underlying `assets/<id>.diagram.json` stays on disk so `⌘Z` restores it cleanly without data loss.
    - Duplicating a page deep-copies any referenced `assets/<id>.diagram.json` files to new unique IDs and rewrites the Markdown links in the duplicate so edits stay independent.
    - Moving a page to another chapter moves any referenced `assets/<id>.diagram.json` files that are not referenced by another page in the source chapter (and copies them if shared).
    - Deleting a page deletes referenced `assets/<id>.diagram.json` files only when no other `.md` file in the same chapter references them (noted in the delete confirmation when applicable).
- **Unmapped files/deeper nesting:** Ignore unsupported files gracefully without deleting them. If a chapter contains nested subdirectories other than `assets/`, ignore them in v1 (do not crash or delete).

## 6. Package & Module Architecture

Mirrors `Editor/`, `Files/`, and `CommandCenter/`:

```text
Notes/
  Package.swift                       # Swift 6, macOS 15+, depends on ../DotfilesUI
  scripts/
    generate-icon.swift               # Squircle AppIcon.icns matching suite style
  Sources/
    NotesCore/
      NotesModels.swift               # Library, Book, Chapter, Page, Diagram entry models, NotesMeta
      NotesLibraryStore.swift         # Filesystem discovery, CRUD, rename, move, reorder, atomic I/O, search index
      NotesDirectoryWatcher.swift     # Debounced DispatchSource watcher for external edits in ~/Notes
      MarkdownBlock.swift             # Block AST & inline span model (bold, italic, code, strike, link)
      MarkdownBlockCodec.swift        # Bidirectional Markdown <-> [MarkdownBlock] parser & serializer
      DiagramDocument.swift           # Codable .diagram.json model (nodes, edges, styles, viewport)
      DiagramGeometry.swift           # Port anchor math, straight/orthogonal/curved paths, hit testing
      DiagramUndoStack.swift          # Pure-Swift snapshot undo/redo stack
      PageUndoStack.swift             # Unified coalescing page-level undo/redo stack
      DiagramSVGExporter.swift        # Clean standalone SVG export using theme palette hex colors
      NotesStateStore.swift           # Persistence for last opened page, sidebar width, collapsed IDs
    NotesUI/
      NotesTheme.swift                # Typealias / helpers over DotfilesThemePalette + diagram color mapping
      NotesWorkspaceStore.swift       # @Observable root UI state (selection, search, active mode, toasts, alerts)
      NotesRootView.swift             # Shell matching Editor/CommandCenter (TopBar + Sidebar + Main Pane + Toast)
      NotesTopBarView.swift           # 40pt DotfilesTopBar (sidebar toggle, breadcrumb, search, actions)
      NotesSidebarView.swift          # 220pt collapsible Books > Chapters > Pages tree + context menus
      NotesSearchPopoverView.swift    # Instant title + snippet search dropdown anchored to top search bar
      NotesEmptyStateView.swift       # Crisp empty states (no books, no chapter, no page selected)
      PageEditorView.swift            # Centered Notion-style canvas (max ~760pt measure, header, blocks)
      BlockRowView.swift              # Per-block renderer (handle, bullet/number/checkbox/callout/code/divider)
      InlineRichTextView.swift        # AppKit NSTextView wrapper for zero-Markdown inline rich formatting
      SlashCommandPopover.swift       # `/` menu for inserting blocks and diagrams
      DiagramCanvasView.swift         # Shared SwiftUI Canvas + gestures for inline AND maximized modes
      DiagramInlineCardView.swift     # Embedded page card wrapper (header, height resize, Maximize button)
      DiagramMaximizedView.swift      # Full-pane diagram workspace (toolbar, inspector, back to page)
      DiagramInspectorView.swift      # Compact trailing inspector for selected node/edge properties
      NotesAppDelegate.swift          # Window lifecycle, DotfilesMainMenu setup, flush-on-quit
      NotesWindowController.swift     # Full-size content view NSWindow matching suite
    NotesApp/
      main.swift                      # NSApplication bootstrap
  Tests/
    NotesCoreTests/
      MarkdownBlockCodecTests.swift   # Round-trip & preservation tests
      NotesLibraryStoreTests.swift    # Temp-dir CRUD, ordering, collision, search tests
      DiagramGeometryTests.swift      # Port snapping, path routing, hit-testing tests
      DiagramDocumentTests.swift      # Codable round-trip, undo/redo, SVG export tests
```

## 7. Markdown ↔ Block Model (`NotesCore`)

### Supported Blocks (v1)
1. **Paragraph** — Plain text with inline spans (`bold`, `italic`, `inlineCode`, `strikethrough`, `link`).
2. **Headings** — `H1`, `H2`, `H3` (`# `, `## `, `### `).
3. **Bulleted List Item** — `- ` (supports single-level indentation via 2-space indent or nested `indentLevel` integer up to 3 levels).
4. **Numbered List Item** — `1. ` (auto-renumbered visually per contiguous run, serialized as clean `1.`, `2.`, …).
5. **Checklist / To-Do Item** — `- [ ] ` / `- [x] ` (interactive checkbox, strikethrough styling on completed text).
6. **Quote** — `> ` (single or multi-line quote with accent vertical bar).
7. **Callout** — Obsidian-compatible `> [!NOTE]`, `> [!TIP]`, `> [!IMPORTANT]`, `> [!WARNING]`, `> [!CAUTION]` with optional title line and body lines; mapped to `DotfilesSemanticColor` (`.blue`, `.aqua`/`.green`, `.purple`, `.yellow`/`.orange`, `.red`).
8. **Code Block** — Fenced ```` ```lang ```` … ```` ``` ```` with editable monospace body, subtle language picker pill, and one-click Copy button.
9. **Divider** — `---` rendered as a clean hairline rule.
10. **Embedded Diagram** — `![Title](assets/<id>.diagram.json)` rendered as an interactive `DiagramInlineCardView`. If a referenced `.diagram.json` is missing on disk, render a non-destructive placeholder card offering to recreate or remove the reference.
11. **Preserved Raw Block (Safety Net)** — Any unrecognized Markdown construct (e.g., GFM tables, raw HTML blocks, footnotes, math blocks) is parsed into a `.rawMarkdown(String)` block so opening and saving **never** silently destroys existing content. It renders cleanly in a subtle collapsible "External Markdown block" card with an option to view/edit only when the user explicitly clicks it (keeping normal pages completely free of raw syntax).

### Page Title Convention *(builder call)*
- A page's display title comes from its filename stem (stripped of `.md`).
- If an existing `.md` file starts with a leading `# Heading` that matches the filename stem (case-insensitive), the editor **hides** that matching H1 line from the body canvas so the title never appears twice under the header, while keeping a `hasMatchingLeadingH1` flag on the page document.
- On save, if `hasMatchingLeadingH1` is `true`, the serializer writes `# <Title>` back at the top of the `.md` file; renaming the page updates both the filename and that leading `# <Title>` line in lockstep.
- Newly created pages start with clean empty body blocks (no forced `# Title` line written unless the user chooses to keep one, or optional — keeping `hasMatchingLeadingH1 = false` by default keeps files minimal and avoids drift).

### Undo/Redo, Selection & Editing UX — Zero Visible Markdown
- **Unified Page Undo/Redo *(builder call)*:** A single document-level `PageUndoStack` (coalescing rapid typing runs) backs `⌘Z` / `⇧⌘Z` across *both* text edits and structural block operations (live `# ` / `- ` conversions, slash insertions, block splits/merges, checkbox toggles, reorders, deletions, and inline diagram removal/re-insertion). Inside a focused `DiagramCanvasView`, `⌘Z` / `⇧⌘Z` routes to that diagram's own `DiagramUndoStack`.
- **Selection Model *(builder call)*:** Native AppKit `NSTextView` editing (`InlineRichTextView`) provides full selection, IME, spellcheck, and formatting inside the focused block; unfocused blocks render as lightweight SwiftUI `Text(AttributedString)` for fast scrolling. For multi-block actions, `Shift+Click` / `Shift+↑/↓` selects whole blocks so users can copy, cut, move, duplicate, or delete contiguous block runs cleanly (full character-level drag selection across separate blocks is out of scope for v1).
- **Live Prefix Conversion (consumed immediately, never lingers):**
  - Typing `# ` → Heading 1, `## ` → Heading 2, `### ` → Heading 3
  - Typing `- ` or `* ` → Bulleted list
  - Typing `1. ` → Numbered list
  - Typing `[] ` or `[ ] ` → Unchecked checklist; `[x] ` → Checked checklist
  - Typing `> ` → Quote
  - Typing `---` + Return → Divider
  - Typing ```` ``` ```` → Code block (immediately clears backticks and enters code editor)
- **Slash Command Menu (`/`):** Typing `/` at the start of an empty paragraph (or after whitespace) opens a sleek popover anchored to the cursor with keyboard filtering (`↑`/`↓`/`↵`/`Esc`): Heading 1–3, Bullet List, Numbered List, Checklist, Quote, Callout, Code Block, Divider, **Diagram**.
- **Inline Formatting Shortcuts:** `⌘B` (Bold), `⌘I` (Italic), `⌘E` (Inline Code), `⇧⌘X` (Strikethrough), `⌘K` (Insert/Edit Link while editing text). Quick Search uses `⌘P` (and `⌘F` for in-page find/focus search) so shortcuts never collide. A compact formatting popover also appears when text is selected.
- **Block Controls:** Hovering any block reveals a subtle left gutter with `+` (insert below / slash menu) and `⋮⋮` (drag handle to reorder, click for context menu: Turn Into, Duplicate, Move Up/Down, Delete).
- **Autosave & Flush:** Debounced save 500ms after edits, immediate flush on `⌘S`, switching pages/books/chapters, or quitting the app. Subtle status dot in the top bar mirrors `Editor` when unsaved changes are pending.

## 8. Diagram Engine (`NotesCore` + `NotesUI`)

### `.diagram.json` Schema (v1)
```json
{
  "version": 1,
  "id": "system-overview",
  "title": "System Overview",
  "canvas": {
    "panX": 0,
    "panY": 0,
    "zoom": 1.0,
    "snapToGrid": true,
    "gridSize": 16
  },
  "nodes": [
    {
      "id": "n1",
      "kind": "roundedRect",
      "x": 120, "y": 100, "width": 140, "height": 64,
      "text": "Client",
      "fillSemantic": "bg1",
      "strokeSemantic": "blue",
      "strokeWidth": 1.5,
      "fontSize": 13,
      "zIndex": 0
    }
  ],
  "edges": [
    {
      "id": "e1",
      "style": "orthogonal",
      "start": { "nodeId": "n1", "port": "right" },
      "end": { "nodeId": "n2", "port": "left" },
      "startArrow": "none",
      "endArrow": "arrow",
      "dashed": false,
      "strokeSemantic": "fgMuted",
      "strokeWidth": 1.5,
      "label": "HTTPS"
    }
  ]
}
```
*(Points can also be free-floating `{ "x": 200, "y": 140 }` so simple unconnected lines and arrows work just as easily as snapped connectors!)*

### Shapes, Lines & Connectors
- **Shapes:**
  - `rect` (Rectangle)
  - `roundedRect` (Rounded Rectangle)
  - `ellipse` (Circle / Ellipse)
  - `diamond` (Decision Diamond)
  - `note` (Subtle folded-corner note card)
  - `text` (Frameless text label)
- **Lines & Connectors:**
  - `straight` (Direct line between endpoints)
  - `orthogonal` (Right-angle elbow connector respecting exit/entry port directions)
  - `curved` (Smooth cubic Bézier connector respecting port normals)
  - Line options: solid or dashed, arrowheads (`none`, `arrow`, `openArrow`, `dot`) on start and/or end, optional centered text label pill.
- **Smart Ports:** Every shape exposes 4 cardinal handles (`top`, `right`, `bottom`, `left`). When using the Line/Connector tool or dragging an endpoint, hovering within snap radius (e.g., 16pt) highlights the target port and snaps cleanly. Moving or resizing a connected node updates all attached edges live.
- **Colors:** Stored as semantic tokens (`neutral`, `red`, `orange`, `yellow`, `green`, `aqua`, `blue`, `purple`, plus surface defaults) rather than hardcoded hex values so diagrams automatically re-theme seamlessly across all `dotfiles` palettes (including light and dark modes!).

### Interaction & Modes
- **Tools:** Select (`V`), Rectangle (`R`), Rounded Rect (`U`), Ellipse (`O`), Diamond (`D`), Text (`T`), Line (`L`), Connector (`C`).
- **Editing:** Click to select, Shift-click or drag-marquee to multi-select, drag to move (with snap-to-grid), 4-corner resize handles on selected shape, double-click shape or edge to edit text inline, Delete/Backspace to remove, `⌘D` to duplicate, `⌘Z`/`⇧⌘Z` for diagram-scoped undo/redo (separate from page text undo while diagram is focused).
- **Canvas Controls:** Dot-grid background, zoom (`⌘+`/`⌘-`/`⌘0` or pinch, clamped 25%–300%), pan (Space+drag or two-finger scroll in maximized mode), Fit to Content button.
- **Inline Card Mode (`DiagramInlineCardView`):**
  - Renders inside the page flow at default height `340pt` (drag bottom edge handle to resize between `220pt` and `640pt`), rounded `cardRadius`, `bg1` surface with subtle `cardBorderColor` border.
  - Compact top bar inside the card shows diagram title, quick-add shape/line buttons on hover/focus, and a prominent **Maximize (`⤢`)** button.
  - Unfocused inline cards let vertical trackpad scrolling pass naturally to the parent page scroll view. Clicking inside focuses the card for editing.
- **Maximized In-App Mode (`DiagramMaximizedView`):**
  - Triggered by clicking `⤢` on an inline diagram (or opening a standalone `.diagram.json` from the sidebar).
  - Replaces the main content area inside the **same window** (keeping the 40pt `DotfilesTopBar` consistent; sidebar can be collapsed or kept open) with a dedicated compact tool strip (Select, Shapes, Line, Connector, Text, Grid Snap, Fit, Zoom %, Inspector toggle, Export SVG) and a clear **`← Back to <Page>`** button (also `Esc` when no tool/selection is active, or `⇧⌘M`).
  - Optional collapsible right Inspector (`220pt`, matching sidebar proportions and `bgDim` surface) to adjust selected node/edge shape, fill/stroke semantic color, stroke width, dashed toggle, arrow heads, line routing style, and alignment/z-order (`Bring Forward` / `Send Backward`).

## 9. UI Design & Suite Parity (`DotfilesUI`)

Closely mirrors `Editor`, `Files`, and `CommandCenter`:

- **Window:** Full-size content view (`ignoresSafeArea(.container, edges: .top)`), `minWidth: 780, minHeight: 500`, `bgDim` outer chrome.
- **Top Bar (`DotfilesTopBar`, 40pt, `leadingTrafficLightInset: 68`):**
  - **Leading:** Sidebar toggle (`sidebar.left`, `⌥⌘S`), breadcrumb (`Book / Chapter / Page` in muted/primary weight with subtle separator, or `Diagram · Title`), and orange dirty/saving dot when a write is pending.
  - **Center:** `DotfilesSearchContainer` (`Search notes`) triggering instant live search popover across Book, Chapter, Page titles and page content snippets (`⌘P`).
  - **Trailing:** Compact `DotfilesIconButton` group: New Page (`square.and.pencil`), New Diagram (`flowchart` / `point.3.connected.trianglepath.dotted`), Focus Mode toggle (hides sidebar for distraction-free writing, or maximizes/exits active diagram).
- **Left Sidebar (`220pt` default, `bgDim`, hairline trailing divider):**
  - Header (`30pt`, matching `EditorSidebarView`): `DotfilesSectionHeader("BOOKS")` + subtle collapse-all / `+ Book` icon buttons.
  - Three-level expandable tree:
    - **Book** (collapsible, bold/medium label, SF Symbol folder/book icon colored semantically)
    - **Chapter** (collapsible, indented, clean chevron + chapter icon)
    - **Page** (indented leaf, `doc.richtext` or custom icon, active row highlighted with `theme.selectionBgColor` + crisp `tileRadius` fill)
    - **Standalone Diagram** (indented leaf, `square.on.circle` / diagram icon, distinct muted accent)
  - Inline `+` affordance on hover for Books (add Chapter) and Chapters (add Page).
  - Drag-and-drop reordering within the same parent (persisted in `.notes-meta.json`) plus moving Pages/Standalone Diagrams between Chapters and Chapters between Books via drag-and-drop and a `Move to…` context menu item *(builder call)*.
  - Full context menus: New Chapter, New Page, New Diagram, Rename, Duplicate, Move to…, Reveal in Finder, Delete (with confirmation dialog).
  - Bottom footer strip (`32pt`, hairline top divider): `+ New Book` action button and subtle total note count.
- **Main Writing Canvas (`bg`):**
  - Centered reading column (`maxWidth: 760`, generous horizontal/vertical padding) with clean SF Pro typography (`28pt` bold page title, `22pt` H1, `17pt` H2, `14.5pt` H3, `14pt` body with comfortable ~1.5x line height).
  - Callouts, code blocks, preserved raw blocks, and inline diagrams sit on `bg1` surfaces with `cardRadius`/`tileRadius` and `cardBorderColor` hairlines.
- **Toast Feedback:** Reuse the `CommandCenterRootView` bottom toast pattern (`bg1` fill, `cardBorderColor` border, semantic status dot, subtle shadow, respects `accessibilityReduceMotion` / `accessibilityReduceTransparency`).
- **Menus (`DotfilesMainMenu`):**
  - `Notes` (About, Hide, Quit)
  - `File` (New Book `⇧⌘N`, New Chapter, New Page `⌘N`, New Diagram, Save `⌘S`, Export Diagram SVG, Reveal in Finder, Close Window `⌘W`)
  - `Edit` (Undo `⌘Z`, Redo `⇧⌘Z`, Cut/Copy/Paste/Select All, Find in Page `⌘F`, Quick Open `⌘P`, Format submenu for Bold `⌘B`, Italic `⌘I`, Inline Code `⌘E`, Strikethrough `⇧⌘X`, Link `⌘K`)
  - `View` (Toggle Sidebar `⌥⌘S`, Focus Mode `⇧⌘F`, Maximize/Restore Diagram `⇧⌘M`, Zoom In/Out/Reset for diagram)
  - `Window` (standard)
- **App Icon (`Notes/scripts/generate-icon.swift`):** Continuous squircle matching `Editor`/`Files`/`CommandCenter` (e.g., deep Everforest moss-slate gradient tile with a crisp warm off-white open page/notebook card and a clean mini connected-node diagram badge).

## 10. Error Handling & Edge Cases

- **Missing `~/Notes` on launch:** Automatically create directory and show welcoming empty state with **Create Book** (and optional **Create Starter Book**).
- **External filesystem changes:** `NotesDirectoryWatcher` refreshes the sidebar tree on changes while preserving expanded state and active selection. If the currently open `.md` file changes externally *and* has no unsaved local edits, reload quietly; if local edits exist, show a non-destructive toast/banner offering **Reload from Disk** vs **Keep Mine**.
- **Broken diagram link in Markdown:** Show a styled placeholder card instead of crashing or dropping the Markdown reference.
- **Corrupt `.diagram.json`:** Show an inline error state with "Reveal in Finder" and preserve the file on disk untouched.
- **Permission errors:** Mirror `EditorSidebarView` by showing a clear lock-shield state with a "Retry" button.
- **Delete confirmations:** Always confirm deleting a Book, Chapter (showing page count), Page, or standalone Diagram.

## 11. Testing & Verification

1. **Unit Tests (`NotesCoreTests`, all using isolated temp directories — never touching `~/Notes`):**
   - `MarkdownBlockCodecTests`: Round-trip every supported block (paragraphs, inline styles, H1–H3, nested bullets, numbered lists, checklists, quotes, Obsidian callouts, code blocks, dividers, embedded diagrams, preserved raw Markdown tables/HTML).
   - `NotesLibraryStoreTests`: Create/rename/delete/reorder Books, Chapters, Pages, standalone diagrams; collision suffixing; hidden file exclusion; `.notes-meta.json` fallback ordering; search across titles + snippets; external file rename resilience.
   - `DiagramGeometryTests`: Cardinal port positions, snap hit-testing, straight/orthogonal/curved path generation, edge hit-testing.
   - `DiagramDocumentTests`: JSON encode/decode round-trip (including pinned and free endpoints), undo/redo stack limits and branching, SVG export output sanity.
2. **Suite Checks:**
   - Update `build-app.sh`, `install.sh`, `tests/run-all.sh`, `tests/install.test.sh`, `README.md`, and `AGENTS.md`.
   - `bash tests/run-all.sh --swift-tests` must pass with exit `0`.
   - Build & sign bundle cleanly via `./build-app.sh Notes --release` (and verify `codesign --verify --deep --strict`).

## 12. Left to the Builder

- Exact AppKit `NSTextView` attributed-string styling metrics, line spacing tweaks, and cursor-navigation edge cases between adjacent blocks.
- Exact slash-command popover animations, icon choices for specific block types, and drag-and-drop visual drop-indicator bar geometry.
- Exact bezier control-point tension factors and orthogonal elbow corner radii for diagram connectors.
- Exact color gradient stops and proportions in `Notes/scripts/generate-icon.swift`.
- Content of the optional one-click Starter Book (if triggered by the user from the empty state).
