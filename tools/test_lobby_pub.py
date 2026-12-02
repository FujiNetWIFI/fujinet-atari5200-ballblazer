#!/usr/bin/env python3
"""test_lobby_pub.py -- the relay's FujiNet Lobby registration, against a
mock Lobby.

Stands up a stdlib HTTP server in place of the Lobby, starts server/c/bb-relay
pointed at it (keepalive shortened), and asserts the wire contract the real
Lobby and the 5200 Lobby client depend on:

  0. that entry within the Lobby's limits (game 2-16 characters, URLs 64);
  1. a registration POST on startup carrying this game's production entry --
     appkey 43 (0x2B), serverurl TCP://fujinet.online:9802/, platform
     "atari5200" (the 5200 Lobby client's filter), the TNFS image URL,
     maxplayers 2 -- byte-identical to json.dumps of the reference payload;
  2. an unprompted keepalive re-POST within the keepalive interval (the Lobby
     orders entries by their last ping);
  3. a final status:"offline" POST when the relay gets SIGTERM (systemd's
     stop).

Run from anywhere; build the relay first (make relay).
"""
import json
import signal
import socket
import subprocess
import sys
import threading
import time
from http.server import BaseHTTPRequestHandler, HTTPServer
from pathlib import Path

REPO = Path(__file__).resolve().parent.parent
RELAY = REPO / "server" / "c" / "bb-relay"
EXPECT = {
    "game": "Ballblazer", "appkey": 43,
    "server": "Ballblazer Netplay", "region": "us",
    "serverurl": "TCP://fujinet.online:9802/", "status": "online",
    "maxplayers": 2, "curplayers": 0,
    "clients": [{"platform": "atari5200",
                 "url": "TNFS://apps.irata.online/ATARI-5200/FUJINET/Ballblazer.a52"}],
}

posts, bodies = [], []
lock = threading.Lock()


class MockLobby(BaseHTTPRequestHandler):
    def do_POST(self):
        body = self.rfile.read(int(self.headers["Content-Length"]))
        with lock:
            bodies.append(body)
            posts.append(json.loads(body))
        self.send_response(201)
        self.send_header("Content-Type", "application/json")
        self.end_headers()
        self.wfile.write(b'{"success": true}')

    def log_message(self, *a):
        pass


def wait_for(cond, timeout, what):
    deadline = time.monotonic() + timeout
    while time.monotonic() < deadline:
        with lock:
            if cond():
                return
        time.sleep(0.05)
    sys.exit("lobby: FAIL -- timed out waiting for %s; posts: %s" % (what, posts))


def free_port():
    s = socket.socket()
    s.bind(("127.0.0.1", 0))
    p = s.getsockname()[1]
    s.close()
    return p


def main():
    if not RELAY.exists():
        sys.exit("lobby: %s is not built (make relay)" % RELAY)
    httpd = HTTPServer(("127.0.0.1", 0), MockLobby)
    threading.Thread(target=httpd.serve_forever, daemon=True).start()
    base = "http://127.0.0.1:%d" % httpd.server_address[1]
    # the Lobby's own limits (fujinet-lobby server/model.go CheckInput): a
    # breach is a bare HTTP 400 in production
    assert 2 <= len(EXPECT["game"]) <= 16, EXPECT["game"]
    assert len(EXPECT["server"]) <= 32 and len(EXPECT["region"]) <= 2
    assert len(EXPECT["serverurl"]) <= 64
    assert all(len(c["url"]) <= 64 for c in EXPECT["clients"])
    proc = subprocess.Popen(
        [str(RELAY), "--port", str(free_port()), "--lobby-enabled",
         "--lobby-url", base, "--lobby-keepalive", "1.0"],
        stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    try:
        wait_for(lambda: len(posts) >= 1, 10, "the registration POST")
        want = json.dumps(EXPECT).encode()
        if bodies[0] != want:
            sys.exit("lobby: FAIL -- registration body\n  got : %r\n  want: %r" % (bodies[0], want))
        print("ok: registration, byte-identical to json.dumps (appkey 43, atari5200)")
        n = len(posts)
        wait_for(lambda: len(posts) > n, 10, "a keepalive re-POST")
        assert posts[-1]["status"] == "online", posts[-1]
        print("ok: keepalive re-POST within the interval")
        proc.send_signal(signal.SIGTERM)
        proc.wait(timeout=20)
        wait_for(lambda: posts and posts[-1]["status"] == "offline", 15, "the offline POST")
        print("ok: offline POST on SIGTERM")
    finally:
        if proc.poll() is None:
            proc.kill()
        httpd.shutdown()
    print("lobby: PASS")


if __name__ == "__main__":
    main()
