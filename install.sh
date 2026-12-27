#!/usr/bin/env bash
# Standalone installer for native macOS Swift 6 desktop apps:
# Core, VPN, Files, Editor, and Command Center.
#
# On a fresh Mac:
#   curl -fsSL https://raw.githubusercontent.com/gmarques-x/desktop-apps/main/install.sh | bash
#
# Usage:
#   ./install.sh [OPTIONS]
#
# Options:
#   --apps LIST           Comma-separated apps to install/uninstall, or 'all'
#                         (core, vpn, files, editor, command-center, notes)
#   --debug               Build Debug configuration
#   --release             Build Release configuration (default)
#   --make-cert           Create local "Dotfiles Local" code-signing cert before building
#   --sign-identity NAME  Override code-signing identity (or set DOTFILES_SIGN_IDENTITY)
#   --uninstall           Cleanly quit and remove selected apps (or all installed apps)
#   -y, --yes             Skip confirmation prompt on --uninstall
#   --plain               Classic line-by-line terminal output (skip Zen TUI)
#   --non-interactive     Run without TUI or prompts
#   --demo                Preview the Zen-mode animated TUI without modifying the system
#   --worker              Internal flag invoked by bin/install-tui.py
#   -h, --help            Show this help
set -uo pipefail

clt() {
  xcode-select -p >/dev/null 2>&1 && return 0
  printf '    Installing Apple Command Line Tools (git, compilers, python3): click Install in the window that opens.\n'
  xcode-select --install >/dev/null 2>&1 || true
  local sentinel="/tmp/.com.apple.dt.CommandLineTools.installondemand.in-progress"
  local saw_sentinel=0 waited=0
  until xcode-select -p >/dev/null 2>&1; do
    if [ -e "$sentinel" ]; then
      saw_sentinel=1
    elif [ "$saw_sentinel" = 1 ]; then
      sleep 10
      xcode-select -p >/dev/null 2>&1 && break
      printf '    ! Command Line Tools installation was cancelled or did not complete.\n' >&2
      exit 1
    elif [ "$waited" -ge 120 ]; then
      printf '    ! Timed out waiting for Command Line Tools installation to start.\n' >&2
      exit 1
    fi
    sleep 5
    waited=$((waited + 5))
  done
  printf '    ✓ Command Line Tools installed.\n'
}

REPO_URL="${DESKTOP_APPS_REPO_URL:-https://github.com/gmarques-x/desktop-apps.git}"
HERE=""
[ -n "${BASH_SOURCE[0]:-}" ] && HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" 2>/dev/null && pwd || true)"
if [ "${DESKTOP_APPS_LIB_ONLY:-0}" != 1 ]; then
  if [ -z "$HERE" ] || [ ! -f "$HERE/build-app.sh" ]; then
    DEST="$HOME/Developer/desktop-apps"
    printf 'desktop-apps: cloning into %s\n' "$DEST"
    clt
    if [ -e "$DEST/.git" ]; then
      GIT_SSH_COMMAND='ssh -o BatchMode=yes' git -C "$DEST" pull --ff-only --quiet \
        || printf '    ! could not update %s; using it as it is\n' "$DEST"
    else
      mkdir -p "$HOME/Developer"
      git clone --quiet "$REPO_URL" "$DEST" || { printf 'Could not clone %s\n' "$REPO_URL" >&2; exit 1; }
    fi
    if (: </dev/tty) 2>/dev/null; then exec bash "$DEST/install.sh" "$@" </dev/tty; fi
    exec bash "$DEST/install.sh" "$@"
  fi
fi

REPO_DIR="${DESKTOP_APPS_DIR:-$HERE}"
TUI_SCRIPT="$REPO_DIR/bin/install-tui.py"
BUILD_APP_BIN="${BUILD_APP_BIN:-$REPO_DIR/build-app.sh}"
APPS_INSTALL_DIR="${APPS_INSTALL_DIR:-/Applications}"
SWIFT_BIN="${SWIFT_BIN:-swift}"
BREW="${BREW:-}"
VPN_TOOL_SEARCH_DIRS="${VPN_TOOL_SEARCH_DIRS:-/opt/homebrew/bin:/usr/local/bin}"
DEFAULT_CERT_NAME="Dotfiles Local"
EXPLICIT_SIGN_ID="${DOTFILES_SIGN_IDENTITY:-}"

CONFIG="${XDG_CONFIG_HOME:-$HOME/.config}"
XSTATE="${XDG_STATE_HOME:-$HOME/.local/state}"
STATE="$XSTATE/desktop-apps"
SAVED_APPS_FILE="$STATE/apps"

usage() {
  cat <<'EOF'
Usage: install.sh [OPTIONS]

Build, sign, and install native macOS Swift 6 desktop apps (Core, VPN, Files,
Editor, Command Center).

Options:
  --apps LIST           Comma-separated list of apps or 'all'
                        (core, vpn, files, editor, command-center, notes)
  --debug               Build Debug configuration
  --release             Build Release configuration (default)
  --make-cert           Create local "Dotfiles Local" code-signing cert before building
  --sign-identity NAME  Override code-signing identity (or set DOTFILES_SIGN_IDENTITY)
  --uninstall           Quit and remove selected apps (or all installed suite apps)
  -y, --yes             Skip confirmation prompt with --uninstall
  --plain               Classic line-by-line output (skip Zen TUI)
  --non-interactive     Run without TUI or interactive prompts
  --demo                Preview the Zen TUI without modifying the system
  --worker              Internal flag invoked by bin/install-tui.py
  -h, --help            Show this help

Environment variables:
  APPS_INSTALL_DIR=/path       Target install directory (default: /Applications)
  DOTFILES_SIGN_IDENTITY=name  Code-signing identity name (default: "Dotfiles Local")
  DESKTOP_APPS_PLAIN=1         Disable the Zen TUI
  DESKTOP_APPS_NONINTERACTIVE=1  Run without prompts
EOF
}

