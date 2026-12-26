#!/usr/bin/env python3
"""Mock of the ai-traffic-light-status OpenCode plugin socket, for tests.

Serves newline-delimited JSON snapshots on a Unix socket, exactly like the
real plugin, and re-broadcasts whenever the JSON state file changes.

Usage: mock_status_server.py <socket-path> <state.json>

State file fields: state, message, boot, appVersion, sessions, pending.
"""
import json
import os
import socket
import sys
import threading
import time

sock_path = sys.argv[1]
state_path = sys.argv[2]

try:
    os.unlink(sock_path)
except FileNotFoundError:
    pass
os.makedirs(os.path.dirname(sock_path) or ".", exist_ok=True)

server = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
server.bind(sock_path)
server.listen(16)
os.chmod(sock_path, 0o600)

clients = []
lock = threading.Lock()
seq = 0


def read_spec():
    try:
        with open(state_path, "r", encoding="utf-8") as handle:
            return json.load(handle)
    except Exception:
        return {"state": "ready", "message": "Ready for your next prompt."}


spec = read_spec()
last_raw = json.dumps(spec, sort_keys=True)


def snapshot():
    global seq
    seq += 1
    state = spec.get("state", "ready")
    sessions = spec.get("sessions")
    if sessions is None:
        if state == "working":
            sessions = {"total": 1, "working": 1, "waiting": 0}
        elif state == "waiting":
            sessions = {"total": 1, "working": 0, "waiting": 1}
        else:
            sessions = {"total": 0, "working": 0, "waiting": 0}
    pending = spec.get("pending")
    if pending is None:
        pending = {"permissions": 1 if state == "waiting" else 0, "forms": 0}
    return (
        json.dumps(
            {
                "v": 1,
                "type": "snapshot",
                "boot": spec.get("boot", "mock"),
                "seq": seq,
                "ts": int(time.time() * 1000),
                "state": state,
                "message": spec.get("message", "Ready for your next prompt."),
                "sessions": sessions,
                "pending": pending,
                "appVersion": spec.get("appVersion", "0.0.0"),
                "pluginVersion": "test",
            }
        )
        + "\n"
    )


def watch():
    global spec, last_raw
    while True:
        current = read_spec()
        raw = json.dumps(current, sort_keys=True)
        if raw != last_raw:
            last_raw = raw
            spec = current
            data = snapshot().encode()
            with lock:
                for client in list(clients):
                    try:
                        client.sendall(data)
                    except OSError:
                        try:
                            clients.remove(client)
                        except ValueError:
                            pass
        time.sleep(0.05)


threading.Thread(target=watch, daemon=True).start()

while True:
    conn, _ = server.accept()
    with lock:
        clients.append(conn)
        try:
            conn.sendall(snapshot().encode())
        except OSError:
            try:
                clients.remove(conn)
            except ValueError:
                pass
