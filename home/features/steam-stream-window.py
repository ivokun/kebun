#!/usr/bin/env python3
"""Move a Steam Remote Play client window to workspace 10 without switching.

When this host is the Steam Remote Play client, Steam launches its
`streaming_client` window fullscreen and steals the active workspace. Keep the
ume workspace focused by moving that window silently to workspace 10; switch
to workspace 10 when you want to play.
"""

import json
import os
import socket
import subprocess
import time

TARGET_WORKSPACE = "10"
moved = set()


def hyprctl(*args):
    try:
        return subprocess.check_output(
            ["hyprctl", *args], stderr=subprocess.DEVNULL, text=True
        )
    except Exception:
        return ""


def is_streaming_client(pid):
    if not pid:
        return False
    try:
        exe = os.path.realpath(f"/proc/{pid}/exe")
        if os.path.basename(exe) == "streaming_client":
            return True
        with open(f"/proc/{pid}/cmdline", "rb") as f:
            return b"streaming_client" in f.read()
    except OSError:
        return False


def move_stream_windows():
    try:
        clients = json.loads(hyprctl("clients", "-j") or "[]")
    except Exception:
        return
    for client in clients:
        if not client.get("mapped", True):
            continue
        if not is_streaming_client(client.get("pid")):
            continue
        address = client.get("address")
        if not address or address in moved:
            continue
        workspace = client.get("workspace", {}).get("id")
        if str(workspace) == TARGET_WORKSPACE:
            moved.add(address)
            continue
        hyprctl("dispatch", "movetoworkspacesilent", f"{TARGET_WORKSPACE},address:{address}")
        moved.add(address)


def main():
    signature = os.environ.get("HYPRLAND_INSTANCE_SIGNATURE")
    runtime_dir = os.environ.get("XDG_RUNTIME_DIR")
    if not signature or not runtime_dir:
        return

    socket_path = os.path.join(runtime_dir, "hypr", signature, ".socket2.sock")
    for _ in range(100):
        if os.path.exists(socket_path):
            break
        time.sleep(0.2)
    if not os.path.exists(socket_path):
        return

    move_stream_windows()

    sock = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
    sock.connect(socket_path)
    buffer = b""
    while True:
        data = sock.recv(4096)
        if not data:
            break
        buffer += data
        while b"\n" in buffer:
            line, buffer = buffer.split(b"\n", 1)
            event = line.split(b">>", 1)[0]
            if event in (b"openwindow", b"windowtitle"):
                time.sleep(0.1)
                move_stream_windows()


if __name__ == "__main__":
    main()
