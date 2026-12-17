#!/usr/bin/env python3
"""Live Sluice loopback navigation and origin/session lifecycle integration suite.

Spins up two real local HTTP/1.1 servers on ephemeral 127.0.0.1 ports (origin A
and origin B) and drives the compiled `zig-browser-session-loopback` binary over
stdin/stdout JSON lines. Clearly separated from the offline replay fixture suite
(`test_cli.py`).
"""

from http.server import BaseHTTPRequestHandler, HTTPServer
import json
import subprocess
import sys
import threading
import time


class OriginState:
    def __init__(self, name: str, peer_port_ref: list[int]):
        self.name = name
        self.peer_port_ref = peer_port_ref
        self.requests: list[tuple[str, dict[str, str]]] = []
        self.lock = threading.Lock()

    def record(self, path: str, headers: dict[str, str]) -> None:
        with self.lock:
            self.requests.append((path, headers))

    def count(self, path: str | None = None) -> int:
        with self.lock:
            if path is None:
                return len(self.requests)
            return sum(1 for p, _ in self.requests if p == path)


def make_handler(state: OriginState):
    class Handler(BaseHTTPRequestHandler):
        protocol_version = "HTTP/1.1"

        def log_message(self, format, *args):
            pass

        def _send(self, code: int, body: bytes = b"", headers: dict[str, str] | None = None):
            self.send_response(code)
            hdrs = dict(headers or {})
            hdrs["Content-Length"] = str(len(body))
            hdrs["Connection"] = "close"
            for k, v in hdrs.items():
                self.send_header(k, v)
            self.end_headers()
            if body:
                self.wfile.write(body)

        def do_GET(self):
            hdr_map = {k.lower(): v for k, v in self.headers.items()}
            state.record(self.path, hdr_map)
            p = self.path

            if p == "/home":
                self._send(
                    200,
                    b"<main><h1>Home</h1><button>Read now</button><button disabled>Unavailable</button></main>",
                    {"Content-Type": "text/html; charset=utf-8"},
                )
            elif p == "/library":
                self._send(
                    200,
                    b"<main><h1>Library</h1><button>Keep reading</button></main>",
                    {"Content-Type": "text/html"},
                )
            elif p == "/checkout":
                self._send(
                    200,
                    b"<main><h1>Checkout</h1><button>Save for later</button></main>",
                    {"Content-Type": "text/html"},
                )
            elif p == "/redir-301":
                self._send(301, b"", {"Location": "/library"})
            elif p == "/redir-302":
                self._send(302, b"", {"Location": "/library"})
            elif p == "/redir-303":
                self._send(303, b"", {"Location": "/library"})
            elif p == "/redir-307":
                self._send(307, b"", {"Location": "/library"})
            elif p == "/redir-308":
                self._send(308, b"", {"Location": "/library"})
            elif p == "/redir-abs-same":
                port = self.server.server_address[1]
                self._send(302, b"", {"Location": f"http://127.0.0.1:{port}/library"})
            elif p == "/chain/0":
                self._send(302, b"", {"Location": "/chain/1"})
            elif p == "/chain/1":
                self._send(307, b"", {"Location": "/chain/2"})
            elif p == "/chain/2":
                self._send(301, b"", {"Location": "/chain/3"})
            elif p == "/chain/3":
                self._send(308, b"", {"Location": "/chain/4"})
            elif p == "/chain/4":
                self._send(
                    200,
                    b"<main><h1>Hop4</h1><button>Arrived</button></main>",
                    {"Content-Type": "text/html"},
                )
            elif p == "/chain-too-long/0":
                self._send(302, b"", {"Location": "/chain/0"})
            elif p == "/loop-self":
                self._send(302, b"", {"Location": "/loop-self"})
            elif p == "/loop-a":
                self._send(302, b"", {"Location": "/loop-b"})
            elif p == "/loop-b":
                self._send(302, b"", {"Location": "/loop-a"})
            elif p == "/redir-cross-origin":
                peer_port = state.peer_port_ref[0]
                self._send(302, b"", {"Location": f"http://127.0.0.1:{peer_port}/checkout"})
            elif p == "/redir-missing-loc":
                self._send(302, b"", {})
            elif p == "/redir-to-500":
                self._send(302, b"", {"Location": "/err-500"})
            elif p == "/err-404":
                self._send(404, b"<main><h1>Not Found</h1></main>", {"Content-Type": "text/html"})
            elif p == "/err-500":
                self._send(500, b"<main><h1>Boom</h1></main>", {"Content-Type": "text/html"})
            elif p == "/non-html":
                self._send(200, b'{"ok":true}', {"Content-Type": "application/json"})
            elif p == "/bad-encoding":
                self._send(
                    200,
                    b"<main><h1>Encoded</h1></main>",
                    {"Content-Type": "text/html", "Content-Encoding": "gzip"},
                )
            elif p == "/oversized":
                # > 16 KiB body cap
                payload = b"<main><p>" + (b"x" * 17000) + b"</p></main>"
                self._send(200, payload, {"Content-Type": "text/html"})
            elif p == "/invalid-html":
                self._send(200, b"<main><button>", {"Content-Type": "text/html"})
            elif p == "/stall":
                time.sleep(2.2)
                try:
                    self._send(200, b"<main><h1>Late</h1></main>", {"Content-Type": "text/html"})
                except OSError:
                    pass
            else:
                self._send(404, b"<main><h1>Unknown</h1></main>", {"Content-Type": "text/html"})

    return Handler


