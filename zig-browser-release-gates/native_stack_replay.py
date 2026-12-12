#!/usr/bin/env python3
"""Run real styled CLI on two exact archived pages at inherited 8 MiB.

Run in a subprocess with hard and soft stack limits set to 8192 KiB.
A soft limit alone is insufficient when the executable requests a larger
PT_GNU_STACK and Zig startup can raise the soft limit. The local broker enforces pinned bytes and exact author request order. An
expected scoped refusal is distinct from a crash or a productive frame.
"""
import argparse
from contextlib import contextmanager
import hashlib
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
from pathlib import Path
import resource
import subprocess
import tempfile
from threading import Thread

STACK = 8192 * 1024
DASH = "/docs/5.3/examples/dashboard/"
VITE = "/docs/installation/using-vite"
DASH_HTML = "d0f3d7e204a3a539d5308a241d258c07d57b0ed289256682719683dd51de8e6c"
VITE_HTML = "f3e1d6ab781c4edf4d2e375f199f577e4885481cc443ccdb7a40fd30ad117275"
DASH_SHEETS = {
    "/docs/5.3/dist/css/bootstrap.min.css": "9caac977a0af0c2229abd397eee3345899c4020da2a1a0b711c1cc543fe3719d",
    DASH + "dashboard.css": "36c0b73e2cfabeaac6816001cdeb3f1b1c6af4351e3d5092b8d8240027a99b1d",
}
VITE_SHEETS = {
    "/_next/static/chunks/017r-ibrf-le-.css": "c4870da5ca1efe37273ba6a706c47825413c72bc2c9c553623f6f7e56027a40e",
    "/_next/static/chunks/0n9_1tq74i09x.css": "4381b1c970af2bb270f5e22caab62bb88f1c6fe88af3b7f3d8890afee6e21133",
}
DASH_FONTS = {
    "NotoSans-Regular.ttf": "89c3c497f618fdaa0b2d1e98fef93582f28c71debd2c4a8cdf41f190ced2909d",
    "NotoSans-Bold.ttf": "e83493c945848ecd4a9ad0f6d19164541a0d3e23a9c952304a00a46e00272ac5",
}
VITE_FONTS = {
    "Inter_400Regular.ttf": "a414b48aa577ef2c62ebb135341ddeef33ee26a4f5dc9f787f93c1aab08ebb50",
    "Inter_700Bold.ttf": "fbe825cbfc749317f57a1433d3905aa9d3f388732fd29b8e8a36f34845e3bc3e",
    "DejaVuSansMono.ttf": "54bf827eb99404e8f430c330ad30f063334f637eba0109b6a18d4f566a8e9dd8",
    "DejaVuSansMono-Bold.ttf": "0d3c03d1b667192f91223660a3163325cf83132662fe4d9f7d6e596bf7a995c2",
}
ITALIC = ("Inter_400Regular_Italic.ttf", "c8c09e4bd08de7b901b4561f16ce9bb1ab3ffa420cfaef9f2a40286e14300e75")


def sha(data):
    return hashlib.sha256(data).hexdigest()


def file_sha(path):
    with path.open("rb") as handle:
        return hashlib.file_digest(handle, "sha256").hexdigest()


def pinned(path, digest):
    data = path.read_bytes()
    if sha(data) != digest:
        raise ValueError(f"pin mismatch: {path.name}")
    return data


@contextmanager
def broker(doc, pinned_routes):
    requests = []

    class Handler(BaseHTTPRequestHandler):
        def log_message(self, *_):
            pass

        def do_GET(self):
            requests.append(self.path)
            raw = pinned_routes.get(self.path)
            if raw is None:
                self.send_error(404)
                return
            self.send_response(200)
            self.send_header("Content-Type", "text/html" if self.path == doc else "text/css")
            self.send_header("Content-Length", str(len(raw)))
            self.send_header("Connection", "close")
            self.end_headers()
            self.wfile.write(raw)

    with ThreadingHTTPServer(("127.0.0.1", 0), Handler) as host:
        thread = Thread(target=host.serve_forever, daemon=True)
        thread.start()
        try:
            yield host.server_port, requests
        finally:
            host.shutdown()
            thread.join()


