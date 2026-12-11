import hashlib
from http.server import BaseHTTPRequestHandler, HTTPServer
import io
import json
from pathlib import Path
import tempfile
from threading import Thread
import unittest
from urllib.request import ProxyHandler, build_opener

from archive_responses import Archive


class Handler(BaseHTTPRequestHandler):
    requests = []
    def do_GET(self):
        self.requests.append(self.path)
        values = {
            "/": (200, "text/html; charset=utf-8", b"<p>capture</p>"),
            "/site.css": (200, "text/css", b"p{color:red}"),
            "/missing.css": (404, "text/plain", b"Not Found"),
        }
        status, mime, body = values[self.path]
        self.send_response(status)
        self.send_header("Content-Type", mime)
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Set-Cookie", "authored=must-not-appear")
        self.end_headers()
        self.wfile.write(body)

    def log_message(self, *args):
        pass


class Broken:
    def read(self, amount):
        raise EOFError


class Tests(unittest.TestCase):
    def test_exact_loopback_manifest(self):
        with HTTPServer(("127.0.0.1", 0), Handler) as server, tempfile.TemporaryDirectory() as tmp:
            worker = Thread(target=server.serve_forever)
            worker.start()
            try:
                root = "http://127.0.0.1:" + str(server.server_port)
                expected = {
                    root + "/": (200, "text/html; charset=utf-8", b"<p>capture</p>"),
                    root + "/site.css": (200, "text/css", b"p{color:red}"),
                    root + "/missing.css": (404, "text/plain", b"Not Found"),
                }
                archive = Archive(Path(tmp) / "snapshot", set(expected))
                opener = build_opener(ProxyHandler({}))
                for url in expected:
                    try:
                        stream = opener.open(url, timeout=2)
                    except OSError as error:
                        stream = error  # HTTPError exposes the actual returned 404 body.
                    with stream:
                        archive.add(url, status=stream.code, mime=stream.headers["Content-Type"], stream=stream,
                                    declared_decoded_size=int(stream.headers["Content-Length"]))
                manifest = archive.finish()
                rec = json.loads(manifest.read_bytes())
                self.assertEqual(rec["stored_bytes"], sum(len(r[2]) for r in expected.values()))
                self.assertEqual(len(rec["responses"]), 3)
                for row in rec["responses"]:
                    status, mime, body = expected[row["url"]]
                    self.assertEqual((row["status"], row["mime"], row["state"]), (status, mime, "captured"))
                    self.assertEqual((row["bytes"], row["sha256"]), (len(body), hashlib.sha256(body).hexdigest()))
                    self.assertEqual((manifest.parent / row["path"]).read_bytes(), body)
                self.assertNotIn(b"must-not-appear", manifest.read_bytes())
                self.assertEqual(Handler.requests, ["/", "/site.css", "/missing.css"])
            finally:
                server.shutdown()
                worker.join()

    def test_caps_and_typed_unavailable(self):
        root = "http://127.0.0.1"
        with tempfile.TemporaryDirectory() as tmp:
            archive = Archive(Path(tmp) / "snapshot", {root + s for s in ("/a", "/b", "/c", "/d", "/e", "/f")}, max_body=5, max_total=8, max_receipts=5)
            for route, stream in [("/unlisted", Broken()), ("/a", Broken()), ("/b", None),
                                  ("/c", io.BytesIO(b"xxxxxx")), ("/d", io.BytesIO(b"yyyyy")),
                                  ("/e", io.BytesIO(b"zzzz")), ("/f", io.BytesIO(b"no"))]:
                archive.add(root + route, status=200, mime="text/plain", stream=stream)
            receipt = json.loads(archive.finish().read_bytes())
            self.assertTrue(receipt["receipt_limit_reached"])
            self.assertEqual(receipt["stored_bytes"], 5)
            self.assertEqual(len(list(archive.blobs.iterdir())), 1)
            self.assertEqual({r["url"][-1]: r["state"] for r in receipt["responses"]},
                            {"a":"unavailable_read_error","b":"unavailable","c":"unavailable_body_limit",
                             "d":"captured","e":"unavailable_total_limit"})

    def test_short_body_never_promoted(self):
        with tempfile.TemporaryDirectory() as tmp:
            url = "http://127.0.0.1/truncated"
            archive = Archive(Path(tmp) / "snapshot", {url})
            archive.add(url, status=200, mime="text/css", stream=io.BytesIO(b"half"), declared_decoded_size=8)
            receipt, = json.loads(archive.finish().read_bytes())["responses"]
            self.assertEqual(receipt["state"], "unavailable_length_mismatch")
            self.assertIsNone(receipt["sha256"])
            self.assertEqual(list(archive.blobs.iterdir()), [])

    def test_stable_manifest_with_dedup(self):
        root = "http://127.0.0.1"
        urls = {root + "/one", root + "/two"}
        with tempfile.TemporaryDirectory() as tmp:
            manifest = []
            for index, routes in enumerate((sorted(urls), sorted(urls, reverse=True))):
                archive = Archive(Path(tmp) / str(index), urls)
                for url in routes:
                    archive.add(url, status=200, mime="text/plain", stream=io.BytesIO(b"shared"))
                manifest.append(archive.finish().read_bytes())
                self.assertEqual(len(list(archive.blobs.iterdir())), 1)
            self.assertEqual(manifest[0], manifest[1])

    def test_sensitive_urls_refused_before_directory_creation(self):
        with tempfile.TemporaryDirectory() as tmp:
            for url in ("https://user@example.invalid/a", "https://example.invalid/?id=token",
                        "https://example.invalid/#private", "file:///tmp/snapshot"):
                target = Path(tmp) / "x"
                with self.assertRaises(ValueError):
                    Archive(target, {url})
                self.assertFalse(target.exists())

if __name__ == "__main__":
    unittest.main()
