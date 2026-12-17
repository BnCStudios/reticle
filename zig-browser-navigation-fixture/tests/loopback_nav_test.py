from contextlib import contextmanager
from http.server import BaseHTTPRequestHandler, HTTPServer
import json
from pathlib import Path
import select
import subprocess
import sys
from threading import Thread
import time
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
            delay = spec.get("delay_s", 0.0)
            if delay > 0.0:
                time.sleep(delay)
                if spec.get("drop_after_delay", False):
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
                try:
                    self.wfile.write(body)
                except BrokenPipeError:
                    pass

        def log_message(self, *_):
            pass

    with HTTPServer(("127.0.0.1", 0), Handler) as server:
        thread = Thread(target=server.serve_forever, kwargs={"poll_interval": 0.01})
        thread.start()
        try:
            yield server.server_port, requests
        finally:
            server.shutdown()
            thread.join(3)


class LiveLoopbackNavigationTests(unittest.TestCase):
    def run_session(self, alpha_port, beta_port, commands, timeout=5):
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
                    self.assertTrue(select.select([proc.stdout], [], [], timeout)[0], cmd)
                    results.append(json.loads(proc.stdout.readline()))
                _, stderr = proc.communicate(timeout=timeout)
                self.assertEqual((proc.returncode, stderr), (0, ""))
            finally:
                if proc.poll() is None:
                    proc.kill()
                    proc.communicate()
        return results

    def assert_clean_headers(self, requests):
        for path, headers in requests:
            self.assertTrue(headers.isdisjoint(FORBIDDEN_HEADERS), f"forbidden header on {path}: {headers}")

    def test_live_links_cross_origin_storage_and_session_isolation(self):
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
                    "store_set session-a pre alpha",
                    "seed session-a alpha alpha-a",
                    "seed session-a beta beta-a",
                    "seed session-b alpha alpha-b",
                    "goto session-a https://alpha.test/start",
                    "goto session-b https://alpha.test/start",
                    "store_set session-a theme dark",
                    "store_set session-b theme solar",
                    "follow session-a Details",
                    "store_get session-a theme",
                    "back session-a",
                    "follow session-a Go Beta",
                    "store_get session-a theme",
                    "store_set session-a theme light",
                    "store_get session-a theme",
                    "store_get session-b theme",
                    "current session-b",
                    "back session-a",
                    "store_get session-a theme",
                    "forward session-a",
                    "store_get session-a theme",
                    "store_del session-a theme",
                    "store_get session-a theme",
                ],
            )

        self.assert_clean_headers(a_reqs)
        self.assert_clean_headers(b_reqs)
        self.assertEqual([p for p, _ in a_reqs], ["/start", "/start", "/details"])
        self.assertEqual([p for p, _ in b_reqs], ["/home"])

        self.assertEqual(out[0], {"error": "NoPage"})
        a_start = out[4]
        b_start = out[5]
        a_details = out[8]
        a_details_theme = out[9]
        a_back1 = out[10]
        a_beta = out[11]
        a_beta_before = out[12]
        a_beta_set = out[13]
        a_beta_after = out[14]
        b_alpha_theme = out[15]
        b_check = out[16]
        a_back2 = out[17]
        a_back2_theme = out[18]
        a_fwd = out[19]
        a_fwd_theme = out[20]
        a_beta_del = out[21]
        a_beta_gone = out[22]

        self.assertEqual(a_start["visible_marker"], "alpha-a")
        self.assertEqual(a_start["io_operations"], 1)
        self.assertEqual(b_start["visible_marker"], "alpha-b")
        self.assertEqual(a_details["url"], "https://alpha.test/details")
        self.assertEqual(a_details["storage_count"], 1)
        self.assertEqual(a_details_theme, {"origin": "https://alpha.test", "key": "theme", "value": "dark"})
        self.assertEqual(a_back1["io_operations"], 0)
        self.assertEqual(a_beta["url"], "https://beta.test/home")
        self.assertEqual(a_beta["origin"], "https://beta.test")
        self.assertEqual(a_beta["visible_marker"], "beta-a")
        self.assertEqual(a_beta["storage_count"], 0)
        self.assertEqual(a_beta_before, {"origin": "https://beta.test", "key": "theme", "value": None})
        self.assertEqual(a_beta_set, {"ok": True, "origin": "https://beta.test", "storage_count": 1})
        self.assertEqual(a_beta_after, {"origin": "https://beta.test", "key": "theme", "value": "light"})
        self.assertEqual(b_alpha_theme, {"origin": "https://alpha.test", "key": "theme", "value": "solar"})
        self.assertEqual(b_check["visible_marker"], "alpha-b")
        self.assertEqual(a_back2["url"], "https://alpha.test/start")
        self.assertEqual(a_back2["io_operations"], 0)
        self.assertEqual(a_back2_theme, {"origin": "https://alpha.test", "key": "theme", "value": "dark"})
        self.assertEqual(a_fwd["url"], "https://beta.test/home")
        self.assertEqual(a_fwd["io_operations"], 0)
        self.assertEqual(a_fwd_theme, {"origin": "https://beta.test", "key": "theme", "value": "light"})
        self.assertEqual(a_beta_del, {"deleted": True, "origin": "https://beta.test", "storage_count": 0})
        self.assertEqual(a_beta_gone, {"origin": "https://beta.test", "key": "theme", "value": None})

    def test_bounded_redirects_loops_overflow_and_cross_origin_rejection(self):
        alpha_routes = {
            "/home": {"body": b"<title>Home</title><a href=\"/go\">Go</a>"},
            "/go": {"status": 301, "headers": {"Location": "/step2"}},
            "/step2": {"status": 307, "headers": {"Location": "https://alpha.test/done"}},
            "/done": {"body": b"<title>Done</title>"},
            "/r0": {"status": 302, "headers": {"Location": "/r1"}},
            "/r1": {"status": 303, "headers": {"Location": "/r2"}},
            "/r2": {"status": 307, "headers": {"Location": "/r3"}},
            "/r3": {"status": 308, "headers": {"Location": "/r4"}},
            "/r4": {"body": b"<title>Hop4</title>"},
            "/too0": {"status": 302, "headers": {"Location": "/too1"}},
            "/too1": {"status": 302, "headers": {"Location": "/too2"}},
            "/too2": {"status": 302, "headers": {"Location": "/too3"}},
            "/too3": {"status": 302, "headers": {"Location": "/too4"}},
            "/too4": {"status": 302, "headers": {"Location": "/too5"}},
            "/too5": {"body": b"<title>TooFar</title>"},
            "/loop": {"status": 302, "headers": {"Location": "/loop"}},
            "/cyc1": {"status": 302, "headers": {"Location": "/cyc2"}},
            "/cyc2": {"status": 302, "headers": {"Location": "/cyc1"}},
            "/cross": {"status": 302, "headers": {"Location": "https://beta.test/home"}},
            "/noloc": {"status": 302, "headers": {}},
            "/proto": {"status": 302, "headers": {"Location": "//evil.test/x"}},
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
                    "goto session-a https://alpha.test/cyc1",
                    "goto session-a https://alpha.test/cross",
                    "goto session-a https://alpha.test/noloc",
                    "goto session-a https://alpha.test/proto",
                    "current session-a",
                ],
            )

        self.assert_clean_headers(a_reqs)
        self.assertEqual(b_reqs, [])
        home, done, hop4, overflow, loop, cycle, cross, noloc, proto, current = out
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
        self.assertEqual(cycle, {"error": "RedirectLoop"})
        self.assertEqual(cross, {"error": "CrossOriginRedirectUnsupported"})
        self.assertEqual(noloc, {"error": "MissingLocation"})
        self.assertEqual(proto, {"error": "UnsupportedPath"})
        self.assertEqual(current["url"], "https://alpha.test/r4")
        self.assertEqual(current["history_len"], 3)

    def test_atomic_rejected_loads_4xx_5xx_oversize_and_timeout_rollback(self):
        exact_prefix = b"<title>Exact</title>"
        exact_cap = exact_prefix + b"x" * (16 * 1024 - len(exact_prefix))
        oversize = b"<title>Big</title>" + b"a" * (16 * 1024 - len(b"<title>Big</title>") + 1)
        alpha_routes = {
            "/a": {"body": b"<title>Page A</title><a href=\"/b\">Next</a>"},
            "/b": {"body": b"<title>Page B</title>"},
            "/exact": {"body": exact_cap},
            "/err500": {"status": 500, "body": b"server error", "headers": {"Content-Type": "text/plain"}},
            "/err503": {"status": 503, "body": b"unavailable", "headers": {"Content-Type": "text/plain"}},
            "/redir500": {"status": 302, "headers": {"Location": "/err500"}},
            "/plain": {"body": b"<title>Plain</title>", "headers": {"Content-Type": "text/plain"}},
            "/gzip": {"body": b"<title>Zip</title>", "headers": {"Content-Encoding": "gzip"}},
            "/big": {"body": oversize},
            "/broken": {"body": b"<title>Broken"},
            "/badredir": {"status": 302, "headers": {"Location": "/missing"}},
            "/slow": {"delay_s": 1.15, "drop_after_delay": True},
            "/redirslow": {"status": 302, "headers": {"Location": "/slow"}},
        }
        beta_routes = {"/unused": {"body": b"<title>Unused</title>"}}
        with origin_server(alpha_routes) as (a_port, a_reqs), origin_server(beta_routes) as (b_port, _):
            out = self.run_session(
                a_port,
                b_port,
                [
                    "seed session-a alpha alpha-token",
                    "goto session-a https://alpha.test/a",
                    "store_set session-a draft saved",
                    "follow session-a Next",
                    "back session-a",
                    "goto session-a https://alpha.test/missing",
                    "goto session-a https://alpha.test/err500",
                    "goto session-a https://alpha.test/err503",
                    "goto session-a https://alpha.test/redir500",
                    "goto session-a https://alpha.test/plain",
                    "goto session-a https://alpha.test/gzip",
                    "goto session-a https://alpha.test/big",
                    "goto session-a https://alpha.test/broken",
                    "goto session-a https://alpha.test/badredir",
                    "goto session-a https://evil.test/",
                    "goto session-a https://alpha.test/../secret",
                    "goto session-a https://alpha.test/slow",
                    "goto session-a https://alpha.test/redirslow",
                    "current session-a",
                    "store_get session-a draft",
                    "forward session-a",
                    "goto session-a https://alpha.test/exact",
                ],
                timeout=6,
            )

        self.assert_clean_headers(a_reqs)
        errs = out[5:16]
        self.assertEqual(errs, [
            {"error": "HttpClientError"},
            {"error": "HttpServerError"},
            {"error": "HttpServerError"},
            {"error": "HttpServerError"},
            {"error": "NotHtml"},
            {"error": "ContentEncodingNotAllowed"},
            {"error": "PayloadTooLarge"},
            {"error": "MalformedTitle"},
            {"error": "HttpClientError"},
            {"error": "UnsupportedOrigin"},
            {"error": "UnsupportedPath"},
        ])
        slow_err, redir_slow_err = out[16], out[17]
        self.assertIn("error", slow_err)
        self.assertIn("error", redir_slow_err)
        still_a, draft, restored_b, exact_page = out[18], out[19], out[20], out[21]
        self.assertEqual(still_a["url"], "https://alpha.test/a")
        self.assertEqual(still_a["visible_marker"], "alpha-token")
        self.assertEqual(still_a["history_index"], 0)
        self.assertEqual(still_a["history_len"], 2)
        self.assertTrue(still_a["can_forward"])
        self.assertEqual(draft, {"origin": "https://alpha.test", "key": "draft", "value": "saved"})
        self.assertEqual(restored_b["url"], "https://alpha.test/b")
        self.assertEqual(restored_b["title"], "Page B")
        self.assertEqual(restored_b["io_operations"], 0)
        self.assertEqual(exact_page["url"], "https://alpha.test/exact")
        self.assertEqual(exact_page["title"], "Exact")

    def test_history_limit_and_forward_branch_truncation_invariants(self):
        alpha_routes = {
            "/a": {"body": b"<title>A</title><a href=\"/a\">Again</a><a href=\"/b\">B</a>"},
            "/b": {"body": b"<title>B</title>"},
        }
        beta_routes = {"/unused": {"body": b"<title>Unused</title>"}}
        cmds = (
            ["back session-a", "forward session-a", "goto session-a https://alpha.test/a"]
            + ["follow session-a Again"] * 31
            + [
                "follow session-a B",
                "back session-a",
                "back session-a",
                "follow session-a B",
                "forward session-a",
            ]
        )
        with origin_server(alpha_routes) as (a_port, _), origin_server(beta_routes) as (b_port, _):
            out = self.run_session(a_port, b_port, cmds)
        self.assertEqual(out[0], {"error": "NoHistory"})
        self.assertEqual(out[1], {"error": "NoHistory"})
        self.assertEqual(out[33]["history_len"], 32)
        self.assertEqual(out[34], {"error": "HistoryLimit"})
        self.assertEqual(out[36]["history_index"], 29)
        self.assertEqual(out[37]["url"], "https://alpha.test/b")
        self.assertEqual(out[37]["history_len"], 31)
        self.assertFalse(out[37]["can_forward"])
        self.assertEqual(out[38], {"error": "NoHistory"})

    def test_invalid_ports_rejected(self):
        for bad in (["80", "18081"], ["18080", "0"], ["abc", "18081"]):
            proc = subprocess.run([CLI, *bad], capture_output=True, timeout=2)
            self.assertEqual(proc.returncode, 2)


if __name__ == "__main__":
    unittest.main(verbosity=2)