PLAIN_FLAG=0
WORKER_FLAG=0
DEMO_FLAG=0
NONINTERACTIVE_FLAG=0
UNINSTALL_FLAG=0
YES_FLAG=0
MAKE_CERT_FLAG=0
BUILD_CONFIG="release"
APPS_ARG=""
RAW_ARGS=()

if [ "${DESKTOP_APPS_LIB_ONLY:-0}" != 1 ]; then
  while [ "$#" -gt 0 ]; do
    case "$1" in
      -h|--help)
        usage
        exit 0
        ;;
      --apps)
        shift
        [ "$#" -gt 0 ] && [ -n "$1" ] || { printf 'install.sh: --apps requires a value\n' >&2; exit 2; }
        APPS_ARG="${APPS_ARG:+$APPS_ARG,}$1"
        RAW_ARGS+=("--apps" "$1")
        ;;
      --apps=*)
        val="${1#--apps=}"
        [ -n "$val" ] || { printf 'install.sh: --apps requires a value\n' >&2; exit 2; }
        APPS_ARG="${APPS_ARG:+$APPS_ARG,}$val"
        RAW_ARGS+=("--apps" "$val")
        ;;
      --debug)
        BUILD_CONFIG="debug"
        RAW_ARGS+=("--debug")
        ;;
      --release)
        BUILD_CONFIG="release"
        RAW_ARGS+=("--release")
        ;;
      --make-cert)
        MAKE_CERT_FLAG=1
        RAW_ARGS+=("--make-cert")
        ;;
      --sign-identity)
        shift
        [ "$#" -gt 0 ] && [ -n "$1" ] || { printf 'install.sh: --sign-identity requires a name\n' >&2; exit 2; }
        EXPLICIT_SIGN_ID="$1"
        RAW_ARGS+=("--sign-identity" "$1")
        ;;
      --sign-identity=*)
        val="${1#--sign-identity=}"
        [ -n "$val" ] || { printf 'install.sh: --sign-identity requires a name\n' >&2; exit 2; }
        EXPLICIT_SIGN_ID="$val"
        RAW_ARGS+=("--sign-identity" "$val")
        ;;
      --uninstall)
        UNINSTALL_FLAG=1
        RAW_ARGS+=("--uninstall")
        ;;
      -y|--yes)
        YES_FLAG=1
        RAW_ARGS+=("--yes")
        ;;
      --plain)
        PLAIN_FLAG=1
        ;;
      --non-interactive)
        NONINTERACTIVE_FLAG=1
        PLAIN_FLAG=1
        ;;
      --demo)
        DEMO_FLAG=1
        ;;
      --worker)
        WORKER_FLAG=1
        ;;
      *)
        printf 'install.sh: unknown option: %s\n' "$1" >&2
        usage >&2
        exit 2
        ;;
    esac
    shift
  done

  if [ "${DESKTOP_APPS_PLAIN:-0}" = "1" ]; then PLAIN_FLAG=1; fi
  if [ "${DESKTOP_APPS_NONINTERACTIVE:-0}" = "1" ]; then
    NONINTERACTIVE_FLAG=1
    PLAIN_FLAG=1
  fi

  if [ "$DEMO_FLAG" = 1 ]; then
    command -v python3 >/dev/null 2>&1 || { printf 'python3 is required for --demo\n' >&2; exit 1; }
    [ -f "$TUI_SCRIPT" ] || { printf 'Zen TUI script not found at %s\n' "$TUI_SCRIPT" >&2; exit 1; }
    exec python3 "$TUI_SCRIPT" \
      --title "desktop-apps" \
      --subtitle "Native macOS Suite Installer" \
      --demo
  fi

  if [ "$WORKER_FLAG" = 0 ] && [ "$PLAIN_FLAG" = 0 ] && [ "$NONINTERACTIVE_FLAG" = 0 ] && \
     [ -t 1 ] && (: </dev/tty) 2>/dev/null && \
     command -v python3 >/dev/null 2>&1 && [ -f "$TUI_SCRIPT" ]; then
    if [ "${#RAW_ARGS[@]}" -gt 0 ]; then
      exec python3 "$TUI_SCRIPT" \
        --title "desktop-apps" \
        --subtitle "Native macOS Suite Installer" \
        --log-name "desktop-apps" \
        --worker "$REPO_DIR/install.sh" \
        -- "${RAW_ARGS[@]}"
    else
      exec python3 "$TUI_SCRIPT" \
        --title "desktop-apps" \
        --subtitle "Native macOS Suite Installer" \
        --log-name "desktop-apps" \
        --worker "$REPO_DIR/install.sh"
    fi
  fi
fi

# ---------------------------------------------------------------- TUI protocol

EVENT_FD="${TUI_EVENT_FD:-${DOTFILES_EVENT_FD:-}}"
REPLY_FD="${TUI_REPLY_FD:-${DOTFILES_REPLY_FD:-}}"
TUI_MODE=0
if [ "$WORKER_FLAG" = 1 ] && [ -n "$EVENT_FD" ] && [ -n "$REPLY_FD" ]; then
  case "$EVENT_FD:$REPLY_FD" in
    *[!0-9:]*) ;;
    *) TUI_MODE=1 ;;
  esac
fi

if [ -t 1 ] && [ "$TUI_MODE" = 0 ]; then
  B=$'\033[1m' DIM=$'\033[2m' G=$'\033[32m' Y=$'\033[33m' C=$'\033[36m' R=$'\033[31m' N=$'\033[0m'
else
  B="" DIM="" G="" Y="" C="" R="" N=""
fi

WARN_COUNT=0
ERROR_COUNT=0
MANUAL_TITLES=()
MANUAL_STEPS=()
MANUAL_VERIFIES=()

