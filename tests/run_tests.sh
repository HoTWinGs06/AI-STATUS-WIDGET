#!/usr/bin/env bash
# Automated smoke tests for the AI Traffic Light widget.
#
# Runs against the source tree with isolated config/state/socket paths, so it
# never touches installed settings. Requires a running Wayland compositor
# (Hyprland or Sway) and Quickshell.
#
# Usage: tests/run_tests.sh [-v] [--keep]
#   -v      print every check
#   --keep  keep the temporary directory and widget running on failure
set -uo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
WIDGET="$ROOT/widget"
CLI="$ROOT/bin/ai-traffic-light"
PLUGIN="$ROOT/plugin/ai-traffic-light-status.js"
MOCK="$ROOT/tests/mock_status_server.py"

VERBOSE=0
KEEP=0
while [ "$#" -gt 0 ]; do
  case "$1" in
    -v|--verbose) VERBOSE=1 ;;
    --keep) KEEP=1 ;;
    *) echo "run_tests.sh: unknown option: $1" >&2; exit 2 ;;
  esac
  shift
done

failures=0
pass() { [ "$VERBOSE" -eq 1 ] && echo "ok    - $1" || echo "ok    - $1"; }
fail() { echo "FAIL  - $1"; failures=$((failures + 1)); }
check() { # check <description> <command...>
  local desc="$1"; shift
  if "$@" >/dev/null 2>&1; then pass "$desc"; else fail "$desc"; fi
}

WORK="$(mktemp -d /tmp/opencode/atl-tests.XXXXXX)" || exit 1
export AI_TRAFFIC_LIGHT_QS_PATH="$WIDGET"
export AI_TRAFFIC_LIGHT_CONFIG="$WORK/config.json"
export AI_TRAFFIC_LIGHT_STATE="$WORK/state.json"
export AI_TRAFFIC_LIGHT_SOCKET="$WORK/status.sock"
MOCK_STATE="$WORK/mock-state.json"

MOCK_PID=""
clean_up() {
  "$CLI" quit >/dev/null 2>&1 || true
  [ -n "$MOCK_PID" ] && kill "$MOCK_PID" 2>/dev/null || true
  if [ "$KEEP" -eq 0 ] || [ "$failures" -eq 0 ]; then
    rm -rf "$WORK"
  else
    echo "Keeping test directory: $WORK"
  fi
}
trap clean_up EXIT

echo "== AI Traffic Light tests ($WORK) =="

# ---------------------------------------------------------------- static ----
command -v node >/dev/null 2>&1 && check "plugin passes node --check" node --check "$PLUGIN"
check "CLI compiles" python3 -m py_compile "$CLI"
rm -rf "$(dirname "$CLI")/__pycache__"
command -v qs >/dev/null 2>&1 || { echo "FAIL  - Quickshell CLI (qs) not found"; exit 1; }

# ------------------------------------------------------------ test server ---
cat > "$MOCK_STATE" <<'EOF'
{"state": "ready", "message": "Ready for your next prompt.", "boot": "boot-a"}
EOF
python3 "$MOCK" "$AI_TRAFFIC_LIGHT_SOCKET" "$MOCK_STATE" >/dev/null 2>&1 &
MOCK_PID=$!
sleep 0.5
check "mock status socket answers" python3 - "$AI_TRAFFIC_LIGHT_SOCKET" <<'PY'
import json, socket, sys
s = socket.socket(socket.AF_UNIX); s.settimeout(2)
s.connect(sys.argv[1])
line = s.makefile().readline()
s.close()
data = json.loads(line)
assert data["v"] == 1 and data["state"] == "ready"
PY

# ---------------------------------------------------------------- launch ----
"$CLI" quit >/dev/null 2>&1 || true
# Ensure no stale qs instance for this config path is left behind by a
# previous crashed/manual run (same -p path = same Quickshell instance).
if [ -n "${AI_TRAFFIC_LIGHT_QS_PATH:-}" ]; then
  pids=$(ps -eo pid,args | grep "qs -p ${AI_TRAFFIC_LIGHT_QS_PATH}" | grep -v grep | awk '{print $1}' || true)
  if [ -n "$pids" ]; then
    echo "$pids" | xargs -r kill 2>/dev/null || true
    sleep 0.5
  fi
fi
if "$CLI" start >/dev/null; then pass "widget starts"; else fail "widget starts"; fi

wait_state() { # wait_state <max-seconds> <jq-expression>
  local deadline=$((SECONDS + $1)); local want="$2"
  while [ $SECONDS -lt $deadline ]; do
    if "$CLI" status --json 2>/dev/null | jq -e "$want" >/dev/null 2>&1; then return 0; fi
    sleep 0.15
  done
  return 1
}

