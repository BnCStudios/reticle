"""Print live size and owning verification step; file size is informational."""
from pathlib import Path

TARGETS = {"bigint.zig":"test-bigint", "vm.zig":"test-js-core",
           "cli.zig":"test-js-core", "freestanding.zig":"audit"}
for path in sorted(Path("src").glob("*.zig")):
    lines = path.read_text().splitlines()
    tests = sum(line.startswith("test ") for line in lines)
    print(f"{path}: {TARGETS.get(path.name,'unmapped')}, {len(lines)} lines, {tests} test blocks")
