from contextlib import contextmanager
from http.server import BaseHTTPRequestHandler, HTTPServer
import json
from pathlib import Path
import select
import subprocess
import sys
from threading import Thread
import unittest

CLI = Path(sys.argv.pop(1)).resolve()
FORBIDDEN_HEADERS = {"authorization", "proxy-authorization", "cookie"}


@contextmanager
def origin_server(routes):
    requests = []

    class Handler(BaseHTTPRequestHandler):
        def do_GET(self):
            header_names = {k.lower() for k in self.headers.keys()}
            requests.append((self.path, header_names))
            spec = routes.get(self.path)
            if spec is None:
                self.send_response(404)
                self.send_header("Content-Type", "text/plain")
                self.send_header("Content-Length", "9")
                self.send_header("Connection", "close")
                self.end_headers()
                self.wfile.write(b"not found")
                return
            status = spec.get("status", 200)
            body = spec.get("body", b"")
            headers = spec.get("headers", {})
            self.send_response(status)
            if "Content-Type" in headers:
                self.send_header("Content-Type", headers["Content-Type"])
            elif status == 200:
                self.send_header("Content-Type", "text/html; charset=utf-8")
            for key, value in headers.items():
                if key == "Content-Type":
                    continue
                self.send_header(key, value)
            self.send_header("Content-Length", str(len(body)))
            self.send_header("Connection", "close")
            self.end_headers()
            if body:
                self.wfile.write(body)

        def log_message(self, *_):
            pass

    with HTTPServer(("127.0.0.1", 0), Handler) as server:
        thread = Thread(target=server.serve_forever, kwargs={"poll_interval": 0.01})
        thread.start()
        try:
            yield server.server_port, requests
        finally:
            server.shutdown()
            thread.join(2)


