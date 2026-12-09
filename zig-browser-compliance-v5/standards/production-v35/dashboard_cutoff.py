"""Compare strict and fixed-first-frame Zig using identical frozen Bootstrap responses."""
import argparse
import hashlib
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
from pathlib import Path
import subprocess
from threading import Thread

import sys
parent=Path(__file__).resolve().parent.parent
folder=parent/"first-frame-v32"
if not folder.is_dir():
    folder=parent/"zig-browser-compliance-v5/standards/first-frame-v32"
sys.path.insert(0, str(folder))
from scroll_font_reference import DASH, ROUTES

def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("--native", type=Path, required=True)
    p.add_argument("--captures", type=Path, required=True)
    p.add_argument("--output", type=Path, required=True)
    p.add_argument("--regular", type=Path, required=True)
    p.add_argument("--bold", type=Path, required=True)
    a = p.parse_args()
    def h(body):
        return hashlib.sha256(body).hexdigest()
    routes = {}
    for path, (name, kind, want) in ROUTES.items():
        raw = (a.captures / name).read_bytes()
        assert h(raw) == want, name
        routes[path] = (raw, kind)
    requests = []
    class Server(BaseHTTPRequestHandler):
        def log_message(self, *_):
            pass
        def do_GET(self):
            requests.append(self.path)
            if self.path not in routes:
                self.send_error(404)
                return
            raw, kind = routes[self.path]
            self.send_response(200)
            self.send_header("Content-Type", kind+"; charset=UTF-8")
            self.send_header("Content-Length", str(len(raw)))
            self.end_headers()
            self.wfile.write(raw)
    with ThreadingHTTPServer(("127.0.0.1", 0), Server) as http:
        worker = Thread(target=http.serve_forever, daemon=True)
        worker.start()
        rows = []
        try:
            for mode, motion in (("strict", "no-preference"), ("strict", "reduce"),
                                 ("fixed-first-frame", "no-preference"), ("fixed-first-frame", "reduce"),
                                 ("standards-body-flow", "no-preference"), ("trusted-font-page", "no-preference"),
                                 ("trusted-font-page", "reduce")):
                requests.clear()
                args = [str(a.native.resolve()), str(http.server_port), "--document-path", DASH,
                        "--viewport", "1280", "800", "--certify-static", "--reduced-motion", motion]
                if mode != "strict":
                    args.append("--fixed-first-frame")
                if mode in ("standards-body-flow","trusted-font-page"):
                    args.append("--standards-body-flow")
                if mode == "trusted-font-page":
                    args += ["--font-regular",str(a.regular.resolve()),"--font-bold",str(a.bold.resolve())]
                result = subprocess.run(args, capture_output=True, timeout=10)
                assert list(routes) == requests, (mode, motion, requests)
                row = {"mode":mode,"motion":motion,"requests":requests[:],"exit":result.returncode,
                       "stdout_bytes":len(result.stdout),"stderr":result.stderr.decode()}
                if result.returncode == 0:
                    frame = json.loads(result.stdout)
                    row["native_svg_sha256"] = h(frame["svg"].encode())
                    a.output.with_name(f"dashboard-{mode}-{motion}.svg").write_text(frame["svg"])
                else:
                    assert not result.stdout, row
                rows.append(row)
        finally:
            http.shutdown()
            worker.join()
    data = {"native_sha256":h(a.native.read_bytes()), "resources": {k:h(v[0]) for k,v in routes.items()}, "results":rows}
    a.output.write_text(json.dumps(data, indent=2)+"\n")
    for r in rows:
        print(r["mode"], r["motion"], r["stderr"].splitlines()[0] if r["stderr"] else "rendered")

if __name__ == "__main__":
    main()
