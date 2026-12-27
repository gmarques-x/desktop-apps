#!/usr/bin/env bash
# Sandboxed fixture tests for desktop-apps installer & build-app.sh.
# Never mutates real ~, ~/.config/core, or /Applications.
set -euo pipefail

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ROOT="$(mktemp -d)"
trap 'rm -rf "$ROOT"' EXIT

export HOME="$ROOT/home"
export XDG_CONFIG_HOME="$HOME/.config"
export XDG_DATA_HOME="$HOME/.local/share"
export XDG_STATE_HOME="$HOME/.local/state"
export DESKTOP_APPS_LIB_ONLY=1
export APPS_INSTALL_DIR="$ROOT/Applications"
mkdir -p "$HOME" "$XDG_CONFIG_HOME" "$XDG_DATA_HOME" "$XDG_STATE_HOME" "$APPS_INSTALL_DIR"

# shellcheck source=../install.sh
. "$REPO/install.sh"

pass() { printf '  ✓ %s\n' "$1"; }
fail() { printf '  ✗ %s\n' "$1" >&2; exit 1; }

# 1. Repo structure, .gitignore, config/core/config.json, and zero hardcoded /Users/ paths
for pkg in DotfilesUI Core VPN Files Editor CommandCenter Notes; do
  [ -f "$REPO/$pkg/Package.swift" ] || fail "missing $pkg/Package.swift"
done
for app in Core VPN Files Editor CommandCenter Notes; do
  [ -f "$REPO/$app/scripts/generate-icon.swift" ] || fail "missing $app/scripts/generate-icon.swift"
done
[ -x "$REPO/build-app.sh" ] || fail "missing executable build-app.sh"
[ -x "$REPO/install.sh" ] || fail "missing executable install.sh"
[ -f "$REPO/fixtures/palettes.json" ] || fail "missing fixtures/palettes.json"
[ -f "$REPO/config/core/config.json" ] || fail "missing config/core/config.json"

for ignored in Core/.build/ Core/build/ VPN/.build/ VPN/build/ Files/.build/ Files/build/ \
               Editor/.build/ Editor/build/ CommandCenter/.build/ CommandCenter/build/ \
               Notes/.build/ Notes/build/ \
               config/core/config.json.bak config/core/.config.json.tmp.sample; do
  GIT_CONFIG_GLOBAL=/dev/null git -C "$REPO" check-ignore -q "$ignored" \
    || fail ".gitignore does not ignore: $ignored"
done

python3 -B - "$REPO/config/core/config.json" <<'PY'
import json, sys
cfg = json.load(open(sys.argv[1], encoding="utf-8"))
assert cfg["hyperkey"]["quickTapAction"] == "capsLock", cfg["hyperkey"]
assert cfg["general"]["autoDisableConflictingMacOSShortcuts"] is True
assert cfg["windows"]["shortcuts"]["leftHalf"] == "hyper+h"
assert any(b["appName"] == "Command Center" and b["shortcut"] == "hyper+section" for b in cfg["launcher"]["bindings"])
PY

if grep -rn "/Users/" "$REPO/install.sh" "$REPO/build-app.sh" "$REPO/config/" "$REPO/fixtures/"; then
  fail "found hardcoded /Users/ path in tracked script/config"
fi
pass "Repo structure, .gitignore, config/core/config.json & /Users/ scan pass"

# 2. build-app.sh --help and invalid arg rejection
build_help="$(bash "$REPO/build-app.sh" --help)"
printf '%s\n' "$build_help" | grep -q "Core|VPN|Files|Editor|CommandCenter|Notes" || fail "build-app.sh --help missing app list"
printf '%s\n' "$build_help" | grep -q "DOTFILES_SIGN_IDENTITY" || fail "build-app.sh --help missing DOTFILES_SIGN_IDENTITY"
printf '%s\n' "$build_help" | grep -q "Dotfiles Local" || fail "build-app.sh --help missing Dotfiles Local"
if bash "$REPO/build-app.sh" UnknownApp >/dev/null 2>&1; then
  fail "build-app.sh unexpectedly accepted UnknownApp"
fi
if bash "$REPO/build-app.sh" --make-cert --sign-identity - >/dev/null 2>&1; then
  fail "build-app.sh unexpectedly accepted --make-cert --sign-identity -"
fi
pass "build-app.sh flags & validation work"

# 3. parse_apps_list normalization, deduplication, and invalid token rejection
all_parsed="$(parse_apps_list all | tr '\n' ' ')"
[ "$all_parsed" = "core vpn files editor command-center notes " ] || fail "parse_apps_list all got: $all_parsed"
mixed_parsed="$(parse_apps_list "VPN,CommandCenter,core,vpn,command-center" | tr '\n' ' ')"
[ "$mixed_parsed" = "vpn command-center core " ] || fail "parse_apps_list mixed got: $mixed_parsed"
if parse_apps_list "core,bogus" >/dev/null 2>&1; then
  fail "parse_apps_list accepted unknown token bogus"
