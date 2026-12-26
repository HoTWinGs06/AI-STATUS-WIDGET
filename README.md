# AI Traffic Light

A small standalone floating traffic-light widget for Hyprland (Omarchy) that shows the real state of OpenCode:

- **Red** – working / thinking / tool use in progress
- **Yellow** – waiting for permission or user input
- **Green** – ready / idle (green completion bloom when work finishes)

It is a standalone Quickshell config (not a replacement for the Omarchy shell) and reads state from a tiny local OpenCode plugin over a Unix socket.

## What is installed

- `~/.config/quickshell/ai-traffic-light/` – widget (QML + assets)
- `~/.config/opencode/plugins/ai-traffic-light-status.js` – OpenCode status plugin
- `~/.local/bin/ai-traffic-light` – CLI/controller
- `~/.config/ai-traffic-light/config.json` – settings (created if missing)
- `~/.local/state/ai-traffic-light/state.json` – saved per-monitor position
- managed blocks in `~/.config/hypr/autostart.lua` and `~/.config/hypr/bindings.lua` (backed up as `*.bak.ai-traffic-light` on first edit)

## Install

Clone the repo and run the installer from inside the repo directory:

```bash
git clone https://github.com/HoTWinGs06/AI-STATUS-WIDGET.git
cd AI-STATUS-WIDGET
./install.sh
```

Useful options:

```bash
./install.sh --no-start   # install files/config/hooks but don't launch now
./install.sh --no-hypr    # don't touch Hyprland lua files / don't hyprctl reload
```

After install, restart OpenCode once so it loads the new plugin. The widget itself can be started with:

```bash
ai-traffic-light start
```

> The installer copies files into your user config (`~/.config/...`, `~/.local/...`), so it works no matter where you cloned the repo.

## Uninstall

Run the uninstaller from inside the cloned repo directory:

```bash
./uninstall.sh          # keeps settings + saved position
./uninstall.sh --purge  # also removes ~/.config/ai-traffic-light and ~/.local/state/ai-traffic-light
```

## Usage / CLI

```bash
ai-traffic-light                 # start (default)
ai-traffic-light start
ai-traffic-light toggle          # show/hide (starts if not running)
ai-traffic-light show
ai-traffic-light hide
ai-traffic-light status
ai-traffic-light status --json
ai-traffic-light restart
ai-traffic-light quit

ai-traffic-light size compact|large
ai-traffic-light motion full|reduced|off
ai-traffic-light brightness 80%   # or 0.8 (clamped to 50%..100%)
ai-traffic-light always-on-top on|off|status
ai-traffic-light autostart on|off|status
```

Hyprland shortcut (installed by `install.sh`): **`SUPER + ALT + T`** toggles show/hide.

## Widget behavior

- **Monitor:** `eDP-1` only (falls back to the available screen if names differ).
- **Position:** drag the housing; position is saved per monitor in `~/.local/state/ai-traffic-light/state.json`.
- **Tooltip:** hover to see status + OpenCode/plugin version + message + session/pending counts.
- **Right-click menu:** size, motion, brightness, always-on-top, start-at-login, hide, quit.
- **Always on top:** when enabled the widget uses a Wayland layer-shell *overlay* layer; when disabled it uses *bottom* (desktop) layer. (Compositors/lock screens can still impose their own rules.)
- **Motion:** `full` = animated pulses/bloom/crossfades, `reduced` = no pulse loops/bloom (state crossfade only), `off` = instant.
- **Offline:** if the OpenCode plugin socket is unavailable the light goes dim green and the tooltip shows `OpenCode adapter offline — reconnecting…`. It reconnects automatically.

## How state detection works

`~/.config/opencode/plugins/ai-traffic-light-status.js` is an OpenCode v2 plugin. It subscribes to OpenCode events (`session.status`, `permission.*`, `question.*`, `session.idle`, etc.), tracks busy/waiting sessions, and publishes a small JSON snapshot over:

- `$XDG_RUNTIME_DIR/ai-traffic-light/status.sock` (or `$AI_TRAFFIC_LIGHT_SOCKET`)

The widget connects to that socket and renders the latest snapshot. No fake state transitions are generated; if the adapter is down, the widget shows the offline state.

## Files / development

Source of truth is this repository:

```text
.
├── plugin/ai-traffic-light-status.js   # OpenCode plugin
├── widget/shell.qml                    # Quickshell widget
├── widget/assets/                      # generated PNG/SVG assets
├── tools/generate_assets.py            # regenerates assets
├── bin/ai-traffic-light                # CLI
├── install.sh / uninstall.sh
└── tests/run_tests.sh                  # automated smoke tests (needs a Wayland session)
```

Regenerate assets (from the repo root):

```bash
python3 tools/generate_assets.py
```

Run the widget directly from source (no install, from the repo root):

```bash
AI_TRAFFIC_LIGHT_CONFIG=/tmp/atl-config.json \
AI_TRAFFIC_LIGHT_STATE=/tmp/atl-state.json \
AI_TRAFFIC_LIGHT_SOCKET=${XDG_RUNTIME_DIR:-/run/user/$(id -u)}/ai-traffic-light/status.sock \
qs -p ./widget
```

## Notes / limitations

- Targeted for Omarchy/Hyprland on `eDP-1` (single-laptop setup). Other monitors are ignored by design.
- Real pointer/drag/visual confirmation on the live Hyprland desktop depends on an unlocked interactive session; automated smoke tests run against headless Sway.
- The plugin seeds active permission/question requests from OpenCode on startup; “working” is driven by live session status events (so after an OpenCode restart, the light becomes accurate as new events arrive).
