from pathlib import Path


def target(path):
    match path.as_posix():
        case "src/main.zig":
            return "zig build test-loopback"
        case "tests/socket_test.py":
            return "zig build test-loopback"
        case "tests/audit_map.py":
            return "zig build audit-map"
        case _:
            return "unmapped"


for directory in ("src", "tests"):
    for path in sorted(Path(directory).rglob("*")):
        if path.is_file() and path.suffix in {".zig", ".py"}:
            count = len(path.read_text(encoding="utf-8").splitlines())
            print(f"{path} · {count} lines · {target(path)}")
