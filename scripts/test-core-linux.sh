#!/usr/bin/env bash
# Builds and tests the FocusVaultCore package on Linux.
# Uses system libsqlite3-dev if present; otherwise unpacks the .deb into ~/.cache (no sudo needed).
set -euo pipefail
cd "$(dirname "$0")/../Packages/FocusVaultCore"
[ -f "$HOME/.local/share/swiftly/env.sh" ] && source "$HOME/.local/share/swiftly/env.sh"
EXTRA=()
if [ ! -f /usr/include/sqlite3.h ]; then
  DEPS="$HOME/.cache/focusvault-sqlite"
  if [ ! -f "$DEPS/usr/include/sqlite3.h" ]; then
    TMP=$(mktemp -d); (cd "$TMP" && apt-get download libsqlite3-dev >/dev/null && dpkg -x libsqlite3-dev_*.deb "$DEPS")
    ln -sf "/usr/lib/$(uname -m)-linux-gnu/libsqlite3.so.0" "$DEPS/usr/lib/$(uname -m)-linux-gnu/libsqlite3.so"
    rm -rf "$TMP"
  fi
  EXTRA=(-Xcc -I"$DEPS/usr/include" -Xlinker -L"$DEPS/usr/lib/$(uname -m)-linux-gnu")
fi
swift test "${EXTRA[@]}" "$@"