class LiveLoopbackNavigationTests(unittest.TestCase):
    def run_session(self, alpha_port, beta_port, commands):
        results = []
        with subprocess.Popen(
            [CLI, str(alpha_port), str(beta_port)],
            stdin=subprocess.PIPE,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            text=True,
        ) as proc:
            try:
                for cmd in commands:
                    proc.stdin.write(cmd + "\n")
                    proc.stdin.flush()
                    self.assertTrue(select.select([proc.stdout], [], [], 3)[0], cmd)
                    results.append(json.loads(proc.stdout.readline()))
                _, stderr = proc.communicate(timeout=3)
                self.assertEqual((proc.returncode, stderr), (0, ""))
            finally:
                if proc.poll() is None:
                    proc.kill()
                    proc.communicate()
        return results

    def assert_clean_headers(self, requests):
        for path, headers in requests:
            self.assertTrue(headers.isdisjoint(FORBIDDEN_HEADERS), f"forbidden header on {path}: {headers}")

    def test_live_links_cross_origin_and_session_isolation(self):
        alpha_routes = {
            "/start": {
                "body": b"<title>Alpha Start</title><a href=\"/details\">Details</a><a href=\"https://beta.test/home\">Go Beta</a>"
            },
            "/details": {"body": b"<title>Alpha Details</title><a href=\"/start\">Back Home</a>"},
        }
        beta_routes = {
            "/home": {"body": b"<title>Beta Home</title><a href=\"https://alpha.test/start\">Alpha</a>"},
        }
        with origin_server(alpha_routes) as (a_port, a_reqs), origin_server(beta_routes) as (b_port, b_reqs):
            out = self.run_session(
                a_port,
                b_port,
                [
                    "seed session-a alpha alpha-a",
                    "seed session-a beta beta-a",
                    "seed session-b alpha alpha-b",
                    "goto session-a https://alpha.test/start",
                    "goto session-b https://alpha.test/start",
                    "follow session-a Details",
                    "back session-a",
                    "follow session-a Go Beta",
                    "current session-b",
                    "back session-a",
                    "forward session-a",
                ],
            )

        self.assert_clean_headers(a_reqs)
        self.assert_clean_headers(b_reqs)
        self.assertEqual([p for p, _ in a_reqs], ["/start", "/start", "/details"])
        self.assertEqual([p for p, _ in b_reqs], ["/home"])

        a_start, b_start, a_details, a_back1, a_beta, b_check, a_back2, a_fwd = out[3:]
        self.assertEqual(a_start["visible_marker"], "alpha-a")
        self.assertEqual(a_start["io_operations"], 1)
        self.assertEqual(b_start["visible_marker"], "alpha-b")
        self.assertEqual(a_details["url"], "https://alpha.test/details")
        self.assertEqual(a_details["visible_marker"], "alpha-a")
        self.assertEqual(a_back1["url"], "https://alpha.test/start")
        self.assertEqual(a_back1["io_operations"], 0)
        self.assertEqual(a_beta["url"], "https://beta.test/home")
        self.assertEqual(a_beta["origin"], "https://beta.test")
        self.assertEqual(a_beta["visible_marker"], "beta-a")
        self.assertEqual(a_beta["history_len"], 2)
        self.assertFalse(a_beta["can_forward"])
        self.assertEqual(b_check["visible_marker"], "alpha-b")
        self.assertEqual(b_check["url"], "https://alpha.test/start")
        self.assertEqual(a_back2["url"], "https://alpha.test/start")
        self.assertEqual(a_back2["visible_marker"], "alpha-a")
        self.assertEqual(a_back2["io_operations"], 0)
        self.assertEqual(a_fwd["url"], "https://beta.test/home")
        self.assertEqual(a_fwd["visible_marker"], "beta-a")
        self.assertEqual(a_fwd["io_operations"], 0)

    def test_bounded_redirects_loops_overflow_and_cross_origin_rejection(self):
        alpha_routes = {
            "/home": {"body": b"<title>Home</title><a href=\"/go\">Go</a>"},
            "/go": {"status": 302, "headers": {"Location": "/step2"}},
            "/step2": {"status": 307, "headers": {"Location": "/done"}},
            "/done": {"body": b"<title>Done</title>"},
            "/r0": {"status": 302, "headers": {"Location": "/r1"}},
            "/r1": {"status": 302, "headers": {"Location": "/r2"}},
            "/r2": {"status": 302, "headers": {"Location": "/r3"}},
            "/r3": {"status": 302, "headers": {"Location": "/r4"}},
            "/r4": {"body": b"<title>Hop4</title>"},
            "/too0": {"status": 302, "headers": {"Location": "/too1"}},
            "/too1": {"status": 302, "headers": {"Location": "/too2"}},
            "/too2": {"status": 302, "headers": {"Location": "/too3"}},
            "/too3": {"status": 302, "headers": {"Location": "/too4"}},
            "/too4": {"status": 302, "headers": {"Location": "/too5"}},
            "/too5": {"body": b"<title>TooFar</title>"},
            "/loop": {"status": 302, "headers": {"Location": "/loop"}},
            "/cross": {"status": 302, "headers": {"Location": "https://beta.test/home"}},
        }
        beta_routes = {
            "/home": {"body": b"<title>Beta</title>"},
        }
        with origin_server(alpha_routes) as (a_port, a_reqs), origin_server(beta_routes) as (b_port, b_reqs):
            out = self.run_session(
                a_port,
                b_port,
                [
                    "goto session-a https://alpha.test/home",
                    "follow session-a Go",
                    "goto session-a https://alpha.test/r0",
                    "goto session-a https://alpha.test/too0",
                    "goto session-a https://alpha.test/loop",
                    "goto session-a https://alpha.test/cross",
                    "current session-a",
                ],
            )

        self.assert_clean_headers(a_reqs)
        self.assertEqual(b_reqs, [])
        home, done, hop4, overflow, loop, cross, current = out
        self.assertEqual(home["title"], "Home")
        self.assertEqual(done["url"], "https://alpha.test/done")
        self.assertEqual(done["requests"], [
            "https://alpha.test/go",
            "https://alpha.test/step2",
            "https://alpha.test/done",
        ])
        self.assertEqual(done["io_operations"], 3)
        self.assertEqual(done["history_len"], 2)
        self.assertEqual(hop4["url"], "https://alpha.test/r4")
        self.assertEqual(hop4["io_operations"], 5)
        self.assertEqual(overflow, {"error": "RedirectLimit"})
        self.assertEqual(loop, {"error": "RedirectLoop"})
        self.assertEqual(cross, {"error": "CrossOriginRedirectUnsupported"})
        self.assertEqual(current["url"], "https://alpha.test/r4")
        self.assertEqual(current["history_len"], 3)

    def test_atomic_rejected_loads_preserve_committed_frame_and_forward_branch(self):
        oversize = b"<title>Big</title>" + b"a" * (16 * 1024)
        alpha_routes = {
            "/a": {"body": b"<title>Page A</title><a href=\"/b\">Next</a>"},
            "/b": {"body": b"<title>Page B</title>"},
            "/plain": {"body": b"<title>Plain</title>", "headers": {"Content-Type": "text/plain"}},
            "/gzip": {"body": b"<title>Zip</title>", "headers": {"Content-Encoding": "gzip"}},
            "/big": {"body": oversize},
            "/broken": {"body": b"<title>Broken"},
            "/badredir": {"status": 302, "headers": {"Location": "/missing"}},
        }
        beta_routes = {"/unused": {"body": b"<title>Unused</title>"}}
        with origin_server(alpha_routes) as (a_port, a_reqs), origin_server(beta_routes) as (b_port, _):
            out = self.run_session(
                a_port,
                b_port,
                [
                    "seed session-a alpha alpha-token",
                    "goto session-a https://alpha.test/a",
                    "follow session-a Next",
                    "back session-a",
                    "goto session-a https://alpha.test/missing",
                    "goto session-a https://alpha.test/plain",
                    "goto session-a https://alpha.test/gzip",
                    "goto session-a https://alpha.test/big",
                    "goto session-a https://alpha.test/broken",
                    "goto session-a https://alpha.test/badredir",
                    "goto session-a https://evil.test/",
                    "goto session-a https://alpha.test/../secret",
                    "current session-a",
                    "forward session-a",
                ],
            )

        self.assert_clean_headers(a_reqs)
        errs = out[4:12]
        self.assertEqual(errs, [
            {"error": "UnsupportedStatus"},
            {"error": "NotHtml"},
            {"error": "ContentEncodingNotAllowed"},
            {"error": "PayloadTooLarge"},
            {"error": "MalformedTitle"},
            {"error": "UnsupportedStatus"},
            {"error": "UnsupportedOrigin"},
            {"error": "UnsupportedPath"},
        ])
        still_a, restored_b = out[12], out[13]
        self.assertEqual(still_a["url"], "https://alpha.test/a")
        self.assertEqual(still_a["visible_marker"], "alpha-token")
        self.assertEqual(still_a["history_index"], 0)
        self.assertEqual(still_a["history_len"], 2)
        self.assertTrue(still_a["can_forward"])
        self.assertEqual(restored_b["url"], "https://alpha.test/b")
        self.assertEqual(restored_b["title"], "Page B")
        self.assertEqual(restored_b["io_operations"], 0)

    def test_history_limit_is_bounded_at_32_entries(self):
        alpha_routes = {
            "/a": {"body": b"<title>A</title><a href=\"/a\">Again</a><a href=\"/b\">B</a>"},
            "/b": {"body": b"<title>B</title>"},
        }
        beta_routes = {"/unused": {"body": b"<title>Unused</title>"}}
        cmds = ["goto session-a https://alpha.test/a"] + ["follow session-a Again"] * 31 + [
            "follow session-a B",
            "back session-a",
            "follow session-a B",
        ]
        with origin_server(alpha_routes) as (a_port, _), origin_server(beta_routes) as (b_port, _):
            out = self.run_session(a_port, b_port, cmds)
        self.assertEqual(out[31]["history_len"], 32)
        self.assertEqual(out[32], {"error": "HistoryLimit"})
        self.assertEqual(out[33]["history_index"], 30)
        self.assertEqual(out[34]["url"], "https://alpha.test/b")
        self.assertEqual(out[34]["history_len"], 32)

    def test_invalid_ports_rejected(self):
        for bad in (["80", "18081"], ["18080", "0"], ["abc", "18081"]):
            proc = subprocess.run([CLI, *bad], capture_output=True, timeout=2)
            self.assertEqual(proc.returncode, 2)


if __name__ == "__main__":
    unittest.main(verbosity=2)