fi
pass "parse_apps_list handles all, aliases, dedup & validation"

# 4. build_apps_checklist_json defaults, saved selection & installed detection
mkdir -p "$APPS_INSTALL_DIR/Core.app" "$APPS_INSTALL_DIR/Files.app"
items_default="$(build_apps_checklist_json "" "$APPS_INSTALL_DIR")"
python3 -B - "$items_default" <<'PY'
import json, sys
items = json.loads(sys.argv[1])
assert [i["id"] for i in items] == ["core", "vpn", "files", "editor", "command-center", "notes"], items
assert all(i["selected"] is True for i in items), items
by_id = {i["id"]: i for i in items}
assert by_id["core"]["installed"] is True and by_id["core"]["badge"] == "installed"
assert by_id["files"]["installed"] is True
assert by_id["vpn"]["installed"] is False and by_id["vpn"]["badge"] == ""
PY

SAVED="$ROOT/saved-apps"
printf 'vpn\neditor\n' > "$SAVED"
items_saved="$(build_apps_checklist_json "$SAVED" "$APPS_INSTALL_DIR")"
python3 -B - "$items_saved" <<'PY'
import json, sys
items = json.loads(sys.argv[1])
selected = {i["id"] for i in items if i["selected"]}
assert selected == {"vpn", "editor"}, selected
PY
rm -rf "$APPS_INSTALL_DIR/Core.app" "$APPS_INSTALL_DIR/Files.app"
pass "build_apps_checklist_json handles defaults, saved choices & installed badges"

# 5. Sandboxed install_selected_apps (all, subset, --debug flag passthrough)
STUBS="$ROOT/stubs"
mkdir -p "$STUBS"
BUILD_LOG="$ROOT/build.log"
: > "$BUILD_LOG"
cat > "$STUBS/build-app" <<'SH'
#!/usr/bin/env bash
printf 'APPS_INSTALL_DIR=%s %s\n' "${APPS_INSTALL_DIR:-}" "$*" >> "${BUILD_LOG}"
app="${1:-}"
if [ -n "${APPS_INSTALL_DIR:-}" ] && [ -n "$app" ]; then
  mkdir -p "${APPS_INSTALL_DIR}/${app}.app/Contents/MacOS"
fi
SH
chmod +x "$STUBS/build-app"

(
  BUILD_APP_BIN="$STUBS/build-app"
  BUILD_LOG="$BUILD_LOG"
  BUILD_CONFIG="release"
  EXPLICIT_SIGN_ID=""
  export BUILD_LOG
  install_selected_apps core vpn files editor command-center notes >/dev/null
)
for app in Core VPN Files Editor CommandCenter Notes; do
  grep -qx "APPS_INSTALL_DIR=$APPS_INSTALL_DIR $app --release --install" "$BUILD_LOG" \
    || fail "install_selected_apps did not build $app --release --install"
  [ -d "$APPS_INSTALL_DIR/${app}.app" ] || fail "missing stub ${app}.app"
done

