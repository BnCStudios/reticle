"""Trusted Linux-only worker for a fixed local fixture snapshot executable."""
from pathlib import Path
import resource
import subprocess
import sys

BINARY = Path(__file__).resolve().parent / "out/bin/zig-live-form"
MAX_OUTPUT = 8192
FIXTURES = {
    b"reading-room\n": b"<main><h2>Reading room</h2><button>Confirm</button></main>",
    b"garden-room\n": b"<main><h2>Garden room</h2><button>Continue</button></main>",
    b"bad-document\n": b"<button>",
}


def limit_resources():
    for key, limit in (
        (resource.RLIMIT_CPU, 2),
        (resource.RLIMIT_AS, 256 << 20),
        (resource.RLIMIT_NOFILE, 32),
        (resource.RLIMIT_CORE, 0),
        (resource.RLIMIT_FSIZE, 0),
    ):
        resource.setrlimit(key, (limit, limit))


def emit(data):
    sys.stdout.buffer.write(data)
    sys.stdout.buffer.flush()


def main():
    limit_resources()
    emit(b"ready\n")
    key = sys.stdin.buffer.readline(33)
    source = FIXTURES.get(key)
    if source is None:
        return 2
    with subprocess.Popen(
        [str(BINARY), "snapshot"], stdin=subprocess.PIPE, stdout=subprocess.PIPE,
        stderr=subprocess.DEVNULL, env={"LANG": "C"},
    ) as child:
        child.stdin.write(source)
        child.stdin.close()
        payload = child.stdout.read(MAX_OUTPUT + 1)
        if len(payload) > MAX_OUTPUT:
            child.kill()
            return 3
        if child.wait() != 0 or not payload:
            return 3
    emit(b"data " + str(len(payload)).encode("ascii") + b"\n" + payload)
    if sys.stdin.buffer.readline(17) != b"finish\n":
        return 4
    emit(b"end\n")
    return 0


if __name__ == "__main__":
    try:
        sys.exit(main())
    except (OSError, ValueError):
        sys.exit(5)
