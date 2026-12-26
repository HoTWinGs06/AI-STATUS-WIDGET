#!/usr/bin/env bash
# Remove the AI Traffic Light widget, plugin, CLI, and managed Hyprland hooks.
set -euo pipefail

usage() {
  cat <<'EOF'
Usage: ./uninstall.sh [--purge] [--no-hypr]

Removes:
  ~/.config/quickshell/ai-traffic-light/
  ~/.config/opencode/plugins/ai-traffic-light-status.js
  ~/.local/bin/ai-traffic-light
  managed ai-traffic-light blocks from ~/.config/hypr/autostart.lua and bindings.lua
  (and stops the widget if it is running)

By default ~/.config/ai-traffic-light/ and ~/.local/state/ai-traffic-light/ are
kept. Pass --purge to delete your settings and saved widget position too.

Options:
  --purge     Also remove config, saved position, and their app directories.
  --no-hypr   Do not edit Hyprland config files or reload Hyprland.
  -h, --help  Show this help.
EOF
}

PURGE=0
NO_HYPR=0
while [ "$#" -gt 0 ]; do
  case "$1" in
    --purge) PURGE=1 ;;
    --no-hypr) NO_HYPR=1 ;;
    -h|--help) usage; exit 0 ;;
    *) echo "uninstall.sh: unknown option: $1" >&2; usage >&2; exit 2 ;;
  esac
  shift
done

HOME_DIR="${HOME:?HOME is not set}"
QS_DIR="$HOME_DIR/.config/quickshell/ai-traffic-light"
PLUGIN_DEST="$HOME_DIR/.config/opencode/plugins/ai-traffic-light-status.js"
BIN_DEST="$HOME_DIR/.local/bin/ai-traffic-light"
APP_CONFIG_DIR="$HOME_DIR/.config/ai-traffic-light"
STATE_DIR="$HOME_DIR/.local/state/ai-traffic-light"
AUTOSTART_LUA="$HOME_DIR/.config/hypr/autostart.lua"
BINDINGS_LUA="$HOME_DIR/.config/hypr/bindings.lua"

if [ -x "$BIN_DEST" ]; then
  echo "Stopping the widget if it is running"
  "$BIN_DEST" quit >/dev/null 2>&1 || true
elif command -v qs >/dev/null 2>&1; then
  qs -c ai-traffic-light ipc call aiTrafficLight quit >/dev/null 2>&1 || true
  sleep 0.4
fi

if [ -d "$QS_DIR" ]; then
  echo "Removing widget from $QS_DIR"
  rm -rf "$QS_DIR"
fi
if [ -f "$PLUGIN_DEST" ]; then
  echo "Removing OpenCode plugin $PLUGIN_DEST"
  rm -f "$PLUGIN_DEST"
fi
if [ -f "$BIN_DEST" ]; then
  echo "Removing CLI $BIN_DEST"
  rm -f "$BIN_DEST"
fi

if [ "$NO_HYPR" -eq 0 ]; then
  for file in "$AUTOSTART_LUA" "$BINDINGS_LUA"; do
    [ -f "$file" ] || continue
    echo "Cleaning Hyprland hooks in $file"
    python3 - "$file" <<'PY'
import os
import re
import stat
import sys
import tempfile
from pathlib import Path

path = Path(sys.argv[1])
start = "-- >>> ai-traffic-light >>>"
end = "-- <<< ai-traffic-light <<<"
pattern = re.compile(rf"^{re.escape(start)}\n.*?^{re.escape(end)}\n?", re.MULTILINE | re.DOTALL)
old = path.read_text(encoding="utf-8")
new, count = pattern.subn("", old)
if count == 0:
    print("  (no managed block found)")
    raise SystemExit(0)
mode = stat.S_IMODE(path.stat().st_mode)
fd, tmp_name = tempfile.mkstemp(prefix=f".{path.name}.", suffix=".tmp", dir=str(path.parent))
try:
    os.fchmod(fd, mode)
    with os.fdopen(fd, "w", encoding="utf-8") as handle:
        handle.write(new)
    os.replace(tmp_name, path)
except BaseException:
    try:
        os.unlink(tmp_name)
    except OSError:
        pass
    raise
print(f"  (removed {count} managed block{'s' if count != 1 else ''})")
PY
  done

  if command -v hyprctl >/dev/null 2>&1 && [ -n "${HYPRLAND_INSTANCE_SIGNATURE:-}" ]; then
    if hyprctl reload >/dev/null 2>&1; then
      echo "Reloaded Hyprland configuration."
    else
      echo "Warning: hyprctl reload failed; reload Hyprland manually to remove the shortcut and autostart entry." >&2
    fi
  fi
fi

if [ "$PURGE" -eq 1 ]; then
  rm -rf "$APP_CONFIG_DIR" "$STATE_DIR"
  echo "Removed settings and saved position."
else
  if [ -d "$APP_CONFIG_DIR" ] || [ -d "$STATE_DIR" ]; then
    echo "Kept settings and saved position (use --purge to remove them):"
    [ -d "$APP_CONFIG_DIR" ] && echo "  $APP_CONFIG_DIR"
    [ -d "$STATE_DIR" ] && echo "  $STATE_DIR"
  fi
fi

echo "AI Traffic Light uninstalled. Restart OpenCode to unload the plugin if it is still running."
