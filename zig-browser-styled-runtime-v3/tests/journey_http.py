"""Exercise the actual CLI journey against a controlled literal loopback server."""
from contextlib import contextmanager
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
from pathlib import Path
import selectors
import subprocess
import sys
import threading
import unittest

BIN = Path(sys.argv.pop(1)).resolve()
FONT = Path(sys.argv.pop(1)).resolve()
BOLD_FONT = Path(sys.argv.pop(1)).resolve()

BASE_CSS = ("a { display:block; width:120px; height:28px; color:#112233; text-decoration:none; }"
            "h1 { font-size:22px; font-weight:400; display:block; margin:0; }")

ROUTES = {
    "/docs/index.html": (
        200,
        "text/html",
        """<!doctype html><html><head><link rel="stylesheet" href="theme.css"></head>
        <body><h1 class="accent">First screen</h1><a href="nested/next.html">Next screen</a>
        <a href="/root.html">Root screen</a><a href="/bad.html">Bad screen</a></body></html>""",
    ),
    "/docs/theme.css": (200, "text/css", BASE_CSS + ".accent { color: #1a2b3c; }"),
    "/docs/nested/next.html": (
        200,
        "text/html",
        """<!doctype html><html><head><link rel="stylesheet" href="theme.css"></head>
        <body><h1 class="accent">Second screen</h1><a href="/docs/index.html">Index screen</a></body></html>""",
    ),
    "/docs/nested/theme.css": (200, "text/css", BASE_CSS + ".accent { color: #4d5e6f; }"),
    "/root.html": (
        200, "text/html",
        '<!doctype html><html><head></head><body><h1 style="font-size:22px;font-weight:400;display:block;margin:0">Root screen</h1></body></html>',
    ),
    "/bad.html": (
        200,
        "text/html",
        '<!doctype html><head><link rel="stylesheet" href="bad.css"></head><body><h1>Bad</h1></body>',
    ),
    "/bad.css": (200, "text/plain", ".accent { color: #ff0000; }"),
}


@contextmanager
def fixture(routes=ROUTES):
    requests = []

    class Handler(BaseHTTPRequestHandler):
        def do_GET(self):
            requests.append((self.path, self.headers.get("Host"), self.headers.get("Accept")))
            code, mime, source = routes.get(self.path, (404, "text/plain", "not found"))
            data = source.encode()
            self.send_response(code)
            self.send_header("Content-Type", mime)
            self.send_header("Content-Length", str(len(data)))
            self.send_header("Cache-Control", "no-store")
            self.send_header("Connection", "close")
            self.end_headers()
            self.wfile.write(data)

        def log_message(self, *_):
            pass

    with ThreadingHTTPServer(("127.0.0.1", 0), Handler) as server:
        thread = threading.Thread(target=server.serve_forever, daemon=True)
        thread.start()
        try:
            yield server.server_port, requests
        finally:
            server.shutdown()
            thread.join(timeout=4)


