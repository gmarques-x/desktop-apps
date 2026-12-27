# desktop-apps

Standalone suite of 6 native macOS Swift 6 desktop apps separated from [gmarques-x/dotfiles](https://github.com/gmarques-x/dotfiles):

- **Core** (`Core.app`) — Hyperkey, window snapping/tiling, app launcher, ScreenCaptureKit Cmd+Tab switcher, and Themes GUI (`com.dotfiles.core`)
- **VPN** (`VPN.app`) — WireGuard menu-bar manager supporting `.conf` and encrypted `.conf.enc` profiles (`com.dotfiles.vpn`)
- **Files** (`Files.app`) — Multi-pane tree file manager & Finder replacement (`com.dotfiles.files`)
- **Editor** (`Editor.app`) — Multi-pane code & text editor with syntax highlighting (`com.dotfiles.editor`)
- **Command Center** (`CommandCenter.app`) — Native Activity Monitor, live Network throughput & `networkQuality` speed test, Unified Console log streamer, and Launch Agents manager (`com.dotfiles.command-center`)
- **Notes** (`Notes.app`) — Local-first `~/Notes` Books → Chapters → Pages workspace with a Notion-style zero-Markdown block editor and inline/maximized vector diagrams (`com.dotfiles.notes`)

Shared UI tokens, contrast-safe theming, top-bar chrome, and main-menu helpers live in `DotfilesUI/`.

## Quick Start

Interactive **Zen TUI** installer (lets you choose which apps to build & install):

```sh
./install.sh
```

Preview the TUI safely with zero writes:

```sh
./install.sh --demo
```

Install specific apps non-interactively:

```sh
./install.sh --apps core,files,editor --non-interactive
./install.sh --apps all --make-cert --non-interactive
```

Uninstall selected apps (or all 5) cleanly (restores Core-managed macOS shortcuts and preserves real `~/.config/core/config.json`):

```sh
./install.sh --uninstall --apps vpn
./install.sh --uninstall --yes
```

## Code Signing (`--make-cert`)

By default, builds sign with the `"Dotfiles Local"` identity in your login keychain (if present) so macOS TCC permissions (Accessibility & Screen Recording) persist across rebuilds. Create it once with:

```sh
./build-app.sh --make-cert
```

## Direct Builds

```sh
./build-app.sh Core --release --install
./build-app.sh VPN --release --install
./build-app.sh Files --release --install
./build-app.sh Editor --release --install
./build-app.sh CommandCenter --release --install
./build-app.sh Notes --release --install
```

## Loose Theme Integration with `dotfiles`

Apps watch `$XDG_STATE_HOME/dotfiles/theme.json` (default `~/.local/state/dotfiles/theme.json`) for live palette updates from `dotfiles`'s `bin/themes`. They run standalone with the built-in Everforest Dark fallback when `dotfiles` is not installed.

## Testing

```sh
bash tests/run-all.sh                # Syntax checks, icon script parse, sandboxed install.test.sh
bash tests/run-all.sh --swift-tests  # Also runs `swift test` across all 6 Swift packages
```
