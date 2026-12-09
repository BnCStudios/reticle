"""Transactional local fixture controller; no arbitrary URL, command or HTML."""
from dataclasses import dataclass
import json
import os
from pathlib import Path
import re
import selectors
import signal
import subprocess
import sys
import time

WORKER = Path(__file__).resolve().with_name("worker.py")
MAX_OUTPUT = 8192
MAX_NODES = 128
TIME_LIMIT = 2.0
FIXTURES = frozenset(("reading-room", "garden-room", "bad-document"))
RESULT_LABELS = frozenset(("before-request", "after-reply", None))
VALID_KINDS = frozenset(("root", "container", "text", "heading", "paragraph", "button", "section", "link"))


class Rejected(Exception):
    pass


@dataclass(frozen=True)
class Commit:
    generation: int
    fixture: str
    payload: bytes


@dataclass(frozen=True)
class Outcome:
    code: str
    worker_status: int | None


def distinct_pairs(pairs):
    result = {}
    for key, value in pairs:
        if key in result:
            raise Rejected()
        result[key] = value
    return result


def validated_payload(payload):
    view = json.loads(payload.decode("utf-8"), object_pairs_hook=distinct_pairs)
    if type(view) is not dict or set(view) != {"schema", "generation", "nodes"}:
        raise Rejected()
    for key in ("schema", "generation"):
        if type(view[key]) is not int or view[key] != 1:
            raise Rejected()
    nodes = view["nodes"]
    if type(nodes) is not list or not 1 <= len(nodes) <= MAX_NODES:
        raise Rejected()
    ids = set()
    for index, node in enumerate(nodes):
        if type(node) is not dict or set(node) != {"kind", "parent", "text", "action", "disabled"}:
            raise Rejected()
        kind, parent, label, action, disabled = (node[k] for k in ("kind", "parent", "text", "action", "disabled"))
        if type(kind) is not str or kind not in VALID_KINDS or type(label) is not str or len(label) > 256:
            raise Rejected()
        if type(disabled) is not bool:
            raise Rejected()
        if index == 0:
            if kind != "root" or parent is not None:
                raise Rejected()
        elif kind == "root" or type(parent) is not int or not 0 <= parent < index:
            raise Rejected()
        if action is not None:
            if kind != "button" or type(action) is not int or not 0 < action <= 0xFFFFFFFF or action in ids:
                raise Rejected()
            ids.add(action)
    # Store immutable bytes, not a mutable document object held by the caller.
    return json.dumps(nodes, ensure_ascii=True, separators=(",", ":")).encode("ascii")


class DeadlineReader:
    def __init__(self, stream, deadline):
        self.stream = stream
        self.deadline = deadline
        self.pending = bytearray()

    def timeout(self):
        remaining = self.deadline - time.monotonic()
        if remaining <= 0:
            raise TimeoutError()
        return remaining

    def poll(self):
        with selectors.DefaultSelector() as sel:
            sel.register(self.stream, selectors.EVENT_READ)
            if not sel.select(self.timeout()):
                raise TimeoutError()
        self.timeout()
        return os.read(self.stream.fileno(), min(4096, MAX_OUTPUT + 32 - len(self.pending)))

    def extend(self):
        if len(self.pending) >= MAX_OUTPUT + 32:
            raise Rejected()
        chunk = self.poll()
        if not chunk:
            raise Rejected()
        self.pending.extend(chunk)

    def line(self):
        while b"\n" not in self.pending:
            if len(self.pending) >= 32:
                raise Rejected()
            self.extend()
        index = self.pending.index(b"\n") + 1
        if index > 32:
            raise Rejected()
        return self.take(index)

    def take(self, size):
        while len(self.pending) < size:
            self.extend()
        result = bytes(self.pending[:size])
        del self.pending[:size]
        return result

    def require_eof(self):
        if self.pending or self.poll():
            raise Rejected()


def stop_group(process):
    if process.returncode is not None:
        return process.returncode
    try:
        os.killpg(process.pid, signal.SIGKILL)
    except ProcessLookupError:
        pass
    return process.wait(timeout=1)


class Controller:
    def __init__(self):
        self.current = None

    def load(self, fixture, *, fault=None):
        if type(fixture) is not str or fixture not in FIXTURES or (fault is not None and type(fault) is not str) or fault not in RESULT_LABELS:
            return Outcome("unavailable", None)
        try:
            process = subprocess.Popen(
                [sys.executable, "-I", "-B", str(WORKER)],
                env={"LANG": "C"}, stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                stderr=subprocess.DEVNULL, start_new_session=True, bufsize=0,
            )
        except OSError:
            return Outcome("unavailable", None)
        reader = DeadlineReader(process.stdout, time.monotonic() + TIME_LIMIT)
        try:
            if reader.line() != b"ready\n":
                raise Rejected()
            if fault == "before-request":
                return Outcome("terminated-before-request", stop_group(process))
            process.stdin.write(fixture.encode("ascii") + b"\n")
            header = reader.line()
            match = re.fullmatch(rb"data ([1-9][0-9]{0,3})\n", header)
            if match is None or (size := int(match[1])) > MAX_OUTPUT:
                raise Rejected()
            payload = reader.take(size)
            if fault == "after-reply":
                return Outcome("terminated-after-reply", stop_group(process))
            candidate = validated_payload(payload)
            process.stdin.write(b"finish\n")
            process.stdin.close()
            if reader.line() != b"end\n":
                raise Rejected()
            reader.require_eof()
            status = process.wait(timeout=reader.timeout())
            if status != 0:
                raise Rejected()
            generation = self.current.generation + 1 if self.current else 1
            self.current = Commit(generation, fixture, candidate)
            return Outcome("published", status)
        except (Rejected, TimeoutError, subprocess.TimeoutExpired, OSError, ValueError, RecursionError):
            return Outcome("rejected", stop_group(process))
        finally:
            if process.poll() is None:
                stop_group(process)
            process.stdin.close()
            process.stdout.close()


def main(argv):
    if argv != ["demo"]:
        print("Usage: python3 -B controller.py demo", file=sys.stderr)
        return 2
    controller = Controller()

    def generation():
        return controller.current.generation if controller.current else 0

    transitions = []
    for fixture, fault in [
        ("reading-room", None), ("garden-room", "before-request"),
        ("garden-room", "after-reply"), ("bad-document", None),
        ("garden-room", None),
    ]:
        before = controller.current
        prior_generation = generation()
        result = controller.load(fixture, fault=fault)
        expected = {
            "before-request": "terminated-before-request",
            "after-reply": "terminated-after-reply",
        }.get(fault, "rejected" if fixture == "bad-document" else "published")
        if result.code != expected or (fault is not None and result.worker_status != -signal.SIGKILL):
            return 1
        if expected != "published" and controller.current is not before:
            return 1
        if expected == "published" and generation() != prior_generation + 1:
            return 1
        transitions.append({
            "fixture": fixture, "outcome": result.code, "generation": generation(),
            "worker_status": result.worker_status,
        })
    current = controller.current
    print(json.dumps({
        "schema": 1, "transitions": transitions,
        "current": {"fixture": current.fixture, "generation": current.generation,
                    "nodes": json.loads(current.payload)},
    }))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
