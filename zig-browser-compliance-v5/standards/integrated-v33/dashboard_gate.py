"""Compare strict and fixed-first-frame Zig using identical frozen Bootstrap responses."""
import argparse
import hashlib
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
from pathlib import Path
import subprocess
from threading import Thread

import sys
sys.path.insert(0, str(Path(__file__).resolve().parent.parent / "first-frame-v32"))
from scroll_font_reference import DASH, ROUTES

def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("--native", type=Path, required=True)
    p.add_argument("--captures", type=Path, required=True)
    p.add_argument("--output", type=Path, required=True)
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
                                 ("standards-body-flow", "no-preference")):
                requests.clear()
                args = [str(a.native.resolve()), str(http.server_port), "--document-path", DASH,
                        "--viewport", "1280", "800", "--certify-static", "--reduced-motion", motion]
                if mode != "strict":
                    args.append("--fixed-first-frame")
                if mode == "standards-body-flow":
                    args.append("--standards-body-flow")
                result = subprocess.run(args, capture_output=True, timeout=10)
                assert list(routes) == requests, (mode, motion, requests)
                row = {"mode":mode,"motion":motion,"requests":requests[:],"exit":result.returncode,
                       "stdout_bytes":len(result.stdout),"stderr":result.stderr.decode()}
                assert result.returncode == 1 and not result.stdout, row
                new_path = mode != "strict" and motion == "no-preference"
                rule, pos, admitted = (5, 5492, 4) if new_path else (4, 5463, 3)
                assert f"normalized rule {rule}, byte {pos}: UnsupportedProperty" in row["stderr"], row
                assert f"{admitted} rules admitted" in row["stderr"], row
                rows.append(row)
        finally:
            http.shutdown()
            worker.join()
    data = {"native_sha256":h(a.native.read_bytes()), "resources": {k:h(v[0]) for k,v in routes.items()}, "results":rows}
    a.output.write_text(json.dumps(data, indent=2)+"\n")
    for r in rows:
        print(r["mode"], r["motion"], r["stderr"].splitlines()[0])

if __name__ == "__main__":
    main()
