"""Generate a native browser snapshot and extract the two synchronized views."""
from http.server import BaseHTTPRequestHandler, HTTPServer
import json
from pathlib import Path
import subprocess
import sys
from threading import Thread

PAGE = b"""<!doctype html><title>Volunteer desk</title>
<main><h1>Volunteer sign-up</h1><p>Saturday morning shift</p>
<form><button disabled>Waitlist closed</button><button>Confirm shift</button></form></main>"""


class Fixture(BaseHTTPRequestHandler):
    def do_GET(self):
        if self.path != "/fixture":
            self.send_error(404)
            return
        self.send_response(200)
        self.send_header("Content-Type", "text/html; charset=utf-8")
        self.send_header("Content-Length", str(len(PAGE)))
        self.end_headers()
        self.wfile.write(PAGE)

    def log_message(self, *_):
        pass


def main():
    runtime = Path(sys.argv[1]).resolve()
    output = Path(sys.argv[2])
    with HTTPServer(("127.0.0.1", 0), Fixture) as server:
        server.timeout = 2
        thread = Thread(target=server.handle_request, daemon=True)
        thread.start()
        raw = subprocess.run([runtime, str(server.server_port)], check=True, capture_output=True, timeout=3).stdout
        thread.join(3)
    frame = json.loads(raw)
    output.mkdir(parents=True, exist_ok=True)
    (output / "snapshot.json").write_bytes(raw)
    (output / "human-view.svg").write_text(frame.pop("svg"), encoding="utf-8")
    (output / "agent-view.json").write_text(json.dumps(frame, indent=2) + "\n", encoding="utf-8")
    print(f"Wrote snapshot, human view, and agent view to {output}")


if __name__ == "__main__":
    main()
