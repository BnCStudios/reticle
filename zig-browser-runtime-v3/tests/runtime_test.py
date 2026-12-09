"""Public CLI checks over independent loopback TCP fixtures."""
import json
from pathlib import Path
import socket
import subprocess
import sys
import time
import unittest
import xml.etree.ElementTree as ET


CLI = Path(sys.argv.pop(1)).resolve()
PAGE = b"<html><body><h1>Volunteer sign-up</h1><button disabled>Waitlist</button><button>Confirm shift</button></body></html>"
NS = "{http://www.w3.org/2000/svg}"


def response(body, *, kind=b"text/html; charset=utf-8", status=b"200 OK", headers=b""):
    return (b"HTTP/1.1 " + status + b"\r\nContent-Type: " + kind +
            b"\r\nContent-Length: " + str(len(body)).encode("ascii") +
            b"\r\nConnection: close\r\n" + headers + b"\r\n" + body)


class BrowserRuntime(unittest.TestCase):
    def exchange(self, reply, *, forbid_second=False):
        with socket.socket() as listener:
            listener.bind(("127.0.0.1", 0))
            listener.listen(1)
            listener.settimeout(2)
            port = listener.getsockname()[1]
            with subprocess.Popen([CLI, str(port)], stdout=subprocess.PIPE, stderr=subprocess.PIPE) as process:
                try:
                    with listener.accept()[0] as peer:
                        peer.settimeout(2)
                        request = bytearray()
                        while b"\r\n\r\n" not in request:
                            part = peer.recv(1024 - len(request))
                            self.assertTrue(part)
                            request.extend(part)
                        lines = request.lower().split(b"\r\n")
                        self.assertEqual(lines[0], b"get /fixture http/1.1")
                        self.assertIn(f"host: 127.0.0.1:{port}".encode(), lines)
                        self.assertIn(b"accept: text/html", lines)
                        self.assertIn(b"connection: close", lines)
                        if reply is not None:
                            peer.sendall(reply)
                        if reply is None:
                            self.assertEqual(peer.recv(1), b"")
                    stdout, stderr = process.communicate(timeout=2)
                    if forbid_second:
                        listener.settimeout(0.05)
                        with self.assertRaises(TimeoutError):
                            listener.accept()
                    return process.returncode, stdout, stderr
                finally:
                    if process.poll() is None:
                        process.kill()
                        process.communicate()

    def snapshot(self, page):
        code, out, error = self.exchange(response(page))
        self.assertEqual((code, error), (0, b""))
        return json.loads(out)

    def reject(self, reply, reason, **options):
        code, out, error = self.exchange(reply, **options)
        self.assertEqual((code, out), (1, b""))
        self.assertIn(reason, error)

    def test_named_action_and_matching_burin_rectangle(self):
        data = self.snapshot(PAGE)
        self.assertEqual((data["schema"], data["generation"]), (1, 1))
        self.assertEqual(data["viewport"], {"width": 450, "height": 240})
        action, = data["actions"]
        self.assertEqual(action["name"], "Confirm shift")
        root = ET.fromstring(data["svg"])
        key_order = ("x", "y", "width", "height")
        visual_rectangles = [tuple(float(rect.attrib[k]) for k in key_order)
                             for rect in root.iter(NS + "rect") if all(k in rect.attrib for k in key_order)]
        self.assertIn(tuple(action["rect"][k] for k in key_order), visual_rectangles)

    def test_same_page_produces_same_snapshot_on_distinct_connections(self):
        self.assertEqual(self.snapshot(PAGE), self.snapshot(PAGE))

    def test_new_server_bytes_change_human_and_agent_outputs(self):
        old = self.snapshot(PAGE)
        new = self.snapshot(PAGE.replace(b"Confirm shift", b"Join Saturday"))
        self.assertNotEqual(old["svg"], new["svg"])
        self.assertEqual([a["name"] for a in new["actions"]], ["Join Saturday"])

    def test_hidden_and_disabled_controls_are_not_actionable(self):
        data = self.snapshot(b"<h1>No available shifts</h1><button hidden>Hidden</button><button disabled>Waitlist</button>")
        self.assertEqual(data["actions"], [])
        ET.fromstring(data["svg"])

    def test_plain_text_content_is_not_promoted_to_html(self):
        self.reject(response(PAGE, kind=b"text/plain"), b"NotHtml")

    def test_redirect_is_not_followed(self):
        self.reject(response(b"", status=b"302 Found", headers=b"Location: /again\r\n"), b"RedirectNotAllowed", forbid_second=True)

    def test_encoded_body_is_rejected(self):
        self.reject(response(PAGE, headers=b"Content-Encoding: gzip\r\n"), b"ContentEncodingNotAllowed")

    def test_non_success_is_rejected(self):
        self.reject(response(PAGE, status=b"404 Not Found"), b"UnexpectedStatus")

    def test_declared_body_over_cap(self):
        self.reject(b"HTTP/1.1 200 OK\r\nContent-Type: text/html\r\nContent-Length: 16385\r\n\r\n", b"PayloadTooLarge")

    def test_exact_body_cap_still_projects(self):
        page = PAGE + b" " * (16384 - len(PAGE))
        self.assertEqual([a["name"] for a in self.snapshot(page)["actions"]], ["Confirm shift"])

    def test_unsupported_layout_text_produces_no_partial_snapshot(self):
        self.reject(response("<h1>Café</h1><button>Confirm</button>".encode()), b"UnsupportedText")

    def test_incomplete_body_returns_no_snapshot(self):
        fragment = b"<button>Confirm</button>"
        head = b"HTTP/1.1 200 OK\r\nContent-Type: text/html\r\nContent-Length: 120\r\n\r\n"
        self.reject(head + fragment, b"Incomplete\n")

    def test_idle_peer_returns_no_snapshot(self):
        start = time.monotonic()
        self.reject(None, b"Timeout")
        self.assertLess(time.monotonic() - start, 1.7)

    def test_url_cannot_be_substituted_for_port(self):
        for value in ["127.0.0.1:4000", "https://example.invalid", "1023", "+4000", "65536", ""]:
            with self.subTest(value=value):
                result = subprocess.run([CLI, value], capture_output=True, timeout=2)
                self.assertEqual((result.returncode, result.stdout), (2, b""))
                self.assertIn(b"/fixture only", result.stderr)


if __name__ == "__main__":
    unittest.main(verbosity=2)
