"""Account for upstream WPT manifest entries without executing fixture code."""
import argparse
from collections import Counter
import hashlib
import json
from pathlib import Path
import subprocess

WPT_PIN = "87fa1c988337be8a0629c8f78d7a89c8d29d8c32"
LANES = {
    "css": ("css", "cssom"),
    "html": ("html",),
    "dom_and_events": ("dom", "domparsing", "domxpath", "shadow-dom", "custom-elements",
                       "uievents", "pointerevents", "touch-events", "input-events", "webidl"),
    "svg_mathml": ("svg", "mathml"),
}


def git_rows(repo):
    pin = subprocess.check_output(["git", "-C", str(repo), "rev-parse", "HEAD"], text=True).strip()
    if pin != WPT_PIN:
        raise ValueError("WPT source revision isn't the expected pin.")
    data = subprocess.check_output(["git", "-C", str(repo), "ls-tree", "-r", "-z", pin])
    out = {}
    for entry in data.split(b"\x00"):
        if not entry:
            continue
        item, path = entry.split(b"\t", 1)
        _, kind, blob = item.split()
        if kind == b"blob":
            out[path.decode("utf-8")] = blob.decode("ascii")
    return out


def flatten(node, parts=()):
    if isinstance(node, dict):
        for component, value in node.items():
            yield from flatten(value, (*parts, component))
    elif isinstance(node, list) and len(node) >= 2 and isinstance(node[0], str):
        yield "/".join(parts), node[0], node[1:]
    else:
        raise ValueError(f"Unrecognized WPT manifest leaf: {'/'.join(parts)}")


def catalog(git_repo, manifest):
    pinned = git_rows(git_repo)
    content = manifest.read_bytes()
    parsed = json.loads(content)
    if parsed["version"] != 9 or parsed["url_base"] != "/":
        raise ValueError("Unexpected WPT manifest format")
    rows = {}
    changed_support = []
    for category, tree in parsed["items"].items():
        for path, blob, variants in flatten(tree):
            if path not in pinned:
                raise ValueError(f"Non-upstream path in manifest: {path}")
            if blob != pinned[path]:
                if category != "support" or not path.startswith("tools/third_party/"):
                    raise ValueError(f"Blob hash differs from pinned WPT tree: {path}")
                # git archive export substitution and dereferenced vendored
                # tool symlinks can change metadata-only support bytes.
                changed_support.append(path)
            if path in rows:
                raise ValueError(f"Duplicate WPT manifest path: {path}")
            rows[path] = (category, 0 if category == "support" else len(variants))

    if len(rows) < 100_000:
        raise ValueError("Refusing a sparse/incomplete WPT manifest as the broad catalog")

    def stats(paths, matched):
        files = Counter(category for category, _ in matched)
        variants = Counter()
        for category, n in matched:
            if n:
                variants[category] += n
        return {"tracked_blob_paths": paths, "manifest_paths": len(matched),
                "tracked_paths_not_in_manifest": paths - len(matched),
                "files_by_type": dict(sorted(files.items())),
                "listed_variants_by_type": dict(sorted(variants.items())),
                "listed_variants_total": sum(variants.values())}
    lanes = {}
    for lane, prefixes in LANES.items():
        paths = [name for name in pinned if name.split("/", 1)[0] in prefixes]
        lanes[lane] = {"roots": list(prefixes), **stats(len(paths), [rows[p] for p in paths if p in rows])}
    return {"schema": 1, "wpt_revision": WPT_PIN, "source_manifest_sha256": hashlib.sha256(content).hexdigest(),
            "manifest_version": parsed["version"], "execution": "inventory_only",
            "scope": "Generated whole-tree WPT manifest. Test variant source hashes are verified against Git. Listed variants are not executions; include manual and special-harness tests.",
            "archive_tool_support_with_different_hash": sorted(changed_support),
            "tracked_paths_not_in_manifest": sorted(pinned.keys() - rows.keys()),
            "all_wpt": stats(len(pinned), list(rows.values())), "focus_lanes": lanes}


def main():
    p = argparse.ArgumentParser(description=__doc__)
    for name in ("wpt-git", "manifest", "output"):
        p.add_argument("--" + name, type=Path, required=True)
    args = p.parse_args()
    r = catalog(args.wpt_git, args.manifest)
    args.output.write_text(json.dumps(r, indent=2) + "\n")
    print("WPT manifest", r["all_wpt"]["manifest_paths"], "files,", r["all_wpt"]["listed_variants_total"], "listed variants, not execution outcomes.")


if __name__ == "__main__":
    main()
