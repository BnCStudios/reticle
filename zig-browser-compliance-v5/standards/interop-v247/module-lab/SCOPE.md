# Detached module archive discovery

The caller supplies an explicit route and a matching independently pinned local
archive receipt. This leaf verifies canonical route identity, status, exact
supported JavaScript MIME, complete declared length and SHA-256 before admitting
any source text. It does not own a transport, grant fetch authority, validate a
module graph, link, evaluate, or expose runtime effects.

The closed syntax permits explicit namespace imports and exported const bindings
with unsigned decimal integer literals. It requires complete source consumption,
strict identifiers, and distinct declared bindings. Unsupported syntax is an
atomic refusal, not a guessed prefix result. Every import must resolve through
the admitted closed import map; unknown or null mapping refuses. Declared import
routes are metadata only, not permission to fetch those routes.

Tests use small authored local modules and the existing real native import-map
implementation. The frozen Three.js HTML identifies /build/three.module.js as its
first expected module request. The historical browser replay checked that request
but did not fulfill the missing body. There is no independent archived body
digest and a live or upstream copy cannot retroactively pin that capture. The
frozen original has no admitted module body or rendered frame in this lab.

Place module_bridge.zig beside the existing detached import_map.zig and run
`zig test -O ReleaseSafe module_bridge.zig`. No fixture download is needed.