def run(binary, origin, doc, html, html_pin, sheets, assets, font_flags):
    pins = {doc: pinned(html, html_pin)}
    pins.update((path, pinned(assets / f"asset-{digest}", digest)) for path, digest in sheets.items())
    flags = ["--certify-static", "--fixed-first-frame", "--standards-body-flow", "--viewport", "1280", "800",
             "--document-path", doc, "--capture-origin", origin, *font_flags]
    for path in sheets:
        flags.extend(("--capture-sheet", path))

    with broker(doc, pins) as (port, requests), tempfile.TemporaryDirectory(prefix="native-stack-") as tmp:
        env = {"PATH": "/usr/bin:/bin", "HOME": tmp, "LC_ALL": "C.UTF-8"}
        with tempfile.TemporaryFile() as stdout:
            child = subprocess.run([str(binary), str(port), *flags], cwd=tmp, env=env, stdin=subprocess.DEVNULL,
                                   stdout=stdout, stderr=subprocess.PIPE, timeout=70)
            stdout.seek(0)
            page = stdout.read(4 * 1024 * 1024 + 1)

    status, reason = ("process_signal", None) if child.returncode < 0 else ("unknown", None)
    detail = child.stderr.decode("utf-8", "replace")
    if child.returncode == 1 and not page:
        last = detail.splitlines()[-1] if detail.splitlines() else ""
        if last.startswith("zig-styled-browser: "):
            status, reason = "scoped_refusal", last.removeprefix("zig-styled-browser: ")
    if child.returncode == 0 and 0 < len(page) <= 4 * 1024 * 1024:
        parsed = json.loads(page)
        svg = parsed.get("svg", "")
        if ((parsed["viewport"]["width"], parsed["viewport"]["height"]) == (1280, 800)
                and len(svg) > 200 and any(svg.count(tag) > 1 for tag in ("<rect", "<path", "<use"))):
            status = "native_frame"
    exact_requests = requests == list(pins)
    return {
        "source_sha256": html_pin,
        "stylesheet_sha256": sheets,
        "exit": child.returncode,
        "status": status,
        "reason": reason,
        "stdout_bytes": len(page),
        "stdout_sha256": sha(page),
        "requests": requests,
        "requests_exact": exact_requests,
        "stderr": detail,
    }


def font_paths(directory, pins):
    paths = []
    for name, digest in pins.items():
        path = (directory / name).resolve()
        pinned(path, digest)
        paths.append(str(path))
    return paths


def main():
    p = argparse.ArgumentParser(description=__doc__)
    for name in ("binary", "assets", "dashboard-html", "tailwind-html", "dashboard-fonts", "tailwind-fonts", "scratch"):
        p.add_argument("--" + name, type=Path, required=True)
    p.add_argument("--tailwind-italic", action="store_true")
    p.add_argument("--tailwind-expected", default="UnsupportedFlexContainer")
    p.add_argument("--dashboard-json-sha", help="Optional whole JSON byte pin from an independently verified baseline")
    p.add_argument("--observe", action="store_true", help="Print complete baseline diagnostics even when readiness fails")
    args = p.parse_args()
    soft, hard = resource.getrlimit(resource.RLIMIT_STACK)
    if (soft, hard) != (STACK, STACK):
        p.error(f"must inherit soft and hard stack ceilings of {STACK} bytes, got soft={soft}, hard={hard}")
    args.scratch.mkdir(parents=True, exist_ok=True)
    tempfile.tempdir = str(args.scratch.resolve())
    binary = args.binary.resolve()
    dfonts = font_paths(args.dashboard_fonts, DASH_FONTS)
    tfonts = font_paths(args.tailwind_fonts, VITE_FONTS)
    dashed = run(binary, "https://getbootstrap.com", DASH, args.dashboard_html, DASH_HTML, DASH_SHEETS, args.assets,
                 ["--font-regular", dfonts[0], "--font-bold", dfonts[1]])
    twflags = ["--capture-tailwind-stock-fonts", *tfonts]
    if args.tailwind_italic:
        twflags.extend(["--capture-tailwind-stock-italic", *font_paths(args.tailwind_fonts, {ITALIC[0]: ITALIC[1]})])
    tailwind = run(binary, "https://tailwindcss.com", VITE, args.tailwind_html, VITE_HTML, VITE_SHEETS, args.assets, twflags)

    ok = dashed["requests_exact"] and tailwind["requests_exact"] and dashed["status"] == "native_frame"
    if args.dashboard_json_sha is not None:
        ok = ok and dashed["stdout_sha256"] == args.dashboard_json_sha
    ok = ok and (tailwind["status"] == "native_frame" if args.tailwind_expected == "render" else
                 tailwind["status"] == "scoped_refusal" and tailwind["reason"] == args.tailwind_expected)
    print(json.dumps({"stack_bytes": soft, "hard_stack_bytes": hard, "tailwind_italic": args.tailwind_italic, "binary_sha256": file_sha(binary),
                      "passes": ok, "dashboard": dashed, "tailwind": tailwind}, indent=2))
    return int(not args.observe and not ok)


if __name__ == "__main__":
    raise SystemExit(main())