pretty() { printf '%s' "${1/#"$HOME"/\~}"; }

json_esc() {
  local s="$1"
  s="${s//\\/\\\\}"
  s="${s//\"/\\\"}"
  s="${s//$'\t'/\\t}"
  s="${s//$'\r'/\\r}"
  s="${s//$'\n'/\\n}"
  printf '%s' "$s"
}

json_field() {
  python3 -B -c "import json,sys; d=json.loads(sys.argv[1]); $2" "$1" 2>/dev/null || true
}

emit() {
  [ "$TUI_MODE" = 1 ] || return 0
  eval "printf '%s\n' \"\$1\" >&$EVENT_FD"
}

tui_reply() {
  local line=""
  eval "IFS= read -r line <&$REPLY_FD" || return 1
  printf '%s' "$line"
}

tui_init() {
  local steps_json="$1" subtitle="${2:-Native macOS Suite Installer}"
  if [ "$TUI_MODE" = 1 ]; then
    emit "{\"type\":\"init\",\"title\":\"desktop-apps\",\"subtitle\":\"$(json_esc "$subtitle")\",\"steps\":$steps_json}"
  fi
}

tui_step() {
  local idx="$1" title="$2"
  if [ "$TUI_MODE" = 1 ]; then
    emit "{\"type\":\"step\",\"index\":$idx,\"title\":\"$(json_esc "$title")\"}"
  else
    printf '\n%s[%d] %s%s\n' "$B$C" "$((idx + 1))" "$title" "$N"
  fi
}

tui_task_start() {
  local name="$1"
  if [ "$TUI_MODE" = 1 ]; then
    emit "{\"type\":\"task_start\",\"name\":\"$(json_esc "$name")\"}"
  else
    printf '  %s·%s %s\n' "$DIM" "$N" "$name"
  fi
}

tui_task_done() {
  local name="$1" note="${2:-}"
  if [ "$TUI_MODE" = 1 ]; then
    emit "{\"type\":\"task_done\",\"name\":\"$(json_esc "$name")\",\"note\":\"$(json_esc "$note")\"}"
  else
    if [ -n "$note" ]; then
      printf '  %s✓%s %s %s(%s)%s\n' "$G" "$N" "$name" "$DIM" "$note" "$N"
    else
      printf '  %s✓%s %s\n' "$G" "$N" "$name"
    fi
  fi
}

tui_task_warn() {
  local name="$1" note="${2:-}"
  WARN_COUNT=$((WARN_COUNT + 1))
  if [ "$TUI_MODE" = 1 ]; then
    emit "{\"type\":\"task_warn\",\"name\":\"$(json_esc "$name")\",\"note\":\"$(json_esc "$note")\"}"
  else
    printf '  %s!%s %s%s\n' "$Y" "$N" "$name" "${note:+: $note}"
  fi
}

tui_task_skip() {
  local name="$1" note="${2:-}"
  if [ "$TUI_MODE" = 1 ]; then
    emit "{\"type\":\"task_skip\",\"name\":\"$(json_esc "$name")\",\"note\":\"$(json_esc "$note")\"}"
  else
    printf '  %s–%s %s%s\n' "$DIM" "$N" "$name" "${note:+ ($note)}"
  fi
}

tui_detail() {
  if [ "$TUI_MODE" = 1 ]; then
    emit "{\"type\":\"detail\",\"text\":\"$(json_esc "$1")\"}"
  fi
}

ok()   { if [ "$TUI_MODE" = 1 ]; then emit "{\"type\":\"log\",\"level\":\"ok\",\"msg\":\"$(json_esc "$1")\"}"; else printf '  %s✓%s %s\n' "$G" "$N" "$1"; fi; }
warn() { WARN_COUNT=$((WARN_COUNT + 1)); if [ "$TUI_MODE" = 1 ]; then emit "{\"type\":\"log\",\"level\":\"warn\",\"msg\":\"$(json_esc "$1")\"}"; else printf '  %s!%s %s\n' "$Y" "$N" "$1" >&2; fi; }
info() { if [ "$TUI_MODE" = 1 ]; then emit "{\"type\":\"log\",\"level\":\"info\",\"msg\":\"$(json_esc "$1")\"}"; else printf '  %s·%s %s\n' "$DIM" "$N" "$1"; fi; }
die()  { ERROR_COUNT=$((ERROR_COUNT + 1)); if [ "$TUI_MODE" = 1 ]; then emit "{\"type\":\"fail\",\"msg\":\"$(json_esc "$1")\"}"; else printf '  %s✗%s %s\n' "$R" "$N" "$1" >&2; fi; exit 1; }

add_manual_action() {
  local title="$1" verify="$2"
  shift 2
  MANUAL_TITLES+=("$title")
  MANUAL_VERIFIES+=("$verify")
  local joined="" s
  for s in "$@"; do
    joined="${joined}${joined:+$'\n'}$s"
  done
  MANUAL_STEPS+=("$joined")
  if [ "$TUI_MODE" = 1 ]; then
    local payload
    payload="$(python3 -B -c '
import json, sys
title, verify, steps = sys.argv[1], sys.argv[2], sys.argv[3:]
print(json.dumps({"type": "manual_action", "title": title, "steps": steps, "verify": verify}))
' "$title" "$verify" "$@")"
    emit "$payload"
  fi
}

