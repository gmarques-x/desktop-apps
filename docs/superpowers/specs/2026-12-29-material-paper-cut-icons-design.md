# Material Paper Cut App Icons Design

**Date:** 2026-12-29  
**Scope:** Small change — replace the 2D drawing routines in all 6 `<App>/scripts/generate-icon.swift` icon generators (`Core`, `VPN`, `Files`, `Editor`, `CommandCenter`, `Notes`).

## Intent & Why
The current macOS app icons across `desktop-apps` all use a glossy Big Sur recipe (vertical gradients, radial top sheens, shiny inner bevels, blurred foreground shadows, and a green glow on `CommandCenter`), and `Files`, `CommandCenter`, and `Notes` all share similar green hues. Replacing them with a flat, matte **Material Paper Cut** family removes all gloss and glow, creates tactile 2D depth purely through layered paper planes and crisp 45° clipped cast shadows, and gives every app a distinct Dock color.

## Goals, Non-Goals, Anti-Goals
- **Goals:**
  - Consistent macOS continuous squircle (`inset = s * 0.095`, `cornerRadius = tileRect.width * 0.2237`) across all 6 apps.
  - Strictly matte flat fills, layered 2D paper shapes, and sharp 45° down-right cast shadows clipped inside the squircle (`(+d, -d)` in CoreGraphics Y-up coordinates).
  - Distinct signature color per app (moving `Notes` to warm ochre `#C48938` so `Files`, `CommandCenter`, and `Notes` separate cleanly in the Dock).
  - Crisp legibility across all 10 `.iconset` sizes (`16×16` through `512×512@2x` / `1024px`), with targeted detail simplification at `<= 32px`.
- **Non-Goals:**
  - Modifying `build-app.sh`, `install.sh`, `Info.plist`, bundle IDs, or test harness scripts.
  - Rebuilding or installing `.app` bundles into `/Applications` (unless explicitly requested afterward).
- **Anti-Goals:**
  - Any gradients (`CGGradient`), radial sheens, inner squircle bevel strokes, blurred foreground shadows, or neon glows inside the squircle.

## Constraints
- Each script keeps its exact CLI contract: `swift <App>/scripts/generate-icon.swift <output.icns>`.
- Must produce valid `.icns` via `/usr/bin/iconutil` with all 10 standard macOS sizes (`16` to `1024`).
- `bash tests/run-all.sh` (including `swiftc -parse` on all 6 scripts) must pass with exit `0`.
- Visual verification must render real PNGs from the generated `.icns` into a temporary directory without mutating `/Applications` or `~/.config`.

## Approaches
1. **Update each standalone `<App>/scripts/generate-icon.swift` in place (Chosen)**
   - Keeps every app package self-contained and preserves `build-app.sh`, `tests/install.test.sh`, and `tests/run-all.sh` untouched. Repeats ~35 lines of squircle/`iconutil` boilerplate per script (same as today), keeping each file ~120–160 lines and trivial to maintain independently.
2. **Shared repo-level renderer script with thin per-app wrappers (Rejected)**
   - Deduplicates boilerplate, but introduces cross-directory path coupling when running a package's icon script directly and requires editing `tests/run-all.sh`.

## Design Specification

### Shared Tile Rules (Agent Defaults, Confirmed)
- **Outer squircle shadow:** Subtle standard macOS tile drop shadow *outside* the squircle (`offset: (0, -s * 0.015)`, `blur: s * 0.03`, `black @ 0.28`) so icons sit naturally alongside native macOS Dock icons. Zero blur or gloss *inside* the squircle.
- **Coordinate grid:** All motifs map cleanly from a normalized `100×100` design square (`6..94` tile bounds) onto `tileRect`, converted to CoreGraphics Y-up coordinates (`cgY = maxY - svgY`).
- **45° cast shadows:** Solid darker shade of each app's matte tile fill, projected down-right at an exact 45° angle from the motif's silhouette tangent points and clipped to the squircle.

### Per-App Palette & Geometry
| App | Matte Tile | 45° Shadow | Paper / Motif Details | `<= 32px` Simplification |
|---|---|---|---|---|
| **Core** | `#36414D` | `#252E37` | 2×2 rounded tiles: top-left `#E07A5F` (terracotta accent), top-right & bottom-left `#F4F1EA`, bottom-right `#DDD7CB`. | Same 2×2 grid (bold enough at 16px). |
| **VPN** | `#2B6A9E` | `#1D4B73` | Flat two-tone vertically split shield: left `#F5F3EE`, right `#D5E5F2`, solid `#2B6A9E` circular keyhole + rounded stem. | Same split shield + crisp keyhole. |
| **Files** | `#367A68` | `#24574A` | Back folder tab `#9CC9B7`, front paper flap `#F5F3EE`, inlaid 2×2 flat pane blocks alternating `#367A68` and `#63A38F`. | Slightly wider inter-pane gap so all 4 panes stay distinct. |
| **Editor** | `#6C4C7D` | `#4D335B` | Paper page `#F5F3EE`, left gutter `#E3DAE8`, top-right dog-ear fold `#C9B9D4`, 4 flat syntax bars (`#8C5CA3`, `#3E8E72`, `#3B80A6`, `#D47F4A`). | 3 thicker syntax bars (`#8C5CA3`, `#3E8E72`, `#D47F4A`) to prevent vertical bleed. |
| **Command Center** | `#2D4245` | `#1D2C2E` | Matte instrument card `#1E2C2E`, top bar `#3E585B` with 3 flat dots (`#E07A5F`, `#E2B866`, `#8DC288`), 5 flat stepped bars `#3D6962`, crisp solid `#98CA8E` heartbeat polyline (no glow). | Omit the 3 tiny header dots; thicken pulse stroke slightly. |
| **Notes** | `#C48938` | `#966524` | Warm paper card `#FBF8F1`, sage top binding strip `#4C7A63`, 2 prose bars (`#383B39`, `#B2ABA0`), 3-node connected graph (`#4C7A63` edges; nodes `#4C7A63`, `#3B7A9E`, `#C96846`). | 1 bold prose bar + slightly larger node radius so the 3-node graph reads clearly. |

## Left to the Builder
- Exact CoreGraphics helper implementation for SVG-to-CG coordinate mapping inside each standalone script.
- Visual verification of rendered `1024px`, `64px`, `32px`, and `16px` PNGs extracted from the generated `.icns` files via `read_file` before claiming completion.
