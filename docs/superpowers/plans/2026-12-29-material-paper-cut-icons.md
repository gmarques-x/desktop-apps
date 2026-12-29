# Material Paper Cut App Icons Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Replace the glossy, gradient/bevel/glowing macOS app icons across all 6 desktop apps (`Core`, `VPN`, `Files`, `Editor`, `CommandCenter`, `Notes`) with flat matte **Material Paper Cut** icons inside each app's standalone `scripts/generate-icon.swift`.

**Architecture:** Update each `<App>/scripts/generate-icon.swift` independently in place while keeping its exact CLI contract (`swift <App>/scripts/generate-icon.swift <output.icns>`), continuous squircle geometry, 10-size `.iconset` export via `/usr/bin/iconutil`, and zero changes to `build-app.sh` or `tests/run-all.sh`. Each script maps the approved `100×100` design space (`6..94` tile bounds) onto `tileRect` in CoreGraphics Y-up coordinates via a tiny local helper (`pt`, `rect`, `unit`) so flat paper layers and 45° cast shadows render cleanly at every resolution.

**Tech Stack:** Swift 6 script (`#!/usr/bin/env swift`), AppKit, CoreGraphics, `/usr/bin/iconutil`, macOS `sips` / `iconutil` for verification previews.

**Spec:** `docs/superpowers/specs/2026-12-29-material-paper-cut-icons-design.md`

## Global Constraints

- Preserve exact CLI contract `swift <App>/scripts/generate-icon.swift <output.icns>` and all 10 macOS `.iconset` resolutions (`16`, `32`, `32`, `64`, `128`, `256`, `256`, `512`, `512`, `1024`) via `/usr/bin/iconutil`.
- Keep continuous squircle bounds `inset = s * 0.095`, `cornerRadius = tileRect.width * 0.2237`, with a subtle outer macOS tile drop shadow (`offset: (0, -s * 0.015)`, `blur: s * 0.03`, `black @ 0.28`) **outside** the squircle only.
- Zero gradients (`CGGradient`), zero radial sheens, zero inner squircle bevel strokes, zero blurred shadows or neon glows **inside** the squircle clip.
- Never modify `build-app.sh`, `install.sh`, `Info.plist`, bundle IDs, `/Applications`, or `~/.config`.
- `bash tests/run-all.sh` (including `swiftc -parse` across all 6 scripts) must pass with exit `0`.
- When staging commits, stage only the specific modified icon script files (repo has unrelated uncommitted work in `Notes/Sources/`). Never run `git push`.

## Review Focus

