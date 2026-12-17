#!/usr/bin/env python3
import http.server
import subprocess
import sys
import threading


HTML_PAGE = (
    "<!doctype html><html><head><title>Browser2dot0 E2E</title></head>"
    "<body><h1>Sluice + Burin + Sinebar</h1>"
    "<p>Deterministic loopback fetch, display-list paint, and cold replay.</p>"
    "</body></html>"
).encode("utf-8")


class E2EHandler(http.server.BaseHTTPRequestHandler):
    def log_message(self, format, *args):
        pass

    def do_GET(self):
        if self.path == "/start":
            self.send_response(302)
            self.send_header("Location", "/hop")
            self.send_header("Content-Length", "0")
            self.end_headers()
        elif self.path == "/hop":
            self.send_response(302)
            self.send_header("Location", "/page")
            self.send_header("Content-Length", "0")
            self.end_headers()
        elif self.path == "/page":
            self.send_response(200)
            self.send_header("Content-Type", "text/html; charset=utf-8")
            self.send_header("Content-Length", str(len(HTML_PAGE)))
            self.end_headers()
            self.wfile.write(HTML_PAGE)
        elif self.path == "/loop":
            self.send_response(302)
            self.send_header("Location", "/loop")
            self.send_header("Content-Length", "0")
            self.end_headers()
        elif self.path == "/huge":
            payload = b"A" * (64 * 1024)
            self.send_response(200)
            self.send_header("Content-Type", "text/plain")
            self.send_header("Content-Length", str(len(payload)))
            self.end_headers()
            self.wfile.write(payload)
        else:
            self.send_response(404)
            self.send_header("Content-Length", "0")
            self.end_headers()


def run_cli(exe_path, port, path, max_body="32768", max_redirects="4"):
    return subprocess.run(
        [exe_path, str(port), path, max_body, max_redirects],
        capture_output=True,
        text=True,
        timeout=15,
    )


def parse_kv(stdout):
    out = {}
    for line in stdout.strip().splitlines():
        if "=" in line:
            k, v = line.split("=", 1)
            out[k.strip()] = v.strip()
    return out


def main():
    if len(sys.argv) != 2:
        print("usage: e2e_loopback_test.py <zig-browser-e2e-binary>", file=sys.stderr)
        return 2

    exe_path = sys.argv[1]
    server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), E2EHandler)
    port = server.server_address[1]
    thread = threading.Thread(target=server.serve_forever, daemon=True)
    thread.start()

    try:
        r1 = run_cli(exe_path, port, "/start")
        assert r1.returncode == 0, f"run 1 failed: {r1.returncode} {r1.stderr}"
        kv1 = parse_kv(r1.stdout)

        r2 = run_cli(exe_path, port, "/start")
        assert r2.returncode == 0, f"run 2 failed: {r2.returncode} {r2.stderr}"
        kv2 = parse_kv(r2.stdout)

        assert kv1 == kv2, f"non-deterministic E2E output:\n{kv1}\nvs\n{kv2}"
        assert kv1.get("status") == "200", kv1
        assert kv1.get("redirects") == "2", kv1
        assert kv1.get("final_path") == "/page", kv1
        assert kv1.get("oracle") == "MATCH", kv1
        assert int(kv1.get("instances", "0")) >= 10, kv1
        assert int(kv1.get("svg_bytes", "0")) > 200, kv1
        assert int(kv1.get("sbtr_bytes", "0")) > 18, kv1

        r_loop = run_cli(exe_path, port, "/loop", "32768", "3")
        assert r_loop.returncode != 0, "expected redirect loop to fail closed"

        r_huge = run_cli(exe_path, port, "/huge", "4096", "4")
        assert r_huge.returncode != 0, "expected oversized body to fail closed"

        print(
            f"e2e_loopback_test PASS: status={kv1['status']} redirects={kv1['redirects']} "
            f"instances={kv1['instances']} frame_digest={kv1['frame_digest']} "
            f"svg_digest={kv1['svg_digest']} oracle={kv1['oracle']}"
        )
        return 0
    finally:
        server.shutdown()
        server.server_close()


if __name__ == "__main__":
    raise SystemExit(main())
