"""Inventory pinned named CSS typography cases; enrollment is not execution."""
import argparse
from collections import Counter
from hashlib import sha256
import json
from pathlib import Path
import re

MANIFEST = "23694d9aff09428cb48cfcdd09f14d228eb2a2c117188c94aacaae13270775a9"
INVENTORY = "46753f0c92ffbe58c0420f59cb117b947eb6016cf68b966364a7457b49616737"
WPT = "87fa1c988337be8a0629c8f78d7a89c8d29d8c32"
LANES = (
    ("line-height", re.compile(r"line[-_]?(?:height|box)")),
    ("family-and-face", re.compile(r"font[-_]?(?:family|face)|system[-_]ui")),
    ("weight-and-size", re.compile(r"font[-_]?(?:weight|size)")),
    ("baseline-alignment", re.compile(r"baseline|vertical[-_]align")),
)

def leaves(node, prefix):
    if isinstance(node, list):
        yield prefix, node
    else:
        for name, child in sorted(node.items()):
            yield from leaves(child, f"{prefix}/{name}")

def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("--manifest", type=Path, required=True)
    p.add_argument("--inventory", type=Path, required=True)
    p.add_argument("--output", type=Path, required=True)
    a = p.parse_args()
    raw = a.manifest.read_bytes()
    assert sha256(raw).hexdigest() == MANIFEST
    inventory_raw = a.inventory.read_bytes()
    assert sha256(inventory_raw).hexdigest() == INVENTORY
    inventory = json.loads(inventory_raw)
    files = {r["test"] for r in inventory["eligible"]}
    rows = []
    for kind, categories in sorted(json.loads(raw)["items"].items()):
        for path, entry in leaves(categories.get("css", {}), "css"):
            name = path.rsplit("/", 1)[-1].lower()
            tags = [tag for tag, pattern in LANES if pattern.search(name)]
            if tags and kind != "support":
                variants = entry[1:]
                rows.append(dict(path=path, lanes=tags, kind=kind, blob=entry[0], variant_count=len(variants),
                                 refs=[r[1] for r in variants] if kind == "reftest" else [],
                                 already_enrolled_in_static_catalog=path in files))
    summary = dict(paths=len(rows), variants=sum(x["variant_count"] for x in rows),
        kinds=dict(Counter(x["kind"] for x in rows)),
        lanes=dict(Counter(tag for x in rows for tag in x["lanes"])),
        static_catalog_paths=sum(x["already_enrolled_in_static_catalog"] for x in rows))
    a.output.write_text(json.dumps(dict(scope="Filename inventory only; no new test execution or pass claims.",
        revision=WPT, manifest_sha256=MANIFEST, static_inventory_sha256=INVENTORY, summary=summary, cases=rows),indent=2)+"\n")
    print(json.dumps(summary))

if __name__=="__main__":
    main()
