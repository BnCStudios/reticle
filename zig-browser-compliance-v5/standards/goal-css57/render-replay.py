#!/usr/bin/env python3
"""Exact original static CSS color-function reftests via the bounded v56 harness."""
import importlib.util
from pathlib import Path
import re
import sys

CORE = Path(__file__).resolve().parent.parent / "goal-css56" / "original-census.py"
spec = importlib.util.spec_from_file_location("stock_census56", CORE)
census = importlib.util.module_from_spec(spec)
spec.loader.exec_module(census)
FUNCTION = re.compile(rb"\b(?:color-mix|contrast-color|alpha)\(|(?:rgb|hsl|hwb|lab|lch|oklab|oklch|color)\(from\b", re.I)

def load():
    if "--catalog" in sys.argv:
        raise SystemExit("color replay builds the filtered corpus from sealed inputs; no arbitrary catalog")
    original = census.build_catalog
    def selected(x, root):
        blobs, rows, refusals = original(x, root)
        matches = []
        for row in rows:
            for side in ("test", "reference"):
                p = row[side]
                raw = x.wpt.verified_bytes(x.m.SOURCE / p, blobs[p])
                assert row[side + "_blob"] == blobs[p][1] and row[side + "_sha256"] == x.m.sha(raw)
                if FUNCTION.search(raw):
                    matches.append(row)
                    break
        return blobs, matches, refusals
    census.build_catalog = selected
    census.main()

if __name__ == "__main__":
    load()
