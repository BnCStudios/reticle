"""Check the pinned react.dev scripts-off first frame; never contact the origin."""
import argparse
import hashlib
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
from pathlib import Path
import resource
import struct
import subprocess
import tempfile
import threading
from urllib.parse import urlsplit


def sha(data):
    return hashlib.sha256(data).hexdigest()


def require(condition, message):
    if not condition:
        raise SystemExit(message)


def read_locked(path, digest):
    require(path.is_file() and path.stat().st_size <= 16 * 1024 * 1024, f"Bad fixture size: {path.name}")
    data = path.read_bytes()
    require(sha(data) == digest, f"Fixture hash differs: {path.name}")
    return data


def observe(binary, root, assets, options):
    visits = []

    class Handler(BaseHTTPRequestHandler):
        def log_message(self, *_):
            pass

        def do_GET(self):
            selected = assets.get(self.path)
            status = 200 if selected is not None else 404 if self.path in root["wire"] else 400
            visits.append([self.path, status])
            self.send_response(status)
            mime, body = selected if selected is not None else ("text/plain", b"")
            self.send_header("Content-Type", mime)
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)

    with ThreadingHTTPServer(("127.0.0.1", 0), Handler) as server, tempfile.TemporaryDirectory() as home:
        thread = threading.Thread(target=server.serve_forever, daemon=True)
        thread.start()
        try:
            argv = [str(binary), str(server.server_port), *root["flags"], *options]
            run = subprocess.run(argv, cwd=home, env={"PATH": "/usr/bin:/bin", "HOME": home, "LC_ALL": "C.UTF-8"},
                                 stdin=subprocess.DEVNULL, capture_output=True, timeout=60, check=False)
        finally:
            server.shutdown()
            thread.join()
    return run, visits


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    fixture = json.loads(Path(__file__).with_name("fixture.json").read_text())
    font_names = tuple(fixture["font_sha256"])
    for name in ("native", "html", "css", *font_names, "out"):
        parser.add_argument("--" + name.replace("_", "-"), required=True, type=Path)
    args = parser.parse_args()
    native = args.native.resolve(strict=True)
    require(not args.out.exists(), "Output directory already exists")
    doc, css = (read_locked(getattr(args, n), fixture[n]["sha256"]) for n in ("html", "css"))
    fonts = [str(getattr(args, n).resolve(strict=True)) for n in font_names]
    for name, file in zip(font_names, fonts, strict=True):
        read_locked(Path(file), fixture["font_sha256"][name])
    origin = fixture["origin"]
    html_path, css_path = (fixture[x]["path"] for x in ("html", "css"))
    intents = fixture["unavailable_initial_images"]
    require(len(set(intents)) == len(intents) == 39, "Bad image roster")
    for path in intents:
        parsed = urlsplit(path)
        require(path.startswith("/") and not path.startswith("//") and not (parsed.scheme or parsed.netloc or parsed.fragment),
                "Invalid origin-relative image route")
    wire = ["/.zig-offline-react-v1/sha256-" + sha((origin + path).encode()) if "?" in path else path for path in intents]
    require(len(set(wire)) == 39 and sum("?" in x for x in intents) == 2, "Bad loopback alias roster")
    materials = (origin.encode(), html_path.encode(), doc, css)
    digest = sha(b"offline-css-image-capture/v1\x00" + b"".join(struct.pack("<Q",len(x)) + x for x in materials))
    expected = fixture["expected"]
    require(digest == expected["resource_proof_sha256"], "Image proof source fingerprint differs")
    args4, italic = fonts[:-1], fonts[-1]
    root = {
        "wire": set(wire),
        "flags": ["--certify-static", "--fixed-first-frame", "--standards-body-flow",
                  "--document-path", html_path, "--capture-origin", origin, "--capture-sheet", css_path,
                  "--capture-react-stock-fonts", *args4, "--capture-react-stock-italic", italic,
                  "--capture-react-terminal-image-envelope", "--capture-image-input", digest,
                  *[part for path in intents for part in ("--expect-image-unavailable", path)]],
    }
    assets = {html_path: ("text/html; charset=utf-8", doc), css_path: ("text/css", css)}
    # These limits affect this replay process and its child alone.
    resource.setrlimit(resource.RLIMIT_STACK, (8 * 1024 * 1024, 8 * 1024 * 1024))
    resource.setrlimit(resource.RLIMIT_CORE, (0, 0))
    transcript = [[html_path, 200], [css_path, 200], *[[x, 404] for x in wire]]
    nominal = ["--viewport", "1280", "800"]
    run, visits = observe(native, root, assets, nominal)
    require(run.returncode == 0, "Initial frame refused: " + run.stderr.decode(errors="replace"))
    require(visits == transcript, "Initial HTTP outcome sequence differs")
    require(sha(run.stdout) == expected["native_json_sha256"], f"Initial native JSON differs: {sha(run.stdout)}")
    envelope = json.loads(run.stdout)
    require(envelope["schema"] == "zig-styled-browser/1" and envelope["viewport"] == {"width":1280,"height":800},
            "Wrong output schema/viewport")
    require(envelope["certificate"]["document_sha256"] == fixture["html"]["sha256"] and
            envelope["body_geometry"]["height"] == expected["document_height"] and envelope["actions"] == [],
            "Source, extent or action certificate changed")
    svg = envelope["svg"].encode()
    require(svg.lstrip().startswith(b"<svg") and svg.rstrip().endswith(b"</svg>") and sha(svg) == expected["svg_sha256"],
            f"SVG first frame differs: {sha(svg)}")

    negatives = {}
    for label, options in (("scroll", [*nominal, "--scroll", "128"]), ("width", ["--viewport", "1024", "800"]),
                           ("dark", [*nominal, "--preferred-color-scheme", "dark"])):
        check, seen = observe(native, root, assets, options)
        require(check.returncode > 0 and not check.stdout and seen in ([], transcript[:1], transcript[:2], transcript),
                f"{label} did not refuse atomically")
        negatives[label] = {"exit": check.returncode, "stdout_bytes": 0, "request_count": len(seen)}
    # Do not publish a frame until every scope check and expected fingerprint passes.
    args.out.mkdir()
    (args.out / "frame.svg").write_bytes(svg)
    (args.out / "frame.json").write_bytes(run.stdout)
    receipt = {"native_sha256": sha(native.read_bytes()), "native_json_sha256": sha(run.stdout), "svg_sha256": sha(svg),
               "requests": visits, "body_height": expected["document_height"], "initial_viewport": [1280, 800],
               "atomic_refusals": negatives, "stack_bytes": resource.getrlimit(resource.RLIMIT_STACK)}
    (args.out / "receipt.json").write_text(json.dumps(receipt, indent=2) + "\n")
    print("Unchanged react.dev first frame; 41 exact loopback outcomes and 3 atomic refusals")


if __name__ == "__main__":
    main()
