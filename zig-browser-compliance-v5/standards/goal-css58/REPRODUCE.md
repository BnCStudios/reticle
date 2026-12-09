# Generated punctuation and font-positioning tables

- **unicode_punctuation.zig:** a filtered and range-compacted subset of Unicode Character Database 15.0.0 General_Category and Bidi_Class properties. Copyright © 1991–2022 Unicode, Inc. The upstream [Unicode 15.0.0 component index](https://www.unicode.org/versions/components-15.0.0.html) identifies the data release. The release-era [Data Files and Software notice](https://github.com/openjdk/jdk/blob/jdk-21+35/src/java.base/share/legal/unicode.md) is included as UNICODE-UCD-15.0-LICENSE.txt.
- **kern_guard.zig:** derived refusal keys for potentially position-changing glyph pairs from the pinned Noto Sans Regular and Bold 2.004 GPOS kerning tables, restricted using the same Unicode properties. The font files carry Copyright 2015 Google LLC. Their local SIL Open Font License 1.1 notice is included as NOTO-SANS-OFL-1.1.txt. No fonts or glyph outlines are distributed in this handoff. The table identifies cases to refuse; it is not kerning or a font.
- Both Python generators run offline and are for reproduction only. Use CPython exposing UCD 15.0.0, FontTools 4.61.1 and Zig 0.17.1. The exact input executable, effective Unicode property stream, font bytes, and raw GPOS SHA-256s are in inputs.json. The effective Unicode stream hashes generator inputs rather than claiming that an independently downloaded UCD archive was read.

From this directory, with the two pinned font files named NotoSans-Regular.ttf and NotoSans-Bold.ttf in the same directory:

```sh
sha256sum -c notice-inputs.sha256
OUT="$(mktemp -d)"
python3 generate-unicode-punctuation.py "$OUT/unicode_punctuation.zig"
python3 generate-font-pair-guard.py --fonts /path/to/pinned-fonts --output "$OUT/kern_guard.zig"
zig fmt "$OUT/unicode_punctuation.zig" "$OUT/kern_guard.zig"
MANIFEST="$PWD/generated-tables.sha256"
(cd "$OUT" && sha256sum -c "$MANIFEST")
```

Verified on checkpoint 58: the regenerated Zig files after formatting match the staged source byte for byte. Generation gives 310 Unicode ranges covering 737 non-ASCII punctuation scalars, and 3,191 Regular plus 3,193 Bold refusal keys. These counts are data coverage, not browser conformance.