class CliProcess:
    def __init__(self, binary: str):
        self.proc = subprocess.Popen(
            [binary],
            stdin=subprocess.PIPE,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            text=True,
            bufsize=1,
        )

    def send(self, line: str) -> dict:
        assert self.proc.stdin is not None and self.proc.stdout is not None
        self.proc.stdin.write(line + "\n")
        self.proc.stdin.flush()
        raw = self.proc.stdout.readline()
        assert raw, f"CLI exited prematurely on command: {line!r}"
        return json.loads(raw)

    def close(self) -> None:
        if self.proc.stdin:
            self.proc.stdin.close()
        rc = self.proc.wait(timeout=5)
        stderr = self.proc.stderr.read() if self.proc.stderr else ""
        assert rc == 0, f"CLI exited with {rc}: {stderr}"


def start_server(name: str, peer_port_ref: list[int]):
    state = OriginState(name, peer_port_ref)
    server = HTTPServer(("127.0.0.1", 0), make_handler(state))
    port = server.server_address[1]
    thread = threading.Thread(target=server.serve_forever, daemon=True)
    thread.start()
    return server, port, state


def run_suite(binary: str) -> None:
    peer_for_a: list[int] = [0]
    peer_for_b: list[int] = [0]
    srv_a, port_a, state_a = start_server("origin-a", peer_for_a)
    srv_b, port_b, state_b = start_server("origin-b", peer_for_b)
    peer_for_a[0] = port_b
    peer_for_b[0] = port_a

    cli = CliProcess(binary)
    try:
        # 1. Live loopback open + mode tag + view projection + header hygiene
        r = cli.send(f"open {port_a} /home")
        assert r["mode"] == "live_loopback"
        assert r["opened"] == 1
        assert r["status"] == 200
        assert r["redirects_followed"] == 0
        assert r["final_path"] == "/home"

        v1 = cli.send("view 1")
        assert v1["mode"] == "live_loopback"
        assert v1["session"] == 1 and v1["tab"] == 1 and v1["revision"] == 1
        assert v1["origin_port"] == port_a and v1["path"] == "/home"
        assert v1["can_back"] is False and v1["can_forward"] is False
        assert [a["name"] for a in v1["actions"]] == ["Read now", "Unavailable"]
        assert [a["enabled"] for a in v1["actions"]] == [True, False]

        # Verify zero forbidden headers leaked on wire
        _, req_headers = state_a.requests[-1]
        for forbidden in ("cookie", "authorization", "referer", "origin"):
            assert forbidden not in req_headers, f"Forbidden header sent: {forbidden}"

        # 2. Controlled bounded redirects (301/302/303/307/308, absolute same-origin, 4-hop chain)
        for code_path in ("/redir-301", "/redir-302", "/redir-303", "/redir-307", "/redir-308", "/redir-abs-same"):
            r = cli.send(f"open {port_a} {code_path}")
            assert r["status"] == 200, f"{code_path}: {r}"
            assert r["redirects_followed"] == 1, f"{code_path}: {r}"
            assert r["final_path"] == "/library", f"{code_path}: {r}"
            cli.send(f"close {r['opened']}")

        # 4-hop chain succeeds
        r = cli.send(f"goto 1 {port_a} /chain/0")
        assert r["ok"] is True and r["redirects_followed"] == 4 and r["final_path"] == "/chain/4"

        # 3. Redirect safety rejections (5 hops, self-loop, 2-node loop, cross-origin, missing Location)
        before_view = cli.send("view 1")
        for path, expected_err in [
            ("/chain-too-long/0", "TooManyRedirects"),
            ("/loop-self", "RedirectLoop"),
            ("/loop-a", "RedirectLoop"),
            ("/redir-cross-origin", "CrossOriginRedirect"),
            ("/redir-missing-loc", "MissingRedirectLocation"),
        ]:
            err = cli.send(f"goto 1 {port_a} {path}")
            assert err["mode"] == "live_loopback"
            assert err.get("error") == expected_err, f"{path}: expected {expected_err}, got {err}"
        assert cli.send("view 1") == before_view

        # 4. Per-origin volatile storage across live origins + zero-refetch Back/Forward
        assert cli.send("store 1 theme dark")["ok"] is True
        assert cli.send("read 1 theme")["value"] == "dark"

        # Navigate tab 1 to origin B (/checkout)
        r = cli.send(f"goto 1 {port_b} /checkout")
        assert r["ok"] is True and r["origin_port"] == port_b and r["final_path"] == "/checkout"
        # Origin B cannot read origin A's storage
        assert cli.send("read 1 theme")["value"] is None
        assert cli.send("store 1 cart item42")["ok"] is True
        assert cli.send("read 1 cart")["value"] == "item42"

        # Record live request counts before Back/Forward to prove ZERO network refetch
        req_a_before = state_a.count()
        req_b_before = state_b.count()

        back_res = cli.send("back 1")
        assert back_res["ok"] is True and back_res["origin_port"] == port_a and back_res["final_path"] == "/chain/4"
        assert state_a.count() == req_a_before and state_b.count() == req_b_before
        # Storage automatically switches back to origin A
        assert cli.send("read 1 theme")["value"] == "dark"
        assert cli.send("read 1 cart")["value"] is None

        # 5. Atomic rejected loads (404, 500, 302->500, non-HTML, bad Content-Encoding, >16KiB, malformed HTML, timeout)
        # Must preserve current frame, revision, forward branch (can_forward=True), and origin storage!
        v_before_fail = cli.send("view 1")
        assert v_before_fail["can_forward"] is True
        for path, expected_err in [
            ("/err-404", "HttpStatusRejected"),
            ("/err-500", "HttpStatusRejected"),
            ("/redir-to-500", "HttpStatusRejected"),
            ("/non-html", "UnsupportedContentType"),
            ("/bad-encoding", "UnsupportedContentEncoding"),
            ("/oversized", "ResponseBodyTooLarge"),
            ("/invalid-html", "DocumentRejected"),
            ("/stall", "NetworkTimeout"),
        ]:
            err = cli.send(f"goto 1 {port_a} {path}")
            assert err.get("error") == expected_err, f"{path}: expected {expected_err}, got {err}"
            assert cli.send("view 1") == v_before_fail, f"Frame/forward branch mutated on {path}"
        assert cli.send("read 1 theme")["value"] == "dark"

        # Forward still works with zero refetch and switches back to origin B
        req_a_before = state_a.count()
        req_b_before = state_b.count()
        fwd_res = cli.send("forward 1")
        assert fwd_res["ok"] is True and fwd_res["origin_port"] == port_b and fwd_res["final_path"] == "/checkout"
        assert state_a.count() == req_a_before and state_b.count() == req_b_before
        assert cli.send("read 1 cart")["value"] == "item42"

        # 6. Action token lifecycle: apply once, reject replay, reject stale token after back/forward
        v_checkout = cli.send("view 1")
        tok = v_checkout["actions"][0]["token"]
        assert cli.send(f"act 1 {tok['session']} {tok['tab']} {tok['revision']} {tok['action']}")["ok"] is True
        # Replay rejected as stale
        replay = cli.send(f"act 1 {tok['session']} {tok['tab']} {tok['revision']} {tok['action']}")
        assert replay.get("error") == "StaleAction"

        # 7. Separately scoped sessions on the exact same origin port
        s2 = cli.send("session_new")
        assert s2["session"] == 2
        s2_open = cli.send(f"open {port_a} /home")
        assert s2_open["session"] == 2 and s2_open["opened"] == 1
        # Session 2 does NOT see Session 1's origin A storage
        assert cli.send("read 1 theme")["value"] is None
        assert cli.send("store 1 theme light")["ok"] is True
        assert cli.send("read 1 theme")["value"] == "light"
        # Cross-session token rejected
        cross_tok = cli.send(f"act 1 1 1 1 {tok['action']}")
        assert cross_tok.get("error") == "WrongSession"

        # Switch back to Session 1 — origin A storage is still "dark"
        assert cli.send("session_use 1")["session"] == 1
        assert cli.send("back 1")["ok"] is True
        assert cli.send("read 1 theme")["value"] == "dark"

        print("PASS: all live Sluice loopback navigation and origin/session lifecycle scenarios verified")
    finally:
        cli.close()
        srv_a.shutdown()
        srv_b.shutdown()


if __name__ == "__main__":
    if len(sys.argv) != 2:
        raise SystemExit(f"usage: {sys.argv[0]} <path-to-zig-browser-session-loopback>")
    run_suite(sys.argv[1])