class Journey(unittest.TestCase):
    def exchange(self, child, command=None):
        if command is not None:
            data = json.dumps(command, separators=(",", ":")).encode() + b"\n"
            child.stdin.write(data)
            child.stdin.flush()
        with selectors.DefaultSelector() as selector:
            selector.register(child.stdout, selectors.EVENT_READ)
            self.assertTrue(selector.select(timeout=5), "browser did not flush one NDJSON response")
            first = child.stdout.readline()
        if not first:
            self.fail(f"browser stopped before the next NDJSON response, exit={child.poll()}")
        return json.loads(first)

    @staticmethod
    def action(row, name):
        return next(entry for entry in row["frame"]["actions"] if entry["name"] == name)

    @staticmethod
    def point(action):
        rect = action["rect"]
        vertical = action.get("vertical_64")
        y = ((vertical["y_64"] + 63) // 64 if vertical else rect["y"] + rect["height"] // 2)
        return {"x": rect["x"] + rect["width"] // 2, "y": y}

    @staticmethod
    def args(port, path="/docs/index.html"):
        return [BIN, str(port), "--document-path", path, "--local-journey",
                "--font-regular", FONT, "--font-bold", BOLD_FONT]

    def test_coordinate_and_semantic_activation_produce_same_frame(self):
        with fixture() as (port, requests):
            frames = []
            for command in ("click", "activate"):
                with subprocess.Popen(self.args(port), stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                                      stderr=subprocess.PIPE) as child:
                    try:
                        start = self.exchange(child)
                        next_link = self.action(start, "Next screen")
                        payload = self.point(next_link) if command == "click" else {"id": next_link["id"]}
                        result = self.exchange(child, {"command": command, "revision": 1, **payload})
                        self.assertNotIn("error", result, result)
                        self.assertEqual((result["revision"], result["path"]), (2, "/docs/nested/next.html"))
                        frames.append(result)
                        child.stdin.close()
                        self.assertEqual(child.wait(timeout=5), 0)
                    finally:
                        if child.poll() is None:
                            child.kill()
            self.assertEqual(frames[0], frames[1])
            self.assertEqual([path for path, _, _ in requests],
                             ["/docs/index.html", "/docs/theme.css", "/docs/nested/next.html",
                              "/docs/nested/theme.css"] * 2)

    def test_reload_rebuilds_html_css_actions_without_losing_forward(self):
        routes = ROUTES.copy()
        start_path, css_path = "/docs/index.html", "/docs/theme.css"
        next_path, next_css = "/docs/nested/next.html", "/docs/nested/theme.css"
        with fixture(routes) as (port, requests):
            with subprocess.Popen(self.args(port), stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                                  stderr=subprocess.PIPE) as child:
                try:
                    start = self.exchange(child)
                    next_action = self.action(start, "Next screen")
                    branch = self.exchange(child, {"command": "activate", "revision": 1, "id": next_action["id"]})
                    self.assertEqual(branch["path"], next_path)
                    before = self.exchange(child, {"command": "back", "revision": 2})
                    self.assertTrue(before["forward"])
                    self.assertEqual(len(requests), 4)
                    self.assertEqual(self.exchange(child, {"command": "reload", "revision": 2})["error"], "StaleRevision")
                    self.assertEqual(self.exchange(child, {"command": "reload", "revision": 3, "x": 0})["error"],
                                     "InvalidJourneyCommand")
                    self.assertEqual(len(requests), 4)

                    # MIME failure cannot update the renderer or consume
                    # the untouched forward entry.
                    routes[css_path] = (200, "text/plain", BASE_CSS)
                    failure = self.exchange(child, {"command": "reload", "revision": 3})
                    self.assertEqual((failure["error"], failure["revision"]), ("NotStylesheet", 3))
                    self.assertEqual(self.exchange(child, {"command": "current"}), before)

                    source = routes[start_path][2].replace("First screen", "Reloaded title").replace(
                        '<a href="nested/next.html">Next screen</a>', "")
                    routes[start_path] = (200, "text/html", source)
                    routes[css_path] = (200, "text/css", BASE_CSS + ".accent { color:#315273; }")
                    restored = self.exchange(child, {"command": "reload", "revision": 3})
                    self.assertNotIn("error", restored, restored)
                    self.assertEqual((restored["path"], restored["revision"]), (start_path, 4))
                    self.assertTrue(restored["forward"])
                    self.assertFalse(restored["back"])
                    self.assertIn("#315273", restored["frame"]["svg"])
                    self.assertNotIn("#1a2b3c", restored["frame"]["svg"])
                    self.assertEqual([a["name"] for a in restored["frame"]["actions"]], ["Root screen", "Bad screen"])
                    self.assertEqual(self.exchange(child, {"command": "activate", "revision": 3, "id": next_action["id"]})["error"],
                                     "StaleRevision")

                    forward = self.exchange(child, {"command": "forward", "revision": 4})
                    self.assertEqual((forward["path"], forward["revision"]), (next_path, 5))
                    self.assertEqual(branch["frame"], forward["frame"])
                    after = self.exchange(child, {"command": "back", "revision": 5})
                    self.assertEqual(after["frame"], restored["frame"])
                    self.assertTrue(after["forward"] and not after["back"])
                    self.assertEqual([path for path, _, _ in requests],
                                     [start_path, css_path, next_path, next_css] + [start_path, css_path] * 2)
                    child.stdin.close()
                    self.assertEqual(child.wait(timeout=5), 0)
                    self.assertEqual(child.stderr.read(), b"")
                finally:
                    if child.poll() is None:
                        child.kill()

    def test_unsupported_initial_route_never_reaches_loopback_server(self):
        with fixture() as (port, requests):
            for path in ("//127.0.0.1/foreign.html", "/docs/index.html?query=1", "/docs/../index.html"):
                with self.subTest(path=path):
                    result = subprocess.run(self.args(port, path), input=b"", capture_output=True, timeout=5)
                    self.assertNotEqual(result.returncode, 0)
                    self.assertEqual(result.stdout, b"")
                    self.assertIn(b"InvalidNavigationPath", result.stderr)
            self.assertEqual(requests, [])

    def test_live_linked_css_journey_with_atomic_failures_and_cached_history(self):
        with fixture() as (port, requests):
            with subprocess.Popen(
                self.args(port),
                stdin=subprocess.PIPE,
                stdout=subprocess.PIPE,
                stderr=subprocess.PIPE,
            ) as child:
                try:
                    start = self.exchange(child)
                    self.assertEqual((start["revision"], start["path"]), (1, "/docs/index.html"))
                    self.assertIn("#1a2b3c", start["frame"]["svg"])
                    self.assertNotIn("generation", start["frame"])
                    next_link = self.action(start, "Next screen")
                    self.assertEqual(next_link["href"], "nested/next.html")
                    bad_id = self.action(start, "Bad screen")["id"]
                    root_id = self.action(start, "Root screen")["id"]

                    miss = self.exchange(child, {"command": "click", "revision": 1, "x": 10000, "y": 10000})
                    self.assertEqual((miss["error"], miss["revision"]), ("NoNavigationHit", 1))
                    self.assertEqual(len(requests), 2)
                    next_page = self.exchange(child, {"command": "click", "revision": 1, **self.point(next_link)})
                    self.assertEqual((next_page["revision"], next_page["path"]), (2, "/docs/nested/next.html"))
                    self.assertIn("#4d5e6f", next_page["frame"]["svg"])

                    back = self.exchange(child, {"command": "back", "revision": 2})
                    self.assertEqual((back["revision"], back["path"]), (3, "/docs/index.html"))
                    self.assertEqual(back["frame"]["svg"], start["frame"]["svg"])
                    self.assertEqual(len(requests), 4)
                    self.assertEqual(
                        self.exchange(child, {"command": "click", "revision": 1, **self.point(next_link)})["error"],
                        "StaleRevision",
                    )
                    self.assertEqual(len(requests), 4)
                    failed = self.exchange(child, {"command": "activate", "revision": 3, "id": bad_id})
                    self.assertEqual((failed["error"], failed["revision"], failed["path"]),
                                     ("NotStylesheet", 3, "/docs/index.html"))
                    unchanged = self.exchange(child, {"command": "current"})
                    self.assertEqual(unchanged, back)
                    forward = self.exchange(child, {"command": "forward", "revision": 3})
                    self.assertEqual((forward["revision"], forward["path"]), (4, "/docs/nested/next.html"))
                    self.assertEqual(forward["frame"]["svg"], next_page["frame"]["svg"])
                    self.assertEqual(len(requests), 6)
                    back_again = self.exchange(child, {"command": "back", "revision": 4})
                    self.assertEqual(back_again["revision"], 5)
                    branch = self.exchange(child, {"command": "activate", "revision": 5, "id": root_id})
                    self.assertNotIn("error", branch, branch)
                    self.assertEqual((branch["revision"], branch["path"]), (6, "/root.html"))
                    self.assertEqual(self.exchange(child, {"command": "forward", "revision": 6})["error"], "NoForwardEntry")
                    self.assertEqual(
                        [path for path, _, _ in requests],
                        ["/docs/index.html", "/docs/theme.css", "/docs/nested/next.html",
                         "/docs/nested/theme.css", "/bad.html", "/bad.css", "/root.html"],
                    )
                    self.assertEqual({host for _, host, _ in requests}, {f"127.0.0.1:{port}"})
                    self.assertEqual([accept for _, _, accept in requests],
                                     ["text/html", "text/css", "text/html", "text/css", "text/html", "text/css", "text/html"])
                    child.stdin.close()
                    self.assertEqual(child.wait(timeout=5), 0)
                    self.assertEqual(child.stderr.read(), b"")
                finally:
                    if child.poll() is None:
                        child.kill()


if __name__ == "__main__":
    unittest.main(verbosity=2)
