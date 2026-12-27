#!/usr/bin/env bash
# Run syntax checks and sandboxed tests for desktop-apps.
# Pass --swift-tests to also run `swift test` across all 6 Swift packages.
set -euo pipefail

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
RUN_SWIFT_TESTS=0
if [ "${1:-}" = "--swift-tests" ]; then
  RUN_SWIFT_TESTS=1
fi

echo "==> bash -n"
bash -n \
  "$REPO/install.sh" \
  "$REPO/build-app.sh" \
  "$REPO/tests/run-all.sh" \
  "$REPO/tests/install.test.sh"

echo "==> python3 -m py_compile"
PYCACHE_TMP="$(mktemp -d)"
trap 'rm -rf "$PYCACHE_TMP"' EXIT
python3 -B - "$PYCACHE_TMP" "$REPO/bin/install-tui.py" <<'PY'
import os, py_compile, sys
tmp = sys.argv[1]
for src in sys.argv[2:]:
    cfile = os.path.join(tmp, os.path.basename(src) + "c")
    py_compile.compile(src, cfile=cfile, doraise=True)
PY

echo "==> swiftc -parse"
if command -v swiftc >/dev/null 2>&1; then
  for sf in "$REPO/Core/scripts/generate-icon.swift" \
            "$REPO/VPN/scripts/generate-icon.swift" \
            "$REPO/Files/scripts/generate-icon.swift" \
            "$REPO/Editor/scripts/generate-icon.swift" \
            "$REPO/CommandCenter/scripts/generate-icon.swift" \
            "$REPO/Notes/scripts/generate-icon.swift"; do
    swiftc -parse "$sf"
  done
else
  echo "    (swiftc not installed; skipped)"
fi

echo "==> shell test: install.test.sh"
bash "$REPO/tests/install.test.sh"

if [ "$RUN_SWIFT_TESTS" = 1 ]; then
  for pkg in DotfilesUI Core VPN Files Editor CommandCenter Notes; do
    echo "==> swift test: $pkg"
    (cd "$REPO/$pkg" && swift test)
  done
fi

echo ""
echo "All desktop-apps checks and tests passed."