print_plain_manual_actions() {
  [ "$TUI_MODE" = 0 ] || return 0
  [ "${#MANUAL_TITLES[@]}" -gt 0 ] || return 0
  printf '\n%s============================================================%s\n' "$B$Y" "$N"
  printf '%s  MANUAL STEPS REMAINING%s\n' "$B$Y" "$N"
  printf '%s============================================================%s\n' "$B$Y" "$N"
  local i line
  for i in "${!MANUAL_TITLES[@]}"; do
    printf '\n  %s%d. %s%s\n' "$B$Y" "$((i + 1))" "${MANUAL_TITLES[$i]}" "$N"
    while IFS= read -r line; do
      [ -n "$line" ] && printf '     • %s\n' "$line"
    done <<<"${MANUAL_STEPS[$i]}"
    if [ -n "${MANUAL_VERIFIES[$i]}" ]; then
      printf '     %sVerify: %s%s\n' "$DIM" "${MANUAL_VERIFIES[$i]}" "$N"
    fi
  done
  printf '\n%s============================================================%s\n' "$B$Y" "$N"
}

tui_finish() {
  local ok_flag="$1" summary="$2"
  if [ "$TUI_MODE" = 1 ]; then
    local payload
    payload="$(python3 -B -c '
import json, sys
ok = sys.argv[1] == "1"
summary = sys.argv[2]
print(json.dumps({"type": "done", "next": summary} if ok else {"type": "fail", "msg": summary}))
' "$ok_flag" "$summary")"
    emit "$payload"
  fi
}

# ---------------------------------------------------------------- App catalog helpers

# Canonical app token -> App bundle name
app_name_for_token() {
  case "$1" in
    core) printf 'Core' ;;
    vpn) printf 'VPN' ;;
    files) printf 'Files' ;;
    editor) printf 'Editor' ;;
    command-center) printf 'CommandCenter' ;;
    notes) printf 'Notes' ;;
    *) return 1 ;;
  esac
}

app_label_for_token() {
  case "$1" in
    core) printf 'Core' ;;
    vpn) printf 'VPN' ;;
    files) printf 'Files' ;;
    editor) printf 'Editor' ;;
    command-center) printf 'Command Center' ;;
    notes) printf 'Notes' ;;
    *) return 1 ;;
  esac
}

app_bundle_id_for_token() {
  case "$1" in
    core) printf 'com.dotfiles.core' ;;
    vpn) printf 'com.dotfiles.vpn' ;;
    files) printf 'com.dotfiles.files' ;;
    editor) printf 'com.dotfiles.editor' ;;
    command-center) printf 'com.dotfiles.command-center' ;;
    notes) printf 'com.dotfiles.notes' ;;
    *) return 1 ;;
  esac
}

# normalize_app_token TOKEN: prints canonical lowercase token or exits 1.
normalize_app_token() {
  local lower
  lower="$(printf '%s' "$1" | tr '[:upper:]' '[:lower:]')"
  case "$lower" in
    core) printf 'core' ;;
    vpn) printf 'vpn' ;;
    files) printf 'files' ;;
    editor) printf 'editor' ;;
    command-center|commandcenter) printf 'command-center' ;;
    notes) printf 'notes' ;;
    *) return 1 ;;
  esac
}

ALL_APP_TOKENS=(core vpn files editor command-center notes)

# parse_apps_list CSV: outputs newline-delimited deduplicated canonical tokens.
parse_apps_list() {
  local raw="${1:-}"
  if [ -z "$raw" ]; then
    return 1
  fi
  local lower_raw
  lower_raw="$(printf '%s' "$raw" | tr '[:upper:]' '[:lower:]')"
  if [ "$lower_raw" = "all" ]; then
    printf '%s\n' "${ALL_APP_TOKENS[@]}"
    return 0
  fi
  local IFS=',' item trimmed canon seen=" "
  for item in $raw; do
    trimmed="${item#"${item%%[![:space:]]*}"}"
    trimmed="${trimmed%"${trimmed##*[![:space:]]}"}"
    [ -n "$trimmed" ] || continue
    if [ "$(printf '%s' "$trimmed" | tr '[:upper:]' '[:lower:]')" = "all" ]; then
      printf '%s\n' "${ALL_APP_TOKENS[@]}"
      return 0
    fi
    canon="$(normalize_app_token "$trimmed")" || {
      printf 'install.sh: unknown app: %s (expected: core, vpn, files, editor, command-center, notes, or all)\n' "$trimmed" >&2
      return 2
    }
    case "$seen" in
      *" $canon "*) ;;
      *) seen="${seen}${canon} "; printf '%s\n' "$canon" ;;
    esac
  done
  if [ "$seen" = " " ]; then
    printf 'install.sh: --apps list is empty\n' >&2
    return 2
  fi
}

build_apps_checklist_json() {
  local saved_file="${1:-}" apps_dir="${APPS_INSTALL_DIR:-/Applications}"
  python3 -B - "$saved_file" "$apps_dir" <<'PY'
import json, os, sys

saved_file, apps_dir = sys.argv[1:3]
apps_dir = apps_dir.rstrip("/") or "/"

saved = None
if saved_file and os.path.isfile(saved_file):
    with open(saved_file, "r", encoding="utf-8") as f:
        saved = {ln.strip() for ln in f if ln.strip()}

catalog = [
    ("core", "Core", "Core.app", "Hyperkey, Window Manager, App Launcher, Switcher & Themes GUI"),
    ("vpn", "VPN", "VPN.app", "WireGuard menu-bar manager (.conf & .conf.enc profiles)"),
    ("files", "Files", "Files.app", "Multi-pane tree file manager & Finder replacement"),
    ("editor", "Editor", "Editor.app", "Multi-pane code & text editor with syntax highlighting"),
    ("command-center", "Command Center", "CommandCenter.app", "Activity Monitor, Network Speed Test & Unified Console"),
    ("notes", "Notes", "Notes.app", "Local Markdown Books/Chapters/Pages & vector diagrams"),
]

items = []
for tok, label, bundle, desc in catalog:
    installed = os.path.isdir(os.path.join(apps_dir, bundle))
    checked = (tok in saved) if saved is not None else True
    items.append({
        "id": tok,
        "label": label,
        "description": desc,
        "category": "Native macOS Apps",
        "selected": checked,
        "installed": installed,
        "badge": "installed" if installed else "",
    })

print(json.dumps(items))
PY
}

