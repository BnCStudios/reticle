#!/usr/bin/env python3
"""Run gate fault injections against an authentic linked ten-site replay."""
from copy import deepcopy
from pathlib import Path
from tempfile import TemporaryDirectory
import argparse
import json
import shutil

from PIL import Image

from gate import CHROMIUM_SHA, TARGET, VIEW, digest, verify


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for name in ("manifest", "receipt", "frames"):
        parser.add_argument("--" + name, type=Path, required=True)
    args = parser.parse_args()
    manifest = args.manifest.read_bytes()
    receipt = json.loads(args.receipt.read_bytes())
    renderer = receipt["renderer_sha256"]
    dashboard = next(i for i, r in enumerate(receipt["results"]) if "getbootstrap.com" in r["url"])

    def run(frames, transform=lambda _: None, want=None, m=manifest, binary=renderer):
        variant = deepcopy(receipt)
        transform(variant)
        try:
            result = verify(m, json.dumps(variant).encode(), frames, binary)
        except ValueError as error:
            if want and want in str(error):
                return
            raise
        if want:
            raise AssertionError(f"accepted tampering: {want}")
        if result["target"] != TARGET or result["native_nonblank"] != 1 or result["target_met"]:
            raise AssertionError("fixture must remain the known 1/10 baseline")

    def linked(data):
        return data["results"][dashboard]["linked_replay"]

    run(args.frames)
    run(args.frames, want="manifest is not pinned", m=manifest + b" ")
    run(args.frames, want="not the replay renderer", binary=CHROMIUM_SHA)
    run(args.frames, lambda r: r["results"][dashboard].update(url="https://example.org/"),
        "substituted an original URL")
    run(args.frames, lambda r: r["results"][dashboard].update(main_html_sha256="0" * 64),
        "original HTML hash differs")
    run(args.frames, lambda r: linked(r)["css_response_sha256"].clear(), "stylesheet bytes or routes differ")
    run(args.frames, lambda r: linked(r)["chromium"].update(scripts_enabled=True), "unexpected reference browser profile")
    run(args.frames, lambda r: linked(r)["native"].update(status="rejected", exit=1), "failed render emitted a frame")
    run(args.frames, lambda r: r.update(nonblank_linked_frames=4), "replay totals differ")
    run(args.frames, lambda r: linked(r).update(rgb_difference_pixels=0), "recorded visual diff differs")

    with TemporaryDirectory(prefix="visual-gate-controls-") as d:
        out = Path(d)
        for pic in args.frames.glob("*.png"):
            shutil.copyfile(pic, out / pic.name)
        extra = out / "native-leftover.png"
        extra.touch()
        run(out, want="missing or stale PNGs")
        extra.unlink()
        native = out / "native-getbootstrap.com.png"
        with Image.new("RGB", VIEW, "white") as blank:
            blank.save(native)
        run(out, want="PNG hash differs")
        run(out, lambda r: linked(r)["native"].update(png_sha256=digest(native.read_bytes())),
            "missing page content")
    print("13/13 controls passed (one exact replay, twelve deliberate failures)")


if __name__ == "__main__":
    main()
