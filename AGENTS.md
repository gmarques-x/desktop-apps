# desktop-apps

## Project
Standalone macOS Swift 6 desktop suite at `~/Developer/desktop-apps` (`Core`, `VPN`, `Files`, `Editor`, `CommandCenter`, `Notes`) built on shared local package `DotfilesUI`.
- **Entrypoint**: `install.sh` (interactive Zen TUI app picker via `bin/install-tui.py`, `--apps`, `--plain`, `--non-interactive`, `--uninstall`, `--demo`).
- **Builder**: `build-app.sh` (SwiftPM release/debug builds, icon generation, `"Dotfiles Local"` code signing, clean install into `/Applications`).
- **Packages**: `DotfilesUI/`, `Core/`, `VPN/`, `Files/`, `Editor/`, `CommandCenter/`, `Notes/`.
- **Support**: `config/core/config.json` (seed template copied only if `~/.config/core/config.json` is missing), `fixtures/palettes.json` (14-palette WCAG test fixture), `tests/`.

## Commands
```sh
bash tests/run-all.sh                 # Full shell/python/swiftc checks + sandboxed install.test.sh
bash tests/run-all.sh --swift-tests   # Above + `swift test` across all 6 Swift packages
./install.sh --demo                   # Safe Zen TUI preview (zero writes)
./install.sh --help                   # List flags and env overrides
./build-app.sh Core --release         # Build Core.app (with CoreHIDGuard) into Core/build/Core.app
./build-app.sh VPN --release          # Build VPN.app into VPN/build/VPN.app
./build-app.sh Files --release        # Build Files.app into Files/build/Files.app
./build-app.sh Editor --release       # Build Editor.app into Editor/build/Editor.app
./build-app.sh CommandCenter --release # Build CommandCenter.app into CommandCenter/build/CommandCenter.app
./build-app.sh Notes --release # Build Notes.app into Notes/build/Notes.app
```

## Done means
- `bash tests/run-all.sh` passes with exit `0` (Bash 3.2 compatible `/bin/bash`, Python 3.9+ stdlib only `/usr/bin/python3`).
- When Swift code changes, affected packages pass `swift test` (or `bash tests/run-all.sh --swift-tests`).

## Never
- Never rename `com.dotfiles.*` bundle IDs or `"Dotfiles Local"` cert without user confirmation (breaks macOS TCC grants).
- Never mutate real `~`, `~/.config/core/config.json`, or `/Applications` inside fixture tests.
- Never commit `*/.build/`, `*/build/`, secrets, or real WireGuard profiles.
- Never run `git push` without an explicit user request.
