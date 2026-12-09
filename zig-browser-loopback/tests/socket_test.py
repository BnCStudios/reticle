from pathlib import Path
import socket
import subprocess
import sys
import time
import unittest


CLIENT = Path(sys.argv.pop(1)).resolve()
PAGE = b"<!doctype html><title>Local test</title><button>Choose a shift</button>"
LIMIT = 16 * 1024


def response(body, extra=b"", status=b"200 OK"):
    return (
        b"HTTP/1.1 " + status + b"\r\nContent-Type: text/html; charset=utf-8\r\n"
        + b"Content-Length: " + str(len(body)).encode("ascii")
        + b"\r\nConnection: close\r\n" + extra + b"\r\n" + body
    )


class Loopback(unittest.TestCase):
    def exchange(self, reply, *, trickle=False):
        with socket.socket(socket.AF_INET, socket.SOCK_STREAM) as server:
            server.bind(("127.0.0.1", 0))
            server.listen(1)
            server.settimeout(2)
            port = server.getsockname()[1]
            start = time.monotonic()
            with subprocess.Popen([CLIENT, str(port)], stdout=subprocess.PIPE, stderr=subprocess.PIPE) as process:
                try:
                    with server.accept()[0] as peer:
                        peer.settimeout(2)
                        request = b""
                        while b"\r\n\r\n" not in request and len(request) < 1024:
                            data = peer.recv(1024 - len(request))
                            self.assertTrue(data, "client closed before requesting")
                            request += data
                        lines = request.lower().split(b"\r\n")
                        self.assertEqual(lines[0], b"get /fixture http/1.1")
                        self.assertIn(f"host: 127.0.0.1:{port}".encode("ascii"), lines)
                        self.assertIn(b"connection: close", lines)
                        if reply is not None:
                            peer.sendall(reply)
                        if trickle:
                            # Progress intervals are under the idle bound, but the entity never completes.
                            for _ in range(12):
                                peer.settimeout(0.14)
                                try:
                                    self.assertEqual(peer.recv(1), b"")
                                    break
                                except TimeoutError:
                                    try:
                                        peer.sendall(b"x")
                                    except (BrokenPipeError, ConnectionResetError):
                                        break
                            else:
                                self.fail("overall deadline did not close a trickling response")
                        else:
                            self.assertEqual(peer.recv(1), b"", "client did not close the socket")
                    stdout, stderr = process.communicate(timeout=2)
                    server.settimeout(0.10)
                    with self.assertRaises(TimeoutError, msg="unexpected second connection"):
                        server.accept()
                finally:
                    if process.poll() is None:
                        process.kill()
                        process.communicate()
        return process.returncode, stdout, stderr, time.monotonic() - start

    def test_success_and_disconnect(self):
        code, output, err, _ = self.exchange(response(PAGE))
        self.assertEqual((code, output, err), (0, PAGE, b""))

    def test_exact_byte_limit_is_accepted(self):
        page = PAGE + b" " * (LIMIT - len(PAGE))
        self.assertEqual(self.exchange(response(page))[:3], (0, page, b""))

    def test_declared_oversize_is_rejected_before_body(self):
        head = b"HTTP/1.1 200 OK\r\nContent-Type: text/html\r\nContent-Length: 16385\r\n\r\n"
        code, output, err, _ = self.exchange(head)
        self.assertEqual((code, output), (1, b""))
        self.assertIn(b"PayloadTooLarge", err)

    def test_slow_response_is_bounded(self):
        code, output, err, elapsed = self.exchange(None)
        self.assertEqual((code, output), (1, b""))
        self.assertIn(b"Timeout", err)
        self.assertLess(elapsed, 1.7)

    def test_total_deadline_cannot_be_reset_by_progress(self):
        head = b"HTTP/1.1 200 OK\r\nContent-Type: text/html\r\nContent-Length: 99\r\n\r\n"
        code, output, err, elapsed = self.exchange(head, trickle=True)
        self.assertEqual((code, output), (1, b""))
        self.assertIn(b"Timeout", err)
        self.assertLess(elapsed, 1.7)

    def test_redirect_is_not_followed(self):
        code, output, err, _ = self.exchange(response(b"", b"Location: /again\r\n", b"302 Found"))
        self.assertEqual((code, output), (1, b""))
        self.assertIn(b"RedirectNotAllowed", err)

    def test_non_html_is_not_written(self):
        payload = response(b"plain").replace(b"text/html", b"text/plain")
        code, output, err, _ = self.exchange(payload)
        self.assertEqual((code, output), (1, b""))
        self.assertIn(b"NotHtml", err)

    def test_unsupported_encoding_is_not_written(self):
        code, output, err, _ = self.exchange(response(b"compressed", b"Content-Encoding: gzip\r\n"))
        self.assertEqual((code, output), (1, b""))
        self.assertIn(b"ContentEncodingNotAllowed", err)

    def test_host_and_url_inputs_are_rejected(self):
        for arg in ("https://example.invalid", "0", "65536", "1234/path"):
            result = subprocess.run([CLIENT, arg], capture_output=True, timeout=2)
            self.assertEqual((result.returncode, result.stdout), (2, b""))


if __name__ == "__main__":
    unittest.main(verbosity=2)
