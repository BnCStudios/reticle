#!/usr/bin/env python3
"""Run the sandboxed Chromium oracle and compare the detached Zig witness."""
import argparse
import hashlib
from html import unescape
import json
from pathlib import Path
import re
import subprocess

from PIL import Image


def sha(data):
    return hashlib.sha256(data).hexdigest()


def require(condition, label):
    if not condition:
        raise RuntimeError(label)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("chromium", type=Path)
    parser.add_argument("out", type=Path, help="build.sh output directory")
    args = parser.parse_args()
    chrome, out = args.chromium.resolve(), args.out.resolve()
    root = Path(__file__).resolve().parent
    reference = root / "reference.html"
    expected_fixture = (root / "expected.json").read_bytes()
    chrome_sha = sha(chrome.read_bytes())
    require(chrome_sha == "b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614", "unexpected Chromium")
    require(sha(reference.read_bytes()) == "46703e4568a074b647431bb979f8f126e4c25a9fbf54d14a55119fdb66c5168f", "unexpected fixture")
    require(sha(expected_fixture) == "2a0f8a3c0c321ee241f8d15536c3fe2cdeec8a245c085ad07221b9aad861c8d7", "unexpected observations")

    def run(label, flag, page):
        cmd = [str(chrome), "--headless", "--disable-background-networking", "--no-first-run",
               "--no-default-browser-check", "--disable-sync", "--force-device-scale-factor=1",
               f"--user-data-dir={out / ('profile-' + label)}", "--window-size=400,160", flag, page.as_uri()]
        proc = subprocess.run(cmd, text=True, capture_output=True, check=True, timeout=45)
        return proc.stdout

    dom = run("reference", "--dump-dom", reference)
    found = re.search(r'<pre id="observations">(.*?)</pre>', dom)
    require(found is not None, "Chromium observations absent")
    observed = json.loads(unescape(found[1]))
    require(observed == json.loads(expected_fixture), "Chromium dynamic replay disagrees with frozen reference")

    # A script-free derivative of the exact owned markup; reapply the same
    # explicit width and border/padding used by the reference transaction.
    # Captures are separate static states and avoid including the reporting pre.
    static = reference.read_text().split('<pre id="observations">', 1)[0]
    hashes = {}
    for padded in (0, 1):
        for step in (0, 1):
            label = f"{padded}-{step}"
            shot = out / f"{label}.png"
            page = out / f"{label}.html"
            row = (668 + 80 * padded + step) / 4
            host = "#host{border-inline:2px solid black;padding-inline:4px;}" if padded else ""
            page.write_text(static + f"<style>#row{{width:{row}px;}}{host}</style>\n")
            run(label, f"--screenshot={shot}", page)
            with Image.open(shot) as image:
                require(image.size == (400, 160), f"viewport mismatch: {label}")
                hashes[padded, step] = sha(image.convert("RGB").tobytes())

    rows = [line.split("\t") for line in (out / "native.tsv").read_text().splitlines()]
    require(len(rows) == 8, "missing native transactions")
    verified = []
    for k, fields in enumerate(rows):
        padded, step, seq, content, border, left, right = map(int, fields[:7])
        paint, inside, neighbor, digest, evaluations, changes = fields[7:]
        require(padded == k // 4 and seq == k % 4 + 1 and step == (k % 4 == 1), "incorrect native sequence")
        ref = observed[padded * 3 + min(k % 4, 2)]
        require((content, border, left, right) == (ref["containerContentPx64"], ref["hostBorderPx64"], ref["contentLeftPx64"], ref["neighborLeftPx64"]), f"CSS geometry mismatch at {k}")
        require((inside, neighbor) == (ref["insideHit"], ref["neighborHit"]), f"hit mismatch at {k}")
        require((paint, ref["paint"]) == (("lime", "rgb(0, 255, 0)") if step else ("red", "rgb(255, 0, 0)")), f"color mismatch at {k}")
        require(digest == hashes[padded, step], f"full RGB mismatch at {k}")
        wanted = int(seq in (2, 3))
        require(int(evaluations) == int(changes) == wanted, f"dirty query mismatch at {k}")
        verified.append({"padded": bool(padded), "seq": seq, "contentPx64": content, "rgb_sha256": digest,
                         "insideHit": inside, "neighborHit": neighbor, "dirty_evaluations": wanted})
    results = {"scope": "authored detached lab, not production or WPT", "chromium_sha256": chrome_sha,
               "authored_dynamic_observations": len(observed), "independent_static_chromium_captures": len(hashes),
               "native_frames_verified": len(verified), "transactions": verified}
    print(json.dumps(results, indent=2, sort_keys=True))


if __name__ == "__main__":
    main()
