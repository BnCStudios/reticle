"""Generate a saved proof from the same actual CLI and fixture as the tests."""
import json
from pathlib import Path
import sys

from loopback import PAGE as BASE_PAGE, exchange

PAGE = BASE_PAGE.replace(b".ready{color:#123456}", b".ready{color:#123456;width:168px;height:38px}")


def main():
    if len(sys.argv) != 2:
        raise SystemExit("usage: tests/demo.py PATH_TO_ZIG_STYLED_BROWSER OUTPUT_DIRECTORY")
    output = Path(sys.argv[1])
    code, data, error = exchange(PAGE)
    if code:
        raise SystemExit(error.decode())
    snapshot = json.loads(data)
    output.mkdir(parents=True, exist_ok=True)
    (output / "fixture.html").write_bytes(PAGE)
    (output / "human-view.svg").write_text(snapshot.pop("svg"), encoding="utf-8")
    (output / "agent-view.json").write_text(json.dumps(snapshot, indent=2) + "\n", encoding="utf-8")


if __name__ == "__main__":
    main()
