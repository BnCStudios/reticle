from contextlib import ExitStack, contextmanager
from http.server import BaseHTTPRequestHandler, HTTPServer
import json
import select
from pathlib import Path
import subprocess
import sys
from threading import Thread
import unittest
import xml.etree.ElementTree as ET

CLI = Path(sys.argv.pop(1)).resolve()


@contextmanager
def fixture(label, mime="text/html; charset=utf-8"):
    page = f"<!doctype html><html><body><h1>Volunteering</h1><button>{label}</button></body></html>".encode()
    requests = []

    class Handler(BaseHTTPRequestHandler):
        def do_GET(self):
            requests.append(self.path)
            if self.path != "/fixture":
                self.send_error(404)
                return
            self.send_response(200)
            self.send_header("Content-Type", mime)
            self.send_header("Content-Length", str(len(page)))
            self.end_headers()
            self.wfile.write(page)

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


class History(unittest.TestCase):
    def exchange(self, *commands):
        results = []
        with subprocess.Popen([CLI], stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                              stderr=subprocess.PIPE, text=True) as process:
            try:
                for command in commands:
                    if callable(command):
                        command = command(results)
                    process.stdin.write(command + "\n")
                    process.stdin.flush()
                    self.assertTrue(select.select([process.stdout], [], [], 2)[0], command)
                    results.append(json.loads(process.stdout.readline()))
                _, stderr = process.communicate(timeout=2)
                self.assertEqual((process.returncode, stderr), (0, ""))
            finally:
                if process.poll() is None:
                    process.kill()
                    process.communicate()
        return results

    @staticmethod
    def check(frame_index):
        def command(results):
            token = results[frame_index]["actions"][0]
            return f"check {token['revision']} {token['id']}"
        return command

    def test_live_a_b_back_forward_repairs_action_identity(self):
        with fixture("Choose Saturday") as (a, a_requests), fixture("Choose Sunday") as (b, b_requests):
            first, second, back, stale_first, valid_back, ahead, stale_second, valid_forward = self.exchange(
                f"goto {a}", f"goto {b}", "back", self.check(0), self.check(2), "forward", self.check(1), self.check(5))
        self.assertEqual((a_requests, b_requests), (["/fixture"], ["/fixture"]))
        frames = [first, second, back, ahead]
        self.assertEqual([x["revision"] for x in frames], [1, 2, 3, 4])
        self.assertEqual([x["origin_port"] for x in frames], [a, b, a, b])
        self.assertEqual([x["actions"][0]["name"] for x in frames],
                         ["Choose Saturday", "Choose Sunday", "Choose Saturday", "Choose Sunday"])
        self.assertEqual(first["svg"], back["svg"])
        self.assertEqual(second["svg"], ahead["svg"])
        self.assertNotEqual(first["svg"], second["svg"])
        self.assertEqual([x["actions"][0]["revision"] for x in frames], [1, 2, 3, 4])
        for frame in frames:
            rect = frame["actions"][0]["rect"]
            self.assertTrue(any(all(k in item.attrib and float(item.attrib[k]) == rect[k] for k in rect)
                                for item in ET.fromstring(frame["svg"]).iter("{http://www.w3.org/2000/svg}rect")))
        self.assertEqual(stale_first, {"error": "StaleRevision"})
        self.assertEqual(stale_second, {"error": "StaleRevision"})
        self.assertEqual((valid_back, valid_forward), ({"valid": True}, {"valid": True}))

    def test_failed_fetch_and_failed_projection_leave_history_unchanged(self):
        with fixture("Saturday") as (a, _), fixture("Sunday") as (b, _), fixture("Not HTML", "text/plain") as (bad, _), fixture("Café") as (unrenderable, _):
            first, second, back, denied, paint_error, valid, ahead = self.exchange(
                f"goto {a}", f"goto {b}", "back", f"goto {bad}", f"goto {unrenderable}", self.check(2), "forward")
        self.assertEqual((denied, paint_error), ({"error": "NotHtml"}, {"error": "UnsupportedText"}))
        self.assertEqual(valid, {"valid": True})
        self.assertEqual(ahead["svg"], second["svg"])
        self.assertEqual([first["revision"], back["revision"], ahead["revision"]], [1, 3, 4])

    def test_new_visit_after_back_discards_forward_branch(self):
        with fixture("A") as (a, _), fixture("B") as (b, _), fixture("C") as (c, _):
            _, _, back, new, none = self.exchange(f"goto {a}", f"goto {b}", "back", f"goto {c}", "forward")
        self.assertTrue(back["history"]["forward"])
        self.assertEqual(new["history"], {"index": 1, "length": 2, "back": True, "forward": False})
        self.assertEqual(new["actions"][0]["name"], "C")
        self.assertEqual(none, {"error": "NoForwardEntry"})

    def test_capacity_evicts_oldest_visit(self):
        with ExitStack() as scope:
            pages = [scope.enter_context(fixture(f"Page {i}")) for i in range(9)]
            result = self.exchange(*[f"goto {port}" for port, _ in pages], *(["back"] * 8))
        self.assertEqual(result[8]["history"], {"index": 7, "length": 8, "back": True, "forward": False})
        self.assertEqual(result[-2]["actions"][0]["name"], "Page 1")
        self.assertEqual(result[-1], {"error": "NoBackEntry"})
        self.assertEqual([requests for _, requests in pages], [["/fixture"]] * 9)

    def test_reject_external_urls_and_missing_history(self):
        self.assertEqual(self.exchange("goto https://example.invalid", "back", "forward", "check 0 1"), [
            {"error": "InvalidArgument"}, {"error": "NoBackEntry"}, {"error": "NoForwardEntry"}, {"error": "StaleRevision"}])


if __name__ == "__main__":
    unittest.main(verbosity=2)
