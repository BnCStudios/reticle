# v232: native Array concat spreadability
The ordinary Array concat path now recognizes a live Symbol.isConcatSpreadable
override, reads ordinary array-like length, and follows Has/Get for present
indices while preserving holes. The known stock Array species route is
separate from genuinely custom species, unsupported callable spreading,
cross-realm and Proxy behavior, which stay held. Standard callable values,
stock intrinsics and live false/undefined overrides keep genuine default
nonspread behavior; the earlier regression where ordinary or stock callable
values refused was not shipped.

Twenty-four new whole Test262 originals passed both required modes against
pinned Chromium. All 18,847 older raw native diagnostics reproduced unchanged.
CLI 16/16; diagnostic VM 234/234. Eighteen exact authored general controls
and 44 callable probes matched; two custom-species controls and six callable
spread probes remain explicitly unsupported and uncredited.

Pinned CSS unchanged 2,977/40,514 (7.35%), JS 9,527/53,832 (17.70%),
HTML tree unchanged 1,956/1,973 (99.14%). All 2,067 retained render replays
unchanged and one of ten original scripts-off native first frames.
