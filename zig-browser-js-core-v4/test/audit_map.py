"""Print live size and owning verification step; file size is informational."""
from pathlib import Path

TARGETS = {"bigint.zig":"test-bigint", "byte_hex.zig":"test-byte-hex", "byte_base64.zig":"test-byte-base64", "vm.zig":"test-js-core",
           "cli.zig":"test-js-core", "freestanding.zig":"audit", "number_text.zig":"test-number-text"}
for path in sorted(Path("src").glob("*.zig")):
    lines = path.read_text().splitlines()
    tests = sum(line.startswith("test ") for line in lines)
    print(f"{path}: {TARGETS.get(path.name,'unmapped')}, {len(lines)} lines, {tests} test blocks")
