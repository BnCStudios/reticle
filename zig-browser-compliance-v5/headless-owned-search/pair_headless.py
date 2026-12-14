#!/usr/bin/env python3
"""One bounded authored pure-agent run; never a generic browser harness.

This supervisor must be launched separately under the approved guard. It
binds a fresh IPv4 loopback listener and invokes an exact pinned binary,
uses only the sealed phase sequence, and preserves raw stdout, stderr,
commands, and server-observed requests. It never claims a GUI/pixel readback.
"""
import argparse
import hashlib
import http.server
import json
import os
from pathlib import Path
import re
import resource
import selectors
import socket
import stat
import subprocess
import threading
import time

PLAN_SHA = "1aeec8f6f0794e03d55f65409aa8c9383616c4214e6aba7abe493436a1c89a1a"
HERE = Path(__file__).resolve().parent
DEFAULT_PLAN = HERE / "pilot-expected.json"
START = "/start"
STYLE = "/theme.css"
RESULT = "/results?q=cafe+%26+tea%2B%3F&go=search"
FILES = {
    "named.html": "6376b1f909c6b5d210d49f697e5092e5d87c6c2f407ec4426657ba8fb35c9a4a",
    "results.html": "c70f05e6c76e11f02b05e403e7a28015de5e8eb4dbbdd5fcbaccd75bdf4c26f9",
    "theme.css": "785612eb8214e34f5ca89db506a7c4e4e6ebf5f3a1930c80eadc79fe65e57792",
}
FONTS = (
    "89c3c497f618fdaa0b2d1e98fef93582f28c71debd2c4a8cdf41f190ced2909d",
    "e83493c945848ecd4a9ad0f6d19164541a0d3e23a9c952304a00a46e00272ac5",
)
ORDER = [START, STYLE, RESULT, STYLE, START, STYLE, RESULT, STYLE]
HASH = re.compile("[a-f0-9]{64}", re.ASCII)
NONCE = re.compile("[a-f0-9]{32}", re.ASCII)
STATE_KEYS = frozenset((
    "kind", "operation", "input_origin", "revision", "surface_nonce", "path", "document_sha256",
    "field_stable_id", "submitter_stable_id", "value", "focused", "value_missing", "back", "forward",
    "frame_json_sha256", "bgra_sha256", "native_glyph_coverage_samples", "tape_instances", "tape_events", "error",
))
CASE_LIMIT = 120.0
STEP_LIMIT = 15.0
STREAM_LIMIT = 128 * 1024
LINE_LIMIT = 4 * 1024

class Mismatch(Exception):
    pass

class Abnormal(Exception):
    pass

def need(condition, why):
    if not condition:
        raise Mismatch(why)

def sha(data):
    return hashlib.sha256(data).hexdigest()

def encoded(obj):
    return json.dumps(obj, separators=(",", ":"), sort_keys=True, allow_nan=False).encode("ascii") + b"\n"

def unique(pairs):
    answer = {}
    for name, value in pairs:
        if name in answer:
            raise ValueError("duplicate JSON key")
        answer[name] = value
    return answer

def regular(path):
    need(path.is_absolute() and path.resolve(strict=True) == path, ("noncanonical path", str(path)))
    st = path.stat()
    need(stat.S_ISREG(st.st_mode), ("not a regular file", str(path)))
    return st

def pinned(path, digest, limit):
    st = regular(path)
    need(st.st_size <= limit, ("fixture capacity", path.name))
    data = path.read_bytes()
    need(sha(data) == digest, ("byte pin", path.name))
    return data

def binary_id(path, expected):
    s = regular(path)
    need(HASH.fullmatch(expected) is not None and s.st_size <= 128 * 1024 * 1024 and
         os.access(path, os.X_OK), "exact bounded executable identity")
    with path.open("rb") as binary:
        need(binary.read(4) == b"\x7fELF", "expected native ELF")
        binary.seek(0)
        digest = hashlib.file_digest(binary, "sha256").hexdigest()
    need(digest == expected, "unexpected binary identity")
    return (s.st_dev, s.st_ino, s.st_size, s.st_mtime_ns, digest)

class RouteState:
    def __init__(self, routes, ledger):
        self.routes = routes
        self.ledger = ledger
        self.records = []
        self.lock = threading.Lock()
        self.unexpected = False

    def record(self, row):
        self.records.append(row)
        # No unbounded header/body logs, even for unexpected traffic.
        if len(self.records) <= len(ORDER) + 1:
            self.ledger.write(encoded(row))
            self.ledger.flush()

    def check(self, count):
        with self.lock:
            got = list(self.records)
            need(not self.unexpected and len(got) == count and
                 all(r["method"] == "GET" and r["target"] == p and r["status"] == 200 and
                     r["response_sha256"] == sha(self.routes[p][1])
                     for r, p in zip(got, ORDER)), ("request ledger differs", count, got[:9]))
            return got

