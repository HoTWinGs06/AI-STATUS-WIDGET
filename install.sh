#!/usr/bin/env bash
# Install the AI Traffic Light widget, OpenCode plugin, CLI, and desktop hooks.
set -euo pipefail

usage() {
  cat <<'EOF'
Usage: ./install.sh [--no-hypr] [--no-start]

Installs:
  ~/.config/quickshell/ai-traffic-light/   widget QML and generated artwork
  ~/.config/opencode/plugins/ai-traffic-light-status.js
  ~/.local/bin/ai-traffic-light            control CLI
  ~/.config/ai-traffic-light/config.json   created with defaults if missing
  ~/.local/state/ai-traffic-light/state.json
  managed blocks in ~/.config/hypr/autostart.lua and bindings.lua

Options:
  --no-hypr   Do not edit Hyprland config files or reload Hyprland.
  --no-start  Do not start/restart the widget at the end of installation.
  -h, --help  Show this help.

Uninstall with ./uninstall.sh (add --purge to remove config and saved position).
EOF
}

NO_HYPR=0
NO_START=0
while [ "$#" -gt 0 ]; do
  case "$1" in
    --no-hypr) NO_HYPR=1 ;;
    --no-start) NO_START=1 ;;
    -h|--help) usage; exit 0 ;;
    *) echo "install.sh: unknown option: $1" >&2; usage >&2; exit 2 ;;
  esac
  shift
done

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
HOME_DIR="${HOME:?HOME is not set}"
QS_DIR="$HOME_DIR/.config/quickshell/ai-traffic-light"
PLUGIN_DIR="$HOME_DIR/.config/opencode/plugins"
PLUGIN_DEST="$PLUGIN_DIR/ai-traffic-light-status.js"
BIN_DIR="$HOME_DIR/.local/bin"
BIN_DEST="$BIN_DIR/ai-traffic-light"
APP_CONFIG_DIR="$HOME_DIR/.config/ai-traffic-light"
CONFIG_FILE="$APP_CONFIG_DIR/config.json"
STATE_DIR="$HOME_DIR/.local/state/ai-traffic-light"
STATE_FILE="$STATE_DIR/state.json"
AUTOSTART_LUA="$HOME_DIR/.config/hypr/autostart.lua"
BINDINGS_LUA="$HOME_DIR/.config/hypr/bindings.lua"

command -v python3 >/dev/null 2>&1 || { echo "install.sh: python3 is required" >&2; exit 1; }
[ -f "$ROOT/widget/shell.qml" ] || { echo "install.sh: widget/shell.qml not found next to installer" >&2; exit 1; }
[ -d "$ROOT/widget/assets" ] || { echo "install.sh: widget/assets not found next to installer" >&2; exit 1; }
[ -f "$ROOT/plugin/ai-traffic-light-status.js" ] || { echo "install.sh: plugin not found next to installer" >&2; exit 1; }
[ -f "$ROOT/bin/ai-traffic-light" ] || { echo "install.sh: CLI not found next to installer" >&2; exit 1; }

if command -v node >/dev/null 2>&1; then
  node --check "$ROOT/plugin/ai-traffic-light-status.js"
fi

echo "Installing widget to $QS_DIR"
rm -rf "$QS_DIR"
install -d "$QS_DIR"
install -m 0644 "$ROOT/widget/shell.qml" "$QS_DIR/shell.qml"
cp -a "$ROOT/widget/assets" "$QS_DIR/assets"

echo "Installing OpenCode plugin to $PLUGIN_DEST"
install -d "$PLUGIN_DIR"
if [ -f "$PLUGIN_DEST" ] && ! cmp -s "$ROOT/plugin/ai-traffic-light-status.js" "$PLUGIN_DEST"; then
  cp -p "$PLUGIN_DEST" "$PLUGIN_DEST.bak.ai-traffic-light"
fi
install -m 0644 "$ROOT/plugin/ai-traffic-light-status.js" "$PLUGIN_DEST"

echo "Installing CLI to $BIN_DEST"
install -d "$BIN_DIR"
install -m 0755 "$ROOT/bin/ai-traffic-light" "$BIN_DEST"

install -d "$APP_CONFIG_DIR" "$STATE_DIR"
if [ ! -f "$CONFIG_FILE" ]; then
  cat > "$CONFIG_FILE" <<'EOF'
{
  "size": "large",
  "motion": "full",
  "brightness": 1.0,
  "alwaysOnTop": true,
  "autostart": true
}
EOF
  echo "Created default settings at $CONFIG_FILE"