macos_accessibility_pane() {
  local ver="${1:-}" major="" minor="0"
  if [ -z "$ver" ] && command -v sw_vers >/dev/null 2>&1; then
    ver="$(sw_vers -productVersion 2>/dev/null || true)"
  fi
  major="${ver%%.*}"
  case "$ver" in
    *.*) minor="${ver#*.}"; minor="${minor%%.*}" ;;
  esac
  [ -n "$minor" ] || minor="0"
  case "$major:$minor" in
    *[!0-9:]*) printf 'Accessibility'; return 0 ;;
  esac
  if [ -z "$major" ] || [ "$major" -lt 27 ]; then
    printf 'Accessibility'
  elif [ "$major" -eq 27 ] && [ "$minor" -lt 3 ]; then
    printf 'Device Control and Data Access'
  else
    printf 'System & App Protection Override'
  fi
}

find_brew() {
  if [ -n "${BREW:-}" ] && [ -x "$BREW" ]; then
    printf '%s' "$BREW"
    return 0
  fi
  local p
  for p in /opt/homebrew/bin/brew /usr/local/bin/brew; do
    if [ -x "$p" ]; then printf '%s' "$p"; return 0; fi
  done
  command -v brew 2>/dev/null || return 1
}

identity_exists() {
  local identity="$1"
  command -v security >/dev/null 2>&1 || return 1
  security find-identity -v -p codesigning 2>/dev/null | grep -Fq "\"${identity}\""
}

# ---------------------------------------------------------------- Core actions

_find_tool_in_dirs() {
  local name="$1" dirs="$2" IFS=':' d
  for d in $dirs; do
    [ -n "$d" ] || continue
    if [ -x "$d/$name" ]; then
      printf '%s' "$d/$name"
      return 0
    fi
  done
  return 1
}

ensure_vpn_deps() {
  local missing=() tool brew_bin=""
  for tool in wg-quick wireguard-go bash; do
    if ! _find_tool_in_dirs "$tool" "$VPN_TOOL_SEARCH_DIRS" >/dev/null; then
      missing+=("$tool")
    fi
  done
  if [ "${#missing[@]}" -eq 0 ]; then
    tui_task_done "VPN WireGuard dependencies" "wg-quick, wireguard-go, bash present"
    return 0
  fi
  brew_bin="$(find_brew 2>/dev/null || true)"
  if [ -z "$brew_bin" ]; then
    tui_task_warn "VPN WireGuard dependencies" "missing ${missing[*]} (Homebrew not found)"
    add_manual_action \
      "Install WireGuard CLI dependencies for VPN.app" \
      "brew list wireguard-tools bash" \
      "Install Homebrew, then run: brew install wireguard-tools bash"
    return 0
  fi
  tui_task_start "Installing VPN dependencies (wireguard-tools bash)"
  if "$brew_bin" install wireguard-tools bash >/dev/null 2>&1; then
    tui_task_done "Installing VPN dependencies (wireguard-tools bash)" "installed"
  else
    tui_task_warn "Installing VPN dependencies (wireguard-tools bash)" "brew install failed"
    add_manual_action \
      "Install WireGuard CLI dependencies for VPN.app" \
      "brew list wireguard-tools bash" \
      "Run manually: brew install wireguard-tools bash"
  fi
}

seed_core_config() {
  local src="$REPO_DIR/config/core/config.json"
  local dest_dir="$CONFIG/core"
  local dest="$dest_dir/config.json"
  if [ ! -f "$src" ]; then
    tui_task_warn "Core default config" "template missing: $(pretty "$src")"
    return 0
  fi
  if [ -e "$dest" ] || [ -L "$dest" ]; then
    tui_task_done "Core config" "preserved existing $(pretty "$dest")"
    return 0
  fi
  mkdir -p "$dest_dir" || { tui_task_warn "Core config" "could not create $(pretty "$dest_dir")"; return 0; }
  if cp "$src" "$dest"; then
    tui_task_done "Core config" "seeded $(pretty "$dest")"
  else
    tui_task_warn "Core config" "failed to copy default config"
  fi
}

install_selected_apps() {
  local tok app_name rc build_log="" line="" failed=0
  local build_args=("--$BUILD_CONFIG" "--install")
  if [ -n "$EXPLICIT_SIGN_ID" ]; then
    build_args+=("--sign-identity" "$EXPLICIT_SIGN_ID")
  fi
  build_log="$(mktemp "${TMPDIR:-/tmp}/desktop-apps-build.XXXXXX" 2>/dev/null || true)"
  for tok in "$@"; do
    app_name="$(app_name_for_token "$tok")" || continue
    tui_task_start "Building & installing ${app_name}.app"
    tui_detail "Compiling ${app_name} (${BUILD_CONFIG})..."
    rc=0
    if [ -x "$BUILD_APP_BIN" ]; then
      APPS_INSTALL_DIR="$APPS_INSTALL_DIR" "$BUILD_APP_BIN" "$app_name" "${build_args[@]}" >"${build_log:-/dev/null}" 2>&1 || rc=$?
    else
      APPS_INSTALL_DIR="$APPS_INSTALL_DIR" bash "$BUILD_APP_BIN" "$app_name" "${build_args[@]}" >"${build_log:-/dev/null}" 2>&1 || rc=$?
    fi
    if [ "$rc" -eq 0 ]; then
      tui_task_done "Building & installing ${app_name}.app" "$(pretty "$APPS_INSTALL_DIR/${app_name}.app")"
    else
      failed=1
      if [ -n "$build_log" ] && [ -s "$build_log" ]; then
        warn "${app_name}.app build output (tail):"
        while IFS= read -r line; do
          info "  $line"
        done < <(tail -n 12 "$build_log")
      fi
      tui_task_warn "Building & installing ${app_name}.app" "failed (exit $rc)"
    fi
  done
  [ -n "$build_log" ] && rm -f "$build_log"
  return "$failed"
}

