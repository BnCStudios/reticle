"""Real allowlisted GET result transport. No product form events or paint."""
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
import resource
import subprocess
import sys
from threading import Thread

PAGE = b"<!doctype html><p>Result returned</p>"
TARGET = "/results?q=caf%C3%A9+%26+tea%2B%3F&go=search"


def main():
    binary = str(Path(sys.argv[1]).resolve(strict=True))
    resource.setrlimit(resource.RLIMIT_CORE, (0, 0))
    resource.setrlimit(resource.RLIMIT_STACK, (8388608, 8388608))

    class Probe(BaseHTTPRequestHandler):
        def do_GET(self):
            seen.append((self.command, self.path))
            self.send_response(302 if mode == "redirect" else 200)
            if mode == "refresh":
                self.send_header("Refresh", "0;url=/never")
            if mode == "redirect":
                self.send_header("Location", "/never")
            charset = "iso-8859-1" if mode == "charset" else "utf-8"
            self.send_header("Content-Type", "text/html; charset=" + charset)
            body = PAGE if mode != "body" else b"<!doctype html><p>Different response</p>"
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)

        def log_message(self, *_):
            pass

    seen, mode = [], None
    modes = [
        ("good", 0, None, 1),
        ("blank", 1, b"FormValueMissing", 0),
        ("unlisted", 1, b"UnlistedFormTarget", 0),
        ("body", 1, b"InvalidOwnedFormResultDigest", 1),
        ("refresh", 1, b"OwnedFormRefreshNotAllowed", 1),
        ("charset", 1, b"UnsupportedOwnedFormCharset", 1),
        ("redirect", 1, None, 1),
    ]
    with ThreadingHTTPServer(("127.0.0.1", 0), Probe) as server:
        worker = Thread(target=server.serve_forever, kwargs={"poll_interval": 0.05})
        worker.start()
        try:
            for mode, code, error, requests in modes:
                seen.clear()
                got = subprocess.run([binary, str(server.server_port), mode], check=False, capture_output=True, timeout=8)
                assert got.returncode == code and seen == [("GET", TARGET)] * requests, (mode, got, seen)
                if not code:
                    assert got.stdout == PAGE and not got.stderr, got
                else:
                    assert not got.stdout and got.stderr and (error is None or error in got.stderr), (mode, got)
                print(mode, requests, "requests", "passed", flush=True)
        finally:
            server.shutdown()
            worker.join()


if __name__ == "__main__":
    main()