1. **CoreGraphics Y-axis inversion:** Mapping `svgY` from top-down (`6..94`) to CG bottom-up (`tileRect.maxY - ((svgY - 6) / 88) * tileRect.height`) must keep all motifs upright and cast shadows projecting **down-right** (`+X, -Y` in CG), verified visually on rendered PNGs.
2. **Cast-shadow clipping & seam integrity:** Every 45° shadow polygon must be drawn *inside* the squircle clip before foreground layers, with tangent vertices tucked cleanly behind curved silhouettes (especially VPN's lower-left shield curve) so no gap or leak appears.
3. **Small-size legibility (`<= 32px`):** `Editor` switches to 3 thicker syntax bars, `CommandCenter` omits the 3 tiny header dots and thickens its pulse stroke, `Notes` simplifies to 1 bold title line with larger graph nodes, and `Files` widens inter-pane gaps slightly at `<= 32px`.
4. **Zero residual gloss/glow:** No `CGGradient`, inner bevel stroke, or inner `setShadow` call may remain in any of the 6 scripts (verified via `grep` and visual inspection).
5. **Fresh nested output directory creation:** Running each script against a non-existent nested temp output path (e.g., `/tmp/.../nested/AppIcon.icns`) must create parent directories and exit `0` with a non-empty valid `.icns` file that unpacks cleanly with `iconutil -c iconset`.

---

### Coordinate Helper Convention (Used in Tasks 1–3)

Each standalone script includes these compact local helpers inside `renderAppIcon(size:)` mapping SVG coordinates `(6..94)` onto `tileRect`:

```swift
func unit(_ v: CGFloat) -> CGFloat { (v / 88.0) * tileRect.width }
func pt(_ sx: CGFloat, _ sy: CGFloat) -> CGPoint {
    CGPoint(
        x: tileRect.minX + ((sx - 6.0) / 88.0) * tileRect.width,
        y: tileRect.maxY - ((sy - 6.0) / 88.0) * tileRect.height
    )
}
func rect(_ sx: CGFloat, _ sy: CGFloat, _ sw: CGFloat, _ sh: CGFloat) -> CGRect {
    CGRect(
        x: tileRect.minX + ((sx - 6.0) / 88.0) * tileRect.width,
        y: tileRect.maxY - ((sy + sh - 6.0) / 88.0) * tileRect.height,
        width: unit(sw),
        height: unit(sh)
    )
}
```

---

### Task 1: Core & VPN Material Paper Cut Generators

**Files:**
- Modify: `Core/scripts/generate-icon.swift`
- Modify: `VPN/scripts/generate-icon.swift`

**Interfaces:**
- Produces: CLI `swift Core/scripts/generate-icon.swift <output.icns>` and `swift VPN/scripts/generate-icon.swift <output.icns>` outputting valid 10-size `.icns` files.

- [ ] **Step 1: Update `Core/scripts/generate-icon.swift` to Material Paper Cut**
  - Matte tile fill `#36414D` (with subtle outer squircle shadow only).
  - Inside squircle clip: 45° cast shadow polygon `[(27,73), (73,27), (104,58), (58,104)]` in `#252E37`.
  - Four rounded tiles (`rx = unit(4.5)`):
    - Top-left `rect(25, 25, 22, 22)` in `#E07A5F` (terracotta accent)
    - Top-right `rect(53, 25, 22, 22)` in `#F4F1EA`
    - Bottom-left `rect(25, 53, 22, 22)` in `#F4F1EA`
    - Bottom-right `rect(53, 53, 22, 22)` in `#DDD7CB`
  - Remove all `CGGradient`, radial sheen, translucent frame, inner drop shadows, and inner bevel strokes.

- [ ] **Step 2: Update `VPN/scripts/generate-icon.swift` to Material Paper Cut**
  - Matte tile fill `#2B6A9E` (with subtle outer squircle shadow only).
  - Inside squircle clip: 45° cast shadow polygon `[(50,21), (74,31), (106,63), (68,105), (31,68), (27,54)]` in `#1D4B73`.
  - Vertically split flat shield (`50,21` apex, shoulders `26,31` & `74,31`, waists `26,52` & `74,52`, cubic curve to bottom tip `50,80` with control points `(26,67),(37,75)` on left and `(74,67),(63,75)` on right):
    - Left half fill `#F5F3EE`, right half fill `#D5E5F2`.
  - Solid flat keyhole in `#2B6A9E`: circle centered at `pt(50, 47)` radius `unit(6.2)` + rounded stem `rect(46.5, 49, 7, 13)` radius `unit(3.2)`.
  - Remove all `CGGradient`, radial sheen, translucent backing shield, transparency-layer shadow, and inner bevel strokes.

- [ ] **Step 3: Parse & build-verify Core and VPN icons**
  - Run:
    ```bash
    swiftc -parse Core/scripts/generate-icon.swift VPN/scripts/generate-icon.swift && \
    ! grep -En "CGGradient|setShadow" Core/scripts/generate-icon.swift VPN/scripts/generate-icon.swift | grep -v "Outer macOS tile drop shadow"
    ```
  - Run both scripts into a fresh nested temp path (`mktemp -d`), confirm exit `0`, non-empty `.icns`, and `iconutil -c iconset` unpacks all 10 PNGs.

- [ ] **Step 4: Commit Core and VPN icon scripts**
  ```bash
  git add Core/scripts/generate-icon.swift VPN/scripts/generate-icon.swift
  git commit -m "feat(icons): switch Core and VPN icons to Material Paper Cut"
  ```

---

### Task 2: Files & Editor Material Paper Cut Generators

**Files:**
- Modify: `Files/scripts/generate-icon.swift`
- Modify: `Editor/scripts/generate-icon.swift`

**Interfaces:**
- Produces: CLI `swift Files/scripts/generate-icon.swift <output.icns>` and `swift Editor/scripts/generate-icon.swift <output.icns>` outputting valid 10-size `.icns` files.

- [ ] **Step 1: Update `Files/scripts/generate-icon.swift` to Material Paper Cut**
  - Matte tile fill `#367A68` (with subtle outer squircle shadow only).
  - Inside squircle clip: 45° cast shadow polygon `[(23,74), (78,36), (108,66), (53,104)]` in `#24574A`.
  - Back folder tab path (`x: 22..79, y: 27..44`, tab slope `(43,27) -> (49,34)`) filled in `#9CC9B7`.
  - Front flat paper flap `rect(21, 38, 58, 37)` (`rx = unit(5)`) filled in `#F5F3EE`.
  - Inlaid 2×2 flat panes alternating `#367A68` (TL, BR) and `#63A38F` (TR, BL), using `rect(29,45,19,10)`, `rect(52,45,19,10)`, `rect(29,58,19,10)`, `rect(52,58,19,10)` (`rx = unit(2)`) at `>= 64px`, and slightly wider inter-pane gap (`4px` horizontal/vertical gap in SVG units -> `rect(28,44,19,10)`, `rect(53,44,19,10)`, `rect(28,59,19,10)`, `rect(53,59,19,10)`) at `<= 32px`.
  - Remove all `CGGradient`, radial sheen, transparency-layer shadow, and inner bevel strokes.

- [ ] **Step 2: Update `Editor/scripts/generate-icon.swift` to Material Paper Cut**
  - Matte tile fill `#6C4C7D` (with subtle outer squircle shadow only).
  - Inside squircle clip: 45° cast shadow polygon `[(26,77), (60,22), (105,67), (56,107)]` in `#4D335B`.
  - Paper document (`x: 25..75, y: 22..78`, rounded corners `unit(4)` except top-right dog-ear cut `(60,22) -> (75,37)`) filled in `#F5F3EE`.
  - Clipped to document: left gutter strip `rect(25, 22, 11, 56)` in `#E3DAE8`, dog-ear fold triangle `[(60,22), (75,37), (60,37)]` in `#C9B9D4`.
  - Flat syntax bars (`rx = barH * 0.4`):
    - At `size >= 64`: 4 bars at `y = 34, 44, 54, 64` (`h = 5`, `x = 41`, widths `15, 26, 20, 24`, colors `#8C5CA3`, `#3E8E72`, `#3B80A6`, `#D47F4A`).
    - At `size <= 32`: 3 bold bars at `y = 35, 49, 63` (`h = 7`, `x = 41`, widths `16, 26, 22`, colors `#8C5CA3`, `#3E8E72`, `#D47F4A`).
  - Remove all `CGGradient`, radial sheen, foreground drop shadows, and inner bevel strokes.

- [ ] **Step 3: Parse & build-verify Files and Editor icons**
  - Run `swiftc -parse Files/scripts/generate-icon.swift Editor/scripts/generate-icon.swift`, verify zero `CGGradient`, and generate `.icns` into a fresh nested temp directory, verifying `iconutil -c iconset` unpacks all 10 PNGs cleanly.

- [ ] **Step 4: Commit Files and Editor icon scripts**
  ```bash
  git add Files/scripts/generate-icon.swift Editor/scripts/generate-icon.swift
  git commit -m "feat(icons): switch Files and Editor icons to Material Paper Cut"
  ```

---

### Task 3: CommandCenter & Notes Material Paper Cut Generators

**Files:**
- Modify: `CommandCenter/scripts/generate-icon.swift`
- Modify: `Notes/scripts/generate-icon.swift`

**Interfaces:**
- Produces: CLI `swift CommandCenter/scripts/generate-icon.swift <output.icns>` and `swift Notes/scripts/generate-icon.swift <output.icns>` outputting valid 10-size `.icns` files.

- [ ] **Step 1: Update `CommandCenter/scripts/generate-icon.swift` to Material Paper Cut**
  - Matte tile fill `#2D4245` (with subtle outer squircle shadow only).
  - Inside squircle clip: 45° cast shadow polygon `[(21,74), (79,26), (109,56), (51,104)]` in `#1D2C2E`.
  - Matte instrument card `rect(20, 25, 60, 50)` (`rx = unit(6)`) filled in `#1E2C2E`, clipped to card:
    - Top header bar `rect(20, 25, 60, 11)` in `#3E585B`.
    - At `size >= 64`: 3 flat header dots (`r = unit(2.2)`) at `pt(28, 30.5)` (`#E07A5F`), `pt(35, 30.5)` (`#E2B866`), `pt(42, 30.5)` (`#8DC288`). Omit at `size <= 32`.
    - 5 flat stepped background bars (`rx = unit(1.5)`) in `#3D6962`: `(26,62,7,7)`, `(36,57,7,12)`, `(46,60,7,9)`, `(56,55,7,14)`, `(66,59,7,10)`.
    - Crisp solid heartbeat polyline `[(24,52), (35,52), (41,44), (48,60), (56,41), (63,54), (76,54)]` stroked in `#98CA8E` (round cap/join, `lineWidth = size >= 64 ? unit(4.2) : max(1.4, unit(5.6))`, **no shadow/glow**).
  - Remove all `CGGradient`, radial sheen, card inner border, pulse glow, and inner bevel strokes.

- [ ] **Step 2: Update `Notes/scripts/generate-icon.swift` to Material Paper Cut**
  - Matte tile fill `#C48938` (warm ochre, with subtle outer squircle shadow only).
  - Inside squircle clip: 45° cast shadow polygon `[(26,77), (74,23), (104,53), (56,107)]` in `#966524`.
  - Warm paper card `rect(25, 22, 50, 56)` (`rx = unit(5.5)`) filled in `#FBF8F1`, clipped to card:
    - Sage top binding strip `rect(25, 22, 50, 10)` in `#4C7A63`.
    - Prose bars (`rx = unit(2)`):
      - At `size >= 64`: `rect(32, 38, 24, 4.5)` in `#383B39`, `rect(32, 47, 35, 4)` in `#B2ABA0`.
      - At `size <= 32`: single bold bar `rect(32, 39, 32, 6)` in `#383B39`.
    - 3-node connected graph: edges `pt(35,66) -> pt(50,58) -> pt(65,67)` stroked in `#4C7A63` (round cap/join, `lineWidth = size >= 64 ? unit(3.0) : max(1.2, unit(3.8))`); nodes centered at `(35,66)` `#4C7A63`, `(50,58)` `#3B7A9E`, `(65,67)` `#C96846` with radius `size >= 64 ? unit(4.2) : max(1.8, unit(5.2))`.
  - Remove all `CGGradient`, radial sheen, foreground card shadow, and inner bevel strokes.

- [ ] **Step 3: Parse & build-verify CommandCenter and Notes icons**
  - Run `swiftc -parse CommandCenter/scripts/generate-icon.swift Notes/scripts/generate-icon.swift`, verify zero `CGGradient` or pulse glow, and generate `.icns` into a fresh nested temp directory, verifying `iconutil -c iconset` unpacks all 10 PNGs cleanly.

- [ ] **Step 4: Commit CommandCenter and Notes icon scripts**
  ```bash
  git add CommandCenter/scripts/generate-icon.swift Notes/scripts/generate-icon.swift
  git commit -m "feat(icons): switch CommandCenter and Notes icons to Material Paper Cut"
  ```

---

### Task 4: Visual Contact-Sheet Inspection & Full Suite Verification

**Files:**
- Read/Verify: all 6 `<App>/scripts/generate-icon.swift` (no product file changes expected unless visual inspection surfaces a defect).

- [ ] **Step 1: Audit all 6 scripts for residual gloss/glow/gradients**
  - Run:
    ```bash
    ! grep -n "CGGradient" Core/scripts/generate-icon.swift VPN/scripts/generate-icon.swift Files/scripts/generate-icon.swift Editor/scripts/generate-icon.swift CommandCenter/scripts/generate-icon.swift Notes/scripts/generate-icon.swift
    ```
  - Verify each script has exactly **1** `setShadow` call (the outer macOS tile shadow before clipping to the squircle).

- [ ] **Step 2: Generate all 6 `.icns` into a temp directory and render visual inspection PNGs**
  - Run all 6 scripts into a temp folder, unpack with `iconutil -c iconset`, and inspect the rendered `icon_512x512@2x.png` (1024px) and `icon_32x32.png` / composite contact sheet via `read_file` to verify:
    - Upright orientation & exact 45° down-right clipped shadows (no CG Y-inversion errors).
    - Zero gloss, sheen, bevel, or glow inside any squircle.
    - Clean legibility at both Dock and small (`32px`/`16px`) sizes.

- [ ] **Step 3: Run full repo validation**
  - Run: `bash tests/run-all.sh`
  - Expected: exit `0` with `"All desktop-apps checks and tests passed."`
  - Run `git status --short` to confirm no temp files or unintended edits were left behind.