fi
if [ ! -f "$STATE_FILE" ]; then
  cat > "$STATE_FILE" <<'EOF'
{
  "version": 1,
  "monitors": {}
}
EOF
fi

if [ "$NO_HYPR" -eq 0 ]; then
  echo "Updating Hyprland autostart and keybinding"
  python3 - "$AUTOSTART_LUA" 'o.launch_on_start("ai-traffic-light autostart-run")' <<'PY'
import os
import re
import shutil
import stat
import sys
import tempfile
from pathlib import Path

path = Path(sys.argv[1])
statement = sys.argv[2]
start = "-- >>> ai-traffic-light >>>"
end = "-- <<< ai-traffic-light <<<"
block = f"{start}\n{statement}\n{end}\n"
pattern = re.compile(rf"^{re.escape(start)}\n.*?^{re.escape(end)}\n?", re.MULTILINE | re.DOTALL)
existed = path.exists()
old = path.read_text(encoding="utf-8") if existed else ""
match = pattern.search(old)
if match:
    if match.group(0) == block:
        print(f"  {path} (already up to date)")
        raise SystemExit(0)
    new = old[:match.start()] + block + old[match.end():]
else:
    if not old:
        new = block
    elif old.endswith("\n"):
        new = old + block
    else:
        new = old + "\n" + block
backup = Path(str(path) + ".bak.ai-traffic-light")
if existed and not backup.exists():
    shutil.copy2(path, backup)
path.parent.mkdir(parents=True, exist_ok=True)
mode = stat.S_IMODE(path.stat().st_mode) if existed else 0o644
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
print(f"  {path} (updated; backup: {backup.name if existed else 'none (new file)'})")
PY
  python3 - "$BINDINGS_LUA" 'o.bind("SUPER + ALT + T", "Toggle AI Traffic Light", "ai-traffic-light toggle")' <<'PY'
import os
import re
import shutil
import stat
import sys
import tempfile
from pathlib import Path

path = Path(sys.argv[1])
statement = sys.argv[2]
start = "-- >>> ai-traffic-light >>>"
end = "-- <<< ai-traffic-light <<<"
block = f"{start}\n{statement}\n{end}\n"
pattern = re.compile(rf"^{re.escape(start)}\n.*?^{re.escape(end)}\n?", re.MULTILINE | re.DOTALL)
existed = path.exists()
old = path.read_text(encoding="utf-8") if existed else ""
match = pattern.search(old)
if match:
    if match.group(0) == block:
        print(f"  {path} (already up to date)")
        raise SystemExit(0)
    new = old[:match.start()] + block + old[match.end():]
else:
    if not old:
        new = block
    elif old.endswith("\n"):
        new = old + block
    else:
        new = old + "\n" + block
backup = Path(str(path) + ".bak.ai-traffic-light")
if existed and not backup.exists():
    shutil.copy2(path, backup)
path.parent.mkdir(parents=True, exist_ok=True)
mode = stat.S_IMODE(path.stat().st_mode) if existed else 0o644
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
print(f"  {path} (updated; backup: {backup.name if existed else 'none (new file)'})")
PY

  if command -v hyprctl >/dev/null 2>&1 && [ -n "${HYPRLAND_INSTANCE_SIGNATURE:-}" ]; then
    if hyprctl reload >/dev/null 2>&1; then
      echo "Reloaded Hyprland configuration."
    else
      echo "Warning: hyprctl reload failed; reload Hyprland manually to activate the autostart entry and shortcut." >&2
    fi
  fi
fi

if [ "$NO_START" -eq 0 ]; then
  if [ -n "${HYPRLAND_INSTANCE_SIGNATURE:-}" ] || [ -n "${WAYLAND_DISPLAY:-}" ]; then
    if "$BIN_DEST" restart; then
      :
    else
      echo "Warning: the widget could not be started now. Run 'ai-traffic-light start' after logging in to Hyprland." >&2
    fi
  else
    echo "No graphical Wayland session detected; skipped starting the widget."
  fi
fi

cat <<EOF

AI Traffic Light installed.
  Widget:   $QS_DIR/shell.qml
  Plugin:   $PLUGIN_DEST
  CLI:      $BIN_DEST
  Settings: $CONFIG_FILE
  Shortcut: SUPER + ALT + T toggles the widget (after Hyprland reload / next login)

Restart OpenCode if it was already running so the updated plugin is loaded.
Run '$BIN_DEST status' or '$BIN_DEST --help' to check and control the widget.
EOF