_quit_app_by_bundle_id() {
  local bundle_id="$1" app_name="$2" timeout_secs=5
  command -v osascript >/dev/null 2>&1 || return 0
  local running_count
  running_count="$(osascript -l JavaScript -e '
ObjC.import("AppKit");
function run(argv) {
  return $.NSRunningApplication.runningApplicationsWithBundleIdentifier(argv[0]).count;
}
' -- "$bundle_id" 2>/dev/null || printf '0')"
  [ "${running_count:-0}" -gt 0 ] 2>/dev/null || return 0

  info "Quitting running ${app_name} (${bundle_id})..."
  osascript -l JavaScript -e '
ObjC.import("AppKit");
function run(argv) {
  var apps = $.NSRunningApplication.runningApplicationsWithBundleIdentifier(argv[0]);
  for (var i = 0; i < apps.count; i++) {
    apps.objectAtIndex(i).terminate;
  }
}
' -- "$bundle_id" >/dev/null 2>&1 || true

  local attempts=$((timeout_secs * 5)) i=0
  while [ "$i" -lt "$attempts" ]; do
    running_count="$(osascript -l JavaScript -e '
ObjC.import("AppKit");
function run(argv) {
  return $.NSRunningApplication.runningApplicationsWithBundleIdentifier(argv[0]).count;
}
' -- "$bundle_id" 2>/dev/null || printf '0')"
    [ "${running_count:-0}" -eq 0 ] 2>/dev/null && return 0
    sleep 0.2
    i=$((i + 1))
  done

  osascript -l JavaScript -e '
ObjC.import("AppKit");
function run(argv) {
  var apps = $.NSRunningApplication.runningApplicationsWithBundleIdentifier(argv[0]);
  for (var i = 0; i < apps.count; i++) {
    apps.objectAtIndex(i).forceTerminate;
  }
}
' -- "$bundle_id" >/dev/null 2>&1 || true
  sleep 0.5
}