class LocalServer(http.server.HTTPServer):
    timeout = 1.0

    def get_request(self):
        sock, addr = super().get_request()
        sock.settimeout(2.0)
        if addr[0] != "127.0.0.1":
            sock.close()
            raise OSError("outside loopback")
        return sock, addr

    def handle_error(self, request, client_address):
        del request, client_address
        with self.state.lock:
            self.state.unexpected = True

class Handler(http.server.BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def log_message(self, *args):
        del args

    def plain(self, code, body):
        self.close_connection = True
        self.send_response_only(code)
        self.send_header("Connection", "close")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        if body:
            self.wfile.write(body)
            self.wfile.flush()

    def send_error(self, code, message=None, explain=None):
        del message, explain
        with self.server.state.lock:
            self.server.state.unexpected = True
            if len(self.server.state.records) <= len(ORDER):
                self.server.state.record({"method": "other", "target": "refused", "status": code, "response_sha256": None})
        self.plain(code, b"")

    def do_GET(self):
        state = self.server.state
        with state.lock:
            i = len(state.records)
            expect_host = f"127.0.0.1:{self.server.server_port}"
            if (i >= len(ORDER) or self.path != ORDER[i] or
                self.headers.get_all("Host") != [expect_host] or
                self.headers.get("Transfer-Encoding") is not None or
                self.headers.get("Content-Length") not in (None, "0")):
                state.unexpected = True
                if i <= len(ORDER):
                    state.record({"method": "GET", "target": "refused", "status": 404, "response_sha256": None})
                self.plain(404, b"")
                return
            mime, body = state.routes[self.path]
            self.close_connection = True
            self.send_response_only(200)
            self.send_header("Content-Type", mime)
            self.send_header("Content-Length", str(len(body)))
            self.send_header("Connection", "close")
            self.end_headers()
            self.wfile.write(body)
            self.wfile.flush()
            state.record({"method": "GET", "target": self.path, "status": 200, "response_sha256": sha(body)})

class Duplex:
    def __init__(self, process, duration, stdout, stderr, commands):
        self.process = process
        self.limit = time.monotonic() + duration
        self.raw = {"stdout": stdout, "stderr": stderr}
        self.commands = commands
        self.totals = {"stdout": 0, "stderr": 0}
        self.out = bytearray()
        self.ready = selectors.DefaultSelector()
        for name in self.raw:
            stream = getattr(process, name)
            os.set_blocking(stream.fileno(), False)
            self.ready.register(stream, selectors.EVENT_READ, name)

    def pump(self, deadline):
        remaining = deadline - time.monotonic()
        if remaining <= 0 or not self.ready.get_map():
            raise Abnormal("native stream timeout or premature EOF")
        events = self.ready.select(remaining)
        if not events:
            raise Abnormal("native stream readiness deadline")
        for ent, _ in events:
            name = ent.data
            try:
                chunk = os.read(ent.fd, 4096)
            except BlockingIOError:
                continue
            if not chunk:
                self.ready.unregister(ent.fileobj)
                continue
            self.totals[name] += len(chunk)
            if self.totals[name] > STREAM_LIMIT:
                raise Abnormal("native stream byte bound")
            self.raw[name].write(chunk)
            self.raw[name].flush()
            if name == "stderr":
                raise Abnormal("unexpected native stderr")
            self.out.extend(chunk)

    def state(self, cmd=None):
        if cmd is not None:
            raw = encoded(cmd)
            self.commands.write(raw)
            self.commands.flush()
            sent = self.process.stdin.write(raw)
            if sent != len(raw):
                raise Abnormal("short admitted command write")
        deadline = min(self.limit, time.monotonic() + STEP_LIMIT)
        while b"\n" not in self.out:
            if len(self.out) > LINE_LIMIT:
                raise Abnormal("oversized response")
            self.pump(deadline)
        n = self.out.index(b"\n")
        if n > LINE_LIMIT:
            raise Abnormal("oversized response")
        prefix = bytes(self.out[:n])
        del self.out[:n + 1]
        try:
            row = json.loads(prefix, object_pairs_hook=unique)
        except (ValueError, UnicodeError) as err:
            raise Abnormal("invalid native JSON") from err
        need(isinstance(row, dict) and set(row) == STATE_KEYS, "native state schema")
        return row

    def finish(self):
        self.process.stdin.close()
        deadline = min(self.limit, time.monotonic() + 8)
        while self.ready.get_map():
            self.pump(deadline)
        if self.out or self.process.wait(timeout=max(0.01, deadline - time.monotonic())) != 0:
            raise Abnormal("unexpected native teardown")

def required_hex(h, regexp=HASH):
    return isinstance(h, str) and regexp.fullmatch(h) is not None

def validate_state(state, wanted, index):
    for key in ("revision", "path", "document_sha256", "field_stable_id", "submitter_stable_id",
                "value", "focused", "value_missing", "back", "forward", "error"):
        need(type(state[key]) is type(wanted[key]) and state[key] == wanted[key], ("state", wanted["name"], key))
    need(state["kind"] == "state" and state["input_origin"] == "semantic-api" and
         state["operation"] == ("initial" if index == 0 else "request"), ("wire origin", index))
    need(required_hex(state["surface_nonce"], NONCE) and int(state["surface_nonce"], 16) != 0, "lease nonce")
    for key in ("frame_json_sha256", "bgra_sha256"):
        need(required_hex(state[key]), ("render digest", key))
    for key in ("native_glyph_coverage_samples", "tape_instances", "tape_events"):
        need(type(state[key]) is int and 0 <= state[key] <= 1_000_000, ("native receipt", key))
    need(state["native_glyph_coverage_samples"] > 0 and state["tape_events"] > 0, "no typed native glyph evidence")

def lease(cmd, state, role=None, value=None):
    result = {"command": cmd, "revision": state["revision"], "nonce": state["surface_nonce"]}
    if role:
        result["stable_id"] = state[role + "_stable_id"]
    if value is not None:
        result["value"] = value
    return result

def phase_command(wanted, cur, observed):
    name = wanted["name"]
    if name in ("focus", "recover-focus"):
        return lease("focus", cur, "field")
    if name in ("required-no-request", "submit"):
        return lease("submit", cur, "submitter")
    if name.startswith("type-") or name in ("stale-edit-backspace", "stale-edit-restore", "edit-keeps-frozen-forward"):
        return lease("fill", cur, "field", wanted["value"])
    if name == "stale-submitter":
        return lease("submit", observed["type-12"], "submitter")
    if name in ("back", "forward-frozen-original"):
        return lease("back" if name == "back" else "forward", cur)
    raise Mismatch(("unexpected sealed step", name))

def drive(replay, plan, state):
    expected = plan["states"]
    seen = {}
    checks = []
    current = None
    for i, want in enumerate(expected):
        name = want["name"]
        cmd = None if i == 0 else phase_command(want, current, seen)
        before_wire = None if i == 0 else state.check(expected[i - 1]["request_count"])
        got = replay.state(cmd)
        validate_state(got, want, i)
        wire = state.check(want["request_count"])
        if current is not None:
            need(got["surface_nonce"] == current["surface_nonce"], ("nonce drift", name))
        if name == "stale-submitter":
            need(cmd["revision"] < current["revision"] and cmd["stable_id"] == current["submitter_stable_id"], "not an actual old same-control lease")
            need(all(got[k] == current[k] for k in STATE_KEYS - {"operation", "error"}) and wire == before_wire,
                 "stale changed current state, native frame, or wire")
        seen[name] = got
        current = got
        checks.append({"name": name, "revision": got["revision"], "request_count": len(wire), "error": got["error"]})
    def equal_frame(a, b):
        return all(seen[a][k] == seen[b][k] for k in ("frame_json_sha256", "bgra_sha256"))
    need(equal_frame("load", "focus") and equal_frame("focus", "required-no-request"), "logical focus changed unproved pixels")
    need(equal_frame("type-12", "stale-edit-restore") and equal_frame("type-12", "back"), "exact input pixel/frame restore")
    need(equal_frame("submit", "forward-frozen-original"), "frozen result frame changed")
    need(not equal_frame("load", "type-12") and not equal_frame("type-12", "submit") and
         not equal_frame("type-12", "stale-edit-backspace"), "actual form and result paint did not change")
    replay.finish()
    return checks, state.check(len(ORDER))

def run(args):
    before = binary_id(args.native, args.native_sha256)
    plan_b = pinned(args.plan, PLAN_SHA, 128 * 1024)
    plan = json.loads(plan_b)
    need(plan["state"] == "requirements-only-not-run" and plan["viewport"] == [420, 260] and
         plan["requests"] == [["GET", path] for path in ORDER] and len(plan["states"]) == 23,
         "exact sealed ordinary phase shape")
    assets = {name: pinned(args.fixture / name, pin, 256 * 1024) for name, pin in FILES.items()}
    pinned(args.regular, FONTS[0], 1024 * 1024)
    pinned(args.bold, FONTS[1], 1024 * 1024)
    if args.require_loopback_namespace:
        need({name for _, name in socket.if_nameindex()} <= {"lo"}, "loopback-only namespace required")
    resource.setrlimit(resource.RLIMIT_CORE, (0, 0))
    args.evidence.mkdir(mode=0o700)
    paths = {k: args.evidence / (k + ext) for k, ext in
             (("stdout", ".ndjson"), ("stderr", ".log"), ("commands", ".ndjson"), ("http", ".ndjson"))}
    result = None
    try:
        with paths["stdout"].open("xb") as stdout, paths["stderr"].open("xb") as stderr, paths["commands"].open("xb") as commands, paths["http"].open("xb") as http:
            routes = {START: ("text/html; charset=utf-8", assets["named.html"]),
                      RESULT: ("text/html; charset=utf-8", assets["results.html"]),
                      STYLE: ("text/css; charset=utf-8", assets["theme.css"])}
            with LocalServer(("127.0.0.1", 0), Handler) as server:
                server.state = RouteState(routes, http)
                thread = threading.Thread(target=server.serve_forever, kwargs={"poll_interval": 0.025}, daemon=True)
                thread.start()
                try:
                    child = subprocess.Popen([str(args.native), str(server.server_port), str(args.regular), str(args.bold)],
                        env={"PATH":"/usr/bin:/bin","LANG":"C.UTF-8","LC_ALL":"C.UTF-8","HOME":str(args.evidence),"TZ":"UTC"},
                        cwd=args.evidence, stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE,
                        close_fds=True, bufsize=0)
                    replay = Duplex(child, CASE_LIMIT, stdout, stderr, commands)
                    try:
                        checks, wire = drive(replay, plan, server.state)
                        result = dict(checkpoints=checks, actual_accepted_requests=wire)
                    finally:
                        if child.poll() is None:
                            child.kill()
                            child.wait(timeout=4)
                        replay.ready.close()
                        for name in ("stdin", "stdout", "stderr"):
                            stream = getattr(child, name)
                            if not stream.closed:
                                stream.close()
                finally:
                    server.shutdown()
                    thread.join(timeout=3)
                    if thread.is_alive():
                        raise Abnormal("loopback server did not exit")
        need(binary_id(args.native, args.native_sha256) == before, "binary changed during evidence")
    except (Mismatch, Abnormal, OSError, subprocess.SubprocessError) as err:
        (args.evidence / "stopped.json").write_bytes(encoded({
            "kind": "comparison-rejected" if isinstance(err, Mismatch) else "unexpected-process-or-resource-result",
            "detail": str(err), "native_sha256": args.native_sha256, "retry": False, "counts": False,
        }))
        raise
    need(result is not None, "missing exact result")
    receipt = {"schema":"browser2dot0/pinned-authored-pure-agent-headless/1",
               "scope":"headless-actor-native-paint-digests-and-real-loopback-requests",
               "native_sha256":args.native_sha256, "plan_sha256":PLAN_SHA, "files":FILES, "fonts":FONTS,
               "counts":{"checkpoints":23,"committed_revisions":22,"requests":8,"stale":1},
               "raw_sha256":{k:sha(p.read_bytes()) for k,p in paths.items()},
               "wayland_executed":False, "independent_pixel_readback":False,
               "allowed_supervisor_destination":"127.0.0.1 ephemeral",
               "loopback_only_network_namespace_checked":args.require_loopback_namespace,
               "site_or_standard_credit":0, **result}
    with (args.evidence / "complete.json").open("xb") as out:
        out.write(encoded(receipt))

def main():
    p = argparse.ArgumentParser()
    p.add_argument("--native", type=Path, required=True)
    p.add_argument("--native-sha256", required=True)
    p.add_argument("--fixture", type=Path, required=True)
    p.add_argument("--regular", type=Path, required=True)
    p.add_argument("--bold", type=Path, required=True)
    p.add_argument("--evidence", type=Path, required=True)
    p.add_argument("--plan", type=Path, default=DEFAULT_PLAN)
    p.add_argument("--require-loopback-namespace", action="store_true")
    args = p.parse_args()
    need(args.evidence.is_absolute() and args.evidence.parent.resolve(strict=True) == args.evidence.parent,
         "fresh evidence directory requires an absolute canonical parent")
    run(args)

if __name__ == "__main__":
    main()
