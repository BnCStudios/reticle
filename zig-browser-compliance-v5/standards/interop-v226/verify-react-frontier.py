"""Reproduce the frozen React admission frontier on loopback only."""
import hashlib
import http.server
import json
import subprocess
import sys
import tempfile
import threading
from pathlib import Path

renderer, html, css = (Path(arg).resolve(strict=True) for arg in sys.argv[1:4])
sha = lambda data: hashlib.sha256(data).hexdigest()
document, sheet = html.read_bytes(), css.read_bytes()
assert sha(document) == "8c7b2b5af57ffa1a660a40b44e04fca442818526017c85353ff3be82f7c0287e"
assert sha(sheet) == "06357322880878857a585dd29a81d8d3d7f32875f39532d903d39557d1c96c45"
route = "/_next/static/css/60bf68a92a5cf55a.css"
assets = {"/": ("text/html; charset=utf-8", document), route: ("text/css", sheet)}
font_dir = Path("/usr/share/fonts/truetype")
fonts = [font_dir / p for p in ("noto/NotoSans-Regular.ttf", "noto/NotoSans-Bold.ttf",
                               "liberation/LiberationMono-Regular.ttf", "dejavu/DejaVuSansMono.ttf")]
expected = ["89c3c497f618fdaa0b2d1e98fef93582f28c71debd2c4a8cdf41f190ced2909d",
            "e83493c945848ecd4a9ad0f6d19164541a0d3e23a9c952304a00a46e00272ac5",
            "5883330d94debd992952cd8f0571b225f478c2d797d3f36c7521b0a5c9bde0f2",
            "54bf827eb99404e8f430c330ad30f063334f637eba0109b6a18d4f566a8e9dd8"]
assert [sha(f.read_bytes()) for f in fonts] == expected
requests = []

class Handler(http.server.BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def do_GET(self):
        requests.append(self.path)
        entry = assets.get(self.path)
        if entry is None:
            self.send_error(404)
            return
        mime, body = entry
        self.send_response(200)
        self.send_header("Content-Type", mime)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

with http.server.ThreadingHTTPServer(("127.0.0.1", 0), Handler) as server, tempfile.TemporaryDirectory() as tmp:
    thread = threading.Thread(target=server.serve_forever, daemon=True)
    thread.start()
    try:
        flags = ["--certify-static", "--fixed-first-frame", "--standards-body-flow",
                 "--viewport", "1280", "800", "--document-path", "/", "--capture-origin", "https://react.dev",
                 "--capture-sheet", route, "--capture-react-stock-fonts", *map(str, fonts)]
        completed = subprocess.run([str(renderer), str(server.server_port), *flags],
                                   env={"PATH": "/usr/bin:/bin", "HOME": tmp, "LC_ALL": "C.UTF-8"},
                                   cwd=tmp, stdin=subprocess.DEVNULL, capture_output=True, timeout=50)
    finally:
        server.shutdown()
        thread.join()
assert requests == ["/", route]
assert completed.returncode == 1 and not completed.stdout
print(json.dumps({"renderer_sha256": sha(renderer.read_bytes()), "exit": completed.returncode,
                  "bytes": len(completed.stdout), "requests": requests, "fonts_sha256": expected,
                  "input_sha256": sha(document), "stylesheet_sha256": sha(sheet),
                  "stderr": completed.stderr.decode()}, indent=2, sort_keys=True))
