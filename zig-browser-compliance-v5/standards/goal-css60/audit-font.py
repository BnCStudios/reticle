#!/usr/bin/env python3
"""Verify exact host font, fallback family and isolated shaping facts (no WPT credit)."""
import hashlib
import json
import sys
import unicodedata
from pathlib import Path
from fontTools.ttLib import TTFont

path = Path(sys.argv[1])
sha = hashlib.sha256(path.read_bytes()).hexdigest()
assert sha == "876598db5f1e3bef2bc77c4d94c5b0d5d2c1620be4878a06f18fb5434e331688"
font = TTFont(path)
assert "kern" not in font and "morx" not in font
assert unicodedata.unidata_version == "15.0.0"
points = list(range(0x2769, 0x2776, 2))
fonts = font.getBestCmap()
primary = TTFont(sys.argv[2])
assert hashlib.sha256(Path(sys.argv[2]).read_bytes()).hexdigest() == "89c3c497f618fdaa0b2d1e98fef93582f28c71debd2c4a8cdf41f190ced2909d"
cmap = primary.getBestCmap()
assert all(p not in cmap and p in fonts for p in points)
assert all(unicodedata.category(chr(p)) == "Pe" and unicodedata.bidirectional(chr(p)) == "ON" for p in points)
names = {fonts[p] for p in points}
tags = {t: [r.FeatureTag for r in font[t].table.FeatureList.FeatureRecord] for t in ("GSUB", "GPOS")}
assert tags == {"GSUB": ["ccmp"], "GPOS": ["mark", "mkmk"]}
assert {t.LookupType for t in font["GPOS"].table.LookupList.Lookup} == {4, 6}
for lookup in font["GSUB"].table.LookupList.Lookup:
    assert lookup.LookupType == 4
    for table in lookup.SubTable:
        assert not names.intersection(table.ligatures)
        assert all(lig.Component for ligs in table.ligatures.values() for lig in ligs)
ids = {f"U+{p:04X}":font.getGlyphID(fonts[p]) for p in points}
print(json.dumps(dict(sha256=sha, name=font["name"].getDebugName(3), copyright=font["name"].getDebugName(0),
    layout_features=tags, alternate_glyph_ids=ids,
    table_sha256={t:hashlib.sha256(font.reader[t]).hexdigest() for t in tags}), indent=2))
