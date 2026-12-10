#!/usr/bin/env python3
"""Verify the frozen ten-site replay and independently audit its native frames.

Consumes site-replay-v92 output, not stdout guesses or newly captured pages.
The result measures scripts-off offline rendering, not site functionality.
"""
import argparse
from hashlib import file_digest, sha256
from pathlib import Path
import json
from urllib.parse import urlsplit

from PIL import Image, ImageChops, ImageStat

MANIFEST_SHA = "6559b702fe868fab8b4cd0e16191c57d207db4efe145afc097de7a4e093074ef"
CHROMIUM_SHA = "b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614"
VIEW = (1280, 800)
TOTAL = 10
TARGET = 4
SUCCESS = "rendered_nonblank"
FLAT = "flat_no_content"


def require(condition, message):
    if not condition:
        raise ValueError(message)


def digest(value):
    return sha256(value).hexdigest()


def read_image(path, expected):
    from io import BytesIO

    data = path.read_bytes()
    require(digest(data) == expected, f"{path.name}: PNG hash differs")
    with Image.open(BytesIO(data)) as image:
        require(image.size == VIEW and image.format == "PNG", f"{path.name}: wrong viewport/format")
        if "A" in image.getbands() or "transparency" in image.info:
            require(image.convert("RGBA").getchannel("A").getextrema() == (255, 255),
                    f"{path.name}: raster contains transparency")
        return image.convert("RGB")


def nonflat(image):
    return any(lo != hi for lo, hi in image.getextrema())


def rows_by_url(rows, key):
    index = {row[key]: row for row in rows}
    require(len(rows) == len(index) == TOTAL, "replay must contain ten unique original URLs")
    return index


def verify(manifest_bytes, receipt_bytes, frames, renderer_sha):
    require(digest(manifest_bytes) == MANIFEST_SHA, "stylesheet manifest is not pinned")
    manifest, receipt = json.loads(manifest_bytes), json.loads(receipt_bytes)
    require(receipt["schema"] == 1 and tuple(receipt["reference_viewport"]) == VIEW, "unknown replay shape")
    require(receipt["original_document_manifest_sha256"] == manifest["manifest"], "original archive digest differs")
    require(receipt["renderer_sha256"] == renderer_sha, "binary was not the replay renderer")
    require(receipt["chromium_sha256"] == CHROMIUM_SHA, "unpinned Chromium comparator")
    originals = rows_by_url(manifest["rows"], "final_url")
    observed = rows_by_url(receipt["results"], "url")
    require(originals.keys() == observed.keys(), "replay substituted an original URL")
    count = complete = 0
    results = []
    expected_files = set()
    for url, original in originals.items():
        row = observed[url]
        require(row["main_html_sha256"] == original["main_html_sha256"], f"{url}: original HTML hash differs")
        occurrences = original["ordered_stylesheet_occurrences"]
        require(row["stylesheet_occurrences"] == len(occurrences), f"{url}: stylesheet roster differs")
        linked = row["linked_replay"]
        if linked == {"status": "not_run_incomplete_pins"}:
            results.append({"url": url, "status": "incomplete_archive"})
            continue
        complete += 1
        require(row["exact_occurrences"] == len(occurrences), f"{url}: incomplete linked roster")
        require(all(link["known_pin"] for link in occurrences), f"{url}: unpinned stylesheet")
        require(linked["css_response_sha256"] == {link["url"]: link["known_pin"]["sha256"] for link in occurrences},
                f"{url}: linked stylesheet bytes or routes differ")
        ref, native = linked["chromium"], linked["native"]
        require(ref["executable_sha256"] == CHROMIUM_SHA and ref["scripts_enabled"] is False
                and ref["network_mode"] == "offline", f"{url}: unexpected reference browser profile")
        status = native["status"]
        result = {"url": url, "status": status}
        if status == "rejected":
            require(native["exit"] != 0 and native["stdout_bytes"] == 0, f"{url}: failed render emitted a frame")
            result["diagnostic"] = native["stderr"].strip()
        elif status in (SUCCESS, FLAT):
            require(native["exit"] == 0 and native["stdout_bytes"] > 0, f"{url}: successful render has no output")
            if status == SUCCESS:
                host = urlsplit(url).hostname
                names = "native-" + host + ".png", "chromium-" + host + ".png"
                require(not expected_files.intersection(names), f"{url}: duplicate raster filename")
                expected_files.update(names)
                image = read_image(frames / names[0], native["png_sha256"])
                ref_image = read_image(frames / names[1], ref["png_sha256"])
                require(nonflat(image) and nonflat(ref_image), f"{url}: missing page content in raster")
                require(native["rgb_sha256"] == digest(image.tobytes()), f"{url}: RGB hash differs")
                diff = ImageChops.difference(image, ref_image)
                red, green, blue = diff.split()
                differing = ImageChops.lighter(ImageChops.lighter(red, green), blue)
                changed = VIEW[0] * VIEW[1] - differing.histogram()[0]
                require(changed == linked["rgb_difference_pixels"], f"{url}: recorded visual diff differs")
                result.update(changed_pixels=changed, total_pixels=VIEW[0] * VIEW[1],
                              mean_channel_error=sum(ImageStat.Stat(diff).mean) / 3)
                count += 1
        else:
            raise ValueError(f"{url}: unknown native status {status!r}")
        results.append(result)
    require({p.name for p in frames.glob("*.png")} == expected_files, "missing or stale PNGs in replay directory")
    require(count == receipt["nonblank_linked_frames"] and complete == receipt["complete_linked_sites"],
            "replay totals differ from audited inputs")
    return {"renderer_sha256": renderer_sha, "replay_sha256": digest(receipt_bytes),
            "viewport": VIEW, "total": TOTAL, "native_nonblank": count, "target": TARGET,
            "target_met": count >= TARGET, "results": results}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for name in ("manifest", "receipt", "frames", "renderer", "out"):
        parser.add_argument("--" + name, type=Path, required=True)
    args = parser.parse_args()
    with args.renderer.open("rb") as executable:
        renderer_sha = file_digest(executable, "sha256").hexdigest()
    result = verify(args.manifest.read_bytes(), args.receipt.read_bytes(), args.frames, renderer_sha)
    args.out.write_text(json.dumps(result, indent=2) + "\n")


if __name__ == "__main__":
    main()