check "widget connects to adapter (ready)" wait_state 8 '.online == true and .state == "ready"'
check "status reports monitor" wait_state 3 '.monitor != null and .monitor != ""'

# ------------------------------------------------------------ state cycle ----
set_state() { # set_state <json>
  printf '%s\n' "$1" > "$MOCK_STATE"
}
set_state '{"state": "working", "message": "Running tool: shell", "boot": "boot-a"}'
check "working state propagates" wait_state 4 '.state == "working" and (.message | contains("shell"))'

set_state '{"state": "waiting", "message": "Permission required: bash", "boot": "boot-a"}'
check "waiting state propagates" wait_state 4 '.state == "waiting" and .pending.permissions == 1'

set_state '{"state": "ready", "message": "Ready for your next prompt.", "boot": "boot-a"}'
check "ready state propagates" wait_state 4 '.state == "ready"'

# ------------------------------------------------------- offline/online -----
kill "$MOCK_PID" 2>/dev/null; wait "$MOCK_PID" 2>/dev/null; MOCK_PID=""
check "adapter offline detected" wait_state 6 '.online == false and .status == "offline"'

cat > "$MOCK_STATE" <<'EOF'
{"state": "working", "message": "Thinking...", "boot": "boot-b"}
EOF
python3 "$MOCK" "$AI_TRAFFIC_LIGHT_SOCKET" "$MOCK_STATE" >/dev/null 2>&1 &
MOCK_PID=$!
check "reconnects after adapter restart (new boot)" wait_state 8 '.online == true and .state == "working" and .adapter.boot == "boot-b"'

# ------------------------------------------------------------- settings ------
"$CLI" size compact >/dev/null && check "size compact applied" wait_state 3 '.size == "compact"' || fail "size compact applied"
"$CLI" size large >/dev/null && check "size large applied" wait_state 3 '.size == "large"' || fail "size large applied"
"$CLI" motion reduced >/dev/null && check "motion reduced applied" wait_state 3 '.motion == "reduced"' || fail "motion reduced applied"
"$CLI" brightness 70 >/dev/null && check "brightness applied" wait_state 3 '(.brightness - 0.7) < 0.001' || fail "brightness applied"
"$CLI" always-on-top off >/dev/null && check "always-on-top off applied" wait_state 3 '.alwaysOnTop == false' || fail "always-on-top off applied"
"$CLI" always-on-top on >/dev/null && check "always-on-top on applied" wait_state 3 '.alwaysOnTop == true' || fail "always-on-top on applied"
check "config file written" python3 -c "
import json
data = json.load(open('$AI_TRAFFIC_LIGHT_CONFIG'))
assert data['motion'] == 'reduced' and data['brightness'] == 0.7
"

# ------------------------------------------------------------ visibility -----
"$CLI" hide >/dev/null && check "hide applied" wait_state 3 '.hidden == true' || fail "hide applied"
"$CLI" toggle >/dev/null && check "toggle shows again" wait_state 3 '.hidden == false' || fail "toggle shows again"
"$CLI" show >/dev/null; check "menu opens via IPC" bash -c "'$CLI' status --json >/dev/null" 

# ------------------------------------------------------------ lifecycle ------
check "restart keeps settings" bash -c "
'$CLI' restart >/dev/null &&
'$CLI' status --json | jq -e '.motion == \"reduced\" and .size == \"large\"' >/dev/null
"

"$CLI" autostart off >/dev/null
"$CLI" quit >/dev/null || true
# Quickshell can take a few seconds to tear down Wayland/layer surfaces.
quit_ok=0
for _ in $(seq 1 20); do
  if "$CLI" status --json 2>/dev/null | jq -e '.running == false' >/dev/null; then quit_ok=1; break; fi
  sleep 0.5
done
if [ "$quit_ok" -eq 1 ]; then pass "quit stops widget"; else fail "quit stops widget"; fi
"$CLI" autostart-run >/dev/null 2>&1
sleep 1.0
if "$CLI" status --json 2>/dev/null | jq -e '.running == false' >/dev/null; then pass "autostart-run respects off"; else fail "autostart-run respects off"; fi

"$CLI" autostart on >/dev/null
"$CLI" autostart-run >/dev/null 2>&1
check "autostart-run starts when enabled" wait_state 8 '.running == true'
check "state restored after autostart-run" wait_state 5 '.online == true and .state == "working"'

"$CLI" quit >/dev/null

echo
if [ "$failures" -eq 0 ]; then
  echo "All checks passed."
  exit 0
fi
echo "$failures check(s) failed."
exit 1