uninstall_selected_apps() {
  local apps_dir="${APPS_INSTALL_DIR%/}" tok app_name bundle_id app_path core_bin target
  [ -n "$apps_dir" ] || apps_dir="/"

  for tok in "$@"; do
    app_name="$(app_name_for_token "$tok")" || continue
    bundle_id="$(app_bundle_id_for_token "$tok")" || continue
    app_path="$apps_dir/${app_name}.app"

    if [ "$apps_dir" = "/Applications" ] && [ "${APPS_UNINSTALL_SKIP_QUIT:-0}" != "1" ]; then
      _quit_app_by_bundle_id "$bundle_id" "$app_name"
    fi

    if [ "$tok" = "core" ]; then
      core_bin="$app_path/Contents/MacOS/Core"
      if [ -x "$core_bin" ]; then
        if "$core_bin" --restore-shortcuts >/dev/null 2>&1; then
          ok "restored Core-managed macOS shortcuts"
        else
          warn "could not restore Core-managed macOS shortcuts"
        fi
      fi
      if [ -L "$CONFIG/core" ]; then
        target="$(readlink "$CONFIG/core" 2>/dev/null || true)"
        case "$target" in
          "$REPO_DIR"|"$REPO_DIR"/*)
            rm -f "$CONFIG/core" && ok "removed link $(pretty "$CONFIG/core")"
            ;;
          *)
            info "kept non-owned link $(pretty "$CONFIG/core") -> $target"
            ;;
        esac
      fi
    fi

    if [ -e "$app_path" ] || [ -L "$app_path" ]; then
      if rm -rf "$app_path"; then
        ok "removed $(pretty "$app_path")"
      else
        warn "could not remove $(pretty "$app_path")"
      fi
    else
      info "${app_name}.app not installed in $(pretty "$apps_dir")"
    fi
  done
}

pick_apps_plain() {
  local apps_dir="${APPS_INSTALL_DIR:-/Applications}" saved="" tok label marker idx=0
  [ -f "$SAVED_APPS_FILE" ] && saved="$(cat "$SAVED_APPS_FILE" 2>/dev/null || true)"
  if command -v fzf >/dev/null 2>&1 && [ -t 1 ] && (: </dev/tty) 2>/dev/null; then
    local lines="" binds="start:" i=0
    for tok in "${ALL_APP_TOKENS[@]}"; do
      i=$((i + 1))
      label="$(app_label_for_token "$tok")"
      local app_name inst=""
      app_name="$(app_name_for_token "$tok")"
      [ -d "${apps_dir%/}/${app_name}.app" ] && inst=" [installed]"
      lines="${lines}${tok}"$'\t'"${label}${inst}"$'\n'
      if [ -z "$saved" ] || printf '%s\n' "$saved" | grep -qx "$tok"; then
        binds="${binds}pos($i)+toggle+"
      fi
    done
    printf '%s' "$lines" | fzf --multi --no-sort --cycle --layout reverse --height '~100%' \
      --delimiter '\t' --with-nth 2 --prompt '  desktop apps ❯ ' --marker '✓' --pointer '▸' \
      --header $'  space: toggle · ctrl-a: all · return: confirm\n' \
      --bind 'space:toggle+down' --bind 'ctrl-a:select-all' --bind "${binds}first" \
      --bind 'enter:become([ "$FZF_SELECT_COUNT" -gt 0 ] && cat {+f} || true)' \
      | cut -f1
    return 0
  fi

  printf '\nAvailable desktop apps:\n' >&2
  for tok in "${ALL_APP_TOKENS[@]}"; do
    idx=$((idx + 1))
    label="$(app_label_for_token "$tok")"
    marker=""
    [ -d "${apps_dir%/}/$(app_name_for_token "$tok").app" ] && marker=" [installed]"
    printf '  %d) %s (%s)%s\n' "$idx" "$label" "$tok" "$marker" >&2
  done
  printf 'Enter numbers/names separated by spaces or commas (Enter = all): ' >&2
  local answer=""
  IFS= read -r answer </dev/tty || answer=""
  if [ -z "$answer" ]; then
    printf '%s\n' "${ALL_APP_TOKENS[@]}"
    return 0
  fi
  local normalized="" item
  for item in ${answer//,/ }; do
    case "$item" in
      1) normalized="${normalized:+$normalized,}core" ;;
      2) normalized="${normalized:+$normalized,}vpn" ;;
      3) normalized="${normalized:+$normalized,}files" ;;
      4) normalized="${normalized:+$normalized,}editor" ;;
      5) normalized="${normalized:+$normalized,}command-center" ;;
      6) normalized="${normalized:+$normalized,}notes" ;;
      *) normalized="${normalized:+$normalized,}$item" ;;
    esac
  done
  parse_apps_list "$normalized"
}

run_uninstall() {
  tui_init '["Confirm Uninstall","Remove Selected Apps"]' "Uninstall desktop-apps"

  local target_tokens=() raw_list="" tok label=""
  if [ -n "$APPS_ARG" ]; then
    raw_list="$(parse_apps_list "$APPS_ARG")" || die "Invalid --apps list: $APPS_ARG"
    while IFS= read -r tok; do
      [ -n "$tok" ] && target_tokens+=("$tok")
    done <<<"$raw_list"
  else
    for tok in "${ALL_APP_TOKENS[@]}"; do
      target_tokens+=("$tok")
    done
  fi

  local names_display=""
  for tok in "${target_tokens[@]}"; do
    label="$(app_label_for_token "$tok")"
    names_display="${names_display:+$names_display, }$label"
  done

  tui_step 0 "Confirm Uninstall"
  if [ "$YES_FLAG" = 1 ] || [ "$NONINTERACTIVE_FLAG" = 1 ]; then
    tui_task_done "Confirmation" "auto-confirmed"
  elif [ "$TUI_MODE" = 1 ]; then
    local items_json
    items_json="$(python3 -B -c '
import json, sys
apps_dir, names = sys.argv[1], sys.argv[2]
print(json.dumps([
    f"Remove from {apps_dir}: {names}",
    "Restore Core-managed macOS shortcuts if Core.app is removed",
    "Preserve user configs in ~/.config/core/config.json (never deletes real files)",
]))
' "$APPS_INSTALL_DIR" "$names_display")"
    emit "{\"type\":\"request_confirm\",\"id\":\"uninstall-confirm\",\"title\":\"Uninstall desktop-apps?\",\"subtitle\":\"User configs and this repo will NOT be deleted\",\"items\":$items_json,\"confirm_label\":\"Uninstall\",\"cancel_label\":\"Cancel\"}"
    local reply ok_un
    reply="$(tui_reply)" || die "Uninstall cancelled"
    ok_un="$(json_field "$reply" 'print(1 if d.get("confirmed") else 0)')"
    [ "$ok_un" = 1 ] || die "Uninstall cancelled"
    tui_task_done "Confirmation" "confirmed"
  elif [ -r /dev/tty ] && (: </dev/tty) 2>/dev/null; then
    info "Will remove: $names_display from $(pretty "$APPS_INSTALL_DIR")"
    printf '  Proceed? [y/N] ' >/dev/tty
    local ans=""
    IFS= read -r ans </dev/tty || ans=""
    case "$ans" in
      [Yy]*) tui_task_done "Confirmation" "confirmed" ;;
      *) die "Uninstall cancelled" ;;
    esac
  else
    die "Pass --yes (or --non-interactive) to run --uninstall without a TTY"
  fi

  tui_step 1 "Remove Selected Apps"
  uninstall_selected_apps "${target_tokens[@]}"

  if [ -z "$APPS_ARG" ] || [ "${#target_tokens[@]}" -eq "${#ALL_APP_TOKENS[@]}" ]; then
    rm -f "$SAVED_APPS_FILE"
    rmdir "$STATE" 2>/dev/null || true
  elif [ -f "$SAVED_APPS_FILE" ]; then
    local remaining="" saved_tok skip_it
    while IFS= read -r saved_tok; do
      [ -n "$saved_tok" ] || continue
      skip_it=0
      for tok in "${target_tokens[@]}"; do
        [ "$saved_tok" = "$tok" ] && skip_it=1
      done
      [ "$skip_it" = 0 ] && remaining="${remaining}${saved_tok}"$'\n'
    done < "$SAVED_APPS_FILE"
    if [ -n "$remaining" ]; then
      printf '%s' "$remaining" > "$SAVED_APPS_FILE"
    else
      rm -f "$SAVED_APPS_FILE"
      rmdir "$STATE" 2>/dev/null || true
    fi
  fi

  tui_task_done "Cleanup complete"
  tui_finish 1 "Selected desktop apps uninstalled."
  if [ "$TUI_MODE" = 0 ]; then
    printf '\n%s✓ desktop-apps uninstall complete.%s\n' "$B$G" "$N"
  fi
}

run_install() {
  tui_init '["Choose Apps","Prerequisites & Signing","Build & Install Apps","Config & Finish"]' "Native macOS Suite Installer"

  # Stage 1: Choose Apps
  tui_step 0 "Choose Apps"
  local selected_tokens=() raw_selection="" tok
  if [ -n "$APPS_ARG" ]; then
    raw_selection="$(parse_apps_list "$APPS_ARG")" || die "Invalid --apps list: $APPS_ARG"
  elif [ "$TUI_MODE" = 1 ]; then
    local items_json reply cancelled
    items_json="$(build_apps_checklist_json "$SAVED_APPS_FILE" "$APPS_INSTALL_DIR")"
    emit "{\"type\":\"request_checklist\",\"id\":\"desktop-apps\",\"title\":\"Desktop Apps to Install\",\"subtitle\":\"Space toggles · / filters · Enter builds & installs\",\"items\":$items_json}"
    reply="$(tui_reply)" || die "App picker cancelled"
    cancelled="$(json_field "$reply" 'print(1 if d.get("cancelled") else 0)')"
    if [ "$cancelled" = 1 ]; then
      die "Installation cancelled"
    fi
    raw_selection="$(json_field "$reply" 'print("\n".join(d.get("selected", d.get("chosen", []))))')"
    [ -n "$raw_selection" ] || die "No apps selected"
  elif [ "$NONINTERACTIVE_FLAG" = 1 ]; then
    if [ -f "$SAVED_APPS_FILE" ] && [ -s "$SAVED_APPS_FILE" ]; then
      raw_selection="$(cat "$SAVED_APPS_FILE")"
    else
      raw_selection="$(printf '%s\n' "${ALL_APP_TOKENS[@]}")"
    fi
  else
    raw_selection="$(pick_apps_plain)" || die "App selection cancelled"
  fi

  while IFS= read -r tok; do
    [ -n "$tok" ] && selected_tokens+=("$tok")
  done <<<"$raw_selection"
  [ "${#selected_tokens[@]}" -gt 0 ] || die "No apps selected"

  mkdir -p "$STATE"
  printf '%s\n' "${selected_tokens[@]}" > "$SAVED_APPS_FILE"

  local selected_labels=""
  for tok in "${selected_tokens[@]}"; do
    selected_labels="${selected_labels:+$selected_labels, }$(app_label_for_token "$tok")"
  done
  tui_task_done "Selected apps" "$selected_labels"

  # Stage 2: Prerequisites & Signing
  tui_step 1 "Prerequisites & Signing"
  if ! command -v "$SWIFT_BIN" >/dev/null 2>&1 && [ ! -x "$SWIFT_BIN" ]; then
    die "Swift toolchain not found (install Xcode Command Line Tools via xcode-select --install)"
  fi
  tui_task_done "Swift toolchain" "$(command -v "$SWIFT_BIN" 2>/dev/null || printf '%s' "$SWIFT_BIN")"

  local cert_target="${EXPLICIT_SIGN_ID:-$DEFAULT_CERT_NAME}"
  if [ "$MAKE_CERT_FLAG" = 1 ]; then
    if [ "$cert_target" = "-" ]; then
      die "--make-cert cannot be used with ad-hoc signing identity '-'"
    fi
    tui_task_start "Ensuring signing certificate \"$cert_target\""
    if "$BUILD_APP_BIN" --make-cert --sign-identity "$cert_target" >/dev/null 2>&1; then
      tui_task_done "Signing certificate" "$cert_target"
    else
      tui_task_warn "Signing certificate" "could not create \"$cert_target\" (continuing)"
    fi
  elif [ "$cert_target" = "-" ]; then
    tui_task_warn "Code signing" "ad-hoc (-) — TCC permissions reset on rebuild"
  elif identity_exists "$cert_target"; then
    tui_task_done "Signing certificate" "$cert_target"
  else
    tui_task_warn "Signing certificate" "\"$cert_target\" not found (ad-hoc fallback; re-run with --make-cert to persist TCC permissions)"
  fi

  local need_vpn=0 need_core=0
  for tok in "${selected_tokens[@]}"; do
    [ "$tok" = "vpn" ] && need_vpn=1
    [ "$tok" = "core" ] && need_core=1
  done
  if [ "$need_vpn" = 1 ]; then
    ensure_vpn_deps
  else
    tui_task_skip "VPN WireGuard dependencies" "VPN not selected"
  fi

  # Stage 3: Build & Install Apps
  tui_step 2 "Build & Install Apps"
  local build_rc=0
  install_selected_apps "${selected_tokens[@]}" || build_rc=$?

  # Stage 4: Config & Finish
  tui_step 3 "Config & Finish"
  if [ "$need_core" = 1 ]; then
    seed_core_config
    local perm_pane
    perm_pane="$(macos_accessibility_pane)"
    add_manual_action \
      "Enable Core.app $perm_pane (& optional Screen Recording)" \
      "open -a Core" \
      "System Settings -> Privacy & Security -> $perm_pane -> enable Core (required for Hyperkey, window snapping & app launcher)" \
      "System Settings -> Privacy & Security -> Screen Recording -> enable Core (optional, for live Window Switcher previews)"
  else
    tui_task_skip "Core config" "Core not selected"
  fi

  print_plain_manual_actions

  if [ "$build_rc" -ne 0 ]; then
    tui_finish 1 "Finished with build warnings: review the warnings above."
    if [ "$TUI_MODE" = 0 ]; then
      printf '\n%s! Finished with warnings.%s\n' "$B$Y" "$N" >&2
    fi
    exit 1
  fi
  tui_finish 1 "Installed: $selected_labels"
  if [ "$TUI_MODE" = 0 ]; then
    printf '\n%s✓ Installed: %s%s\n' "$B$G" "$selected_labels" "$N"
  fi
}

# Stop here when sourced by fixture tests.
if [ "${DESKTOP_APPS_LIB_ONLY:-0}" = 1 ]; then
  return 0 2>/dev/null || exit 0
fi

[ "$(uname -s)" = "Darwin" ] || die "this installer is for macOS"
[ "$(id -u)" -ne 0 ] || die "run this as yourself, not with sudo"

if [ "$UNINSTALL_FLAG" = 1 ]; then
  run_uninstall
else
  run_install
fi
