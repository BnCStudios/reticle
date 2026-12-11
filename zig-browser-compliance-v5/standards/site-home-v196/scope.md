# Preserve inert heading metadata in a fixed frame

The untouched homepage heading now advances to the next responsive image.
For the scoped fixed, links-disabled heading label only, preserve the
source `target=_blank` and the exact two-token `external noopener` set as
metadata. Require the existing absolute HTTPS link scope and refuse
unknown attributes, duplicates, and any action or visible style change.
No navigation-enabled behavior is changed.

Four native authored positives emit no actions. Absent metadata, original
metadata and reordered tokens have byte-identical native SVG. Fourteen
negative controls refuse atomically. Both archived Dashboard PNGs and
all 2,067 retained outcomes stayed unchanged; 1/10 full originals.