rm -rf "$APPS_INSTALL_DIR"/*.app
: > "$BUILD_LOG"
(
  BUILD_APP_BIN="$STUBS/build-app"
  BUILD_LOG="$BUILD_LOG"
  BUILD_CONFIG="debug"
  EXPLICIT_SIGN_ID="Custom Cert"
  export BUILD_LOG
  install_selected_apps vpn files >/dev/null
)
[ ! -d "$APPS_INSTALL_DIR/Core.app" ] || fail "selective install built Core.app"
[ -d "$APPS_INSTALL_DIR/VPN.app" ] && [ -d "$APPS_INSTALL_DIR/Files.app" ] || fail "selective install missing VPN/Files"
grep -qx "APPS_INSTALL_DIR=$APPS_INSTALL_DIR VPN --debug --install --sign-identity Custom Cert" "$BUILD_LOG" \
  || fail "install_selected_apps did not forward --debug and --sign-identity"
pass "Sandboxed install_selected_apps honors full, selective, --debug & signing flags"

# 6. Sandboxed ensure_vpn_deps
BREW_LOG="$ROOT/brew.log"
: > "$BREW_LOG"
cat > "$STUBS/brew" <<'SH'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "${BREW_LOG}"
SH
chmod +x "$STUBS/brew"

VPN_BIN_FULL="$ROOT/vpn-bin-full"
mkdir -p "$VPN_BIN_FULL"
for t in wg-quick wireguard-go bash; do
  printf '#!/bin/sh\nexit 0\n' > "$VPN_BIN_FULL/$t"
  chmod +x "$VPN_BIN_FULL/$t"
done
(
  BREW="$STUBS/brew"
  BREW_LOG="$BREW_LOG"
  VPN_TOOL_SEARCH_DIRS="$VPN_BIN_FULL"
  export BREW_LOG
  ensure_vpn_deps >/dev/null
)
[ ! -s "$BREW_LOG" ] || fail "ensure_vpn_deps ran brew even though all tools exist"

VPN_BIN_EMPTY="$ROOT/vpn-bin-empty"
mkdir -p "$VPN_BIN_EMPTY"
(
  BREW="$STUBS/brew"
  BREW_LOG="$BREW_LOG"
  VPN_TOOL_SEARCH_DIRS="$VPN_BIN_EMPTY"
  export BREW_LOG
  ensure_vpn_deps >/dev/null
)
grep -qx "install wireguard-tools bash" "$BREW_LOG" \
  || fail "ensure_vpn_deps did not run brew install wireguard-tools bash"
pass "Sandboxed ensure_vpn_deps detects present/missing WireGuard dependencies"

# 7. Sandboxed seed_core_config (copy-if-missing, never overwrites existing user file)
rm -rf "$XDG_CONFIG_HOME/core"
seed_core_config >/dev/null
[ -s "$XDG_CONFIG_HOME/core/config.json" ] || fail "seed_core_config did not create ~/.config/core/config.json"
printf '{"custom":true}\n' > "$XDG_CONFIG_HOME/core/config.json"
seed_core_config >/dev/null
[ "$(cat "$XDG_CONFIG_HOME/core/config.json")" = '{"custom":true}' ] \
  || fail "seed_core_config overwrote existing user config.json"
pass "Sandboxed seed_core_config seeds copy-if-missing and preserves user config"

# 8. Sandboxed uninstall_selected_apps (selective + full + Core shortcut restore + real config preserved)
UNINSTALL_LOG="$ROOT/uninstall.log"
: > "$UNINSTALL_LOG"
for app in Core VPN Files Editor CommandCenter Notes; do
  mkdir -p "$APPS_INSTALL_DIR/${app}.app/Contents/MacOS"
done
cat > "$APPS_INSTALL_DIR/Core.app/Contents/MacOS/Core" <<'SH'
#!/usr/bin/env bash
printf 'Core %s\n' "$*" >> "${UNINSTALL_LOG}"
SH
chmod +x "$APPS_INSTALL_DIR/Core.app/Contents/MacOS/Core"

(
  export UNINSTALL_LOG
  APPS_UNINSTALL_SKIP_QUIT=1 uninstall_selected_apps vpn >/dev/null
)
[ ! -e "$APPS_INSTALL_DIR/VPN.app" ] || fail "selective uninstall did not remove VPN.app"
[ -d "$APPS_INSTALL_DIR/Core.app" ] && [ -d "$APPS_INSTALL_DIR/Files.app" ] \
  || fail "selective uninstall removed unrelated apps"

(
  export UNINSTALL_LOG
  APPS_UNINSTALL_SKIP_QUIT=1 uninstall_selected_apps core files editor command-center notes >/dev/null
)
grep -qx "Core --restore-shortcuts" "$UNINSTALL_LOG" \
  || fail "uninstall_selected_apps did not invoke Core --restore-shortcuts"
for app in Core VPN Files Editor CommandCenter Notes; do
  [ ! -e "$APPS_INSTALL_DIR/${app}.app" ] || fail "uninstall_selected_apps left ${app}.app"
done
[ "$(cat "$XDG_CONFIG_HOME/core/config.json")" = '{"custom":true}' ] \
  || fail "uninstall_selected_apps touched real ~/.config/core/config.json"

# Owned symlink ~/.config/core -> inside REPO_DIR IS unlinked
rm -rf "$XDG_CONFIG_HOME/core"
ln -s "$REPO/config/core" "$XDG_CONFIG_HOME/core"
uninstall_selected_apps core >/dev/null
[ ! -L "$XDG_CONFIG_HOME/core" ] || fail "uninstall_selected_apps did not unlink owned ~/.config/core symlink"
pass "Sandboxed uninstall_selected_apps handles selective/full removal & preserves real config"

# 9. macos_accessibility_pane & install.sh --help flags
[ "$(macos_accessibility_pane 15.5)" = "Accessibility" ] || fail "macOS 15 pane mismatch"
[ "$(macos_accessibility_pane 26.1)" = "Accessibility" ] || fail "macOS 26 pane mismatch"
[ "$(macos_accessibility_pane 27.1)" = "Device Control and Data Access" ] || fail "macOS 27.1 pane mismatch"
[ "$(macos_accessibility_pane 27.3)" = "System & App Protection Override" ] || fail "macOS 27.3 pane mismatch"
help_out="$(DESKTOP_APPS_LIB_ONLY=0 bash "$REPO/install.sh" --help)"
for flag in "--apps LIST" "--debug" "--release" "--make-cert" "--uninstall" "--demo"; do
  printf '%s\n' "$help_out" | grep -q -- "$flag" || fail "install.sh --help missing $flag"
done
pass "macos_accessibility_pane & install.sh --help verified"

echo "all desktop-apps tests passed"
