#!/usr/bin/env python3
"""Snapshot every charge/power-related SMC key by asking the daemon."""
import socket, sys, re

SOCK = "/var/run/linguine.sock"

def ask(cmd):
    s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
    s.connect(SOCK)
    s.sendall((cmd + "\n").encode())
    buf = b""
    while True:
        chunk = s.recv(4096)
        if not chunk: break
        buf += chunk
    s.close()
    return buf.decode(errors="replace").strip()

keys = [l.strip() for l in open(sys.argv[2]) if l.strip()]
out = {}
for k in keys:
    r = ask(f"read {k}")
    if r.startswith("ok "):
        parts = r.split()
        out[k] = (parts[1], parts[-1] if len(parts) > 3 else "")
with open(sys.argv[1], "w") as f:
    for k in sorted(out):
        f.write(f"{k} {out[k][0]} {out[k][1]}\n")
print(f"{len(out)} keys -> {sys.argv[1]}")
