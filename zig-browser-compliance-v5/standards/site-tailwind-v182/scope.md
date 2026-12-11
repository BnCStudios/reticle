# Tailwind archive frontier and inline parser stack separation

Combined result over v180, including the published v181 prerequisite; not a new original frame, not a CSS spec-pass
claim. No application stack enlargement: ordinary inherited 8 MiB soft,
unlimited hard; existing Zig startup retains its 16 MiB child ceiling.
Exact Tailwind mapped 14,934,016 bytes
in sampled telemetry. This is not a strict 8 MiB hard-cap proof.

Style evidence and frame rendering now have distinct call frames. Inline
CSS is not moved to an eager DOM pass: only the live compute call allocates
reclaimable declarations and compact-input scratch after the original
element/ancestor/source checks. The single original lexer owns declaration
order, budget changes and normalization. Existing property handling ranges
become sequential noninlined leaves; successful handling ends that same
declaration, and grammar errors still propagate from the first encountered
declaration. The public fixed-buffer legacy entry points are unaffected by
new render allocation. Allocator-backed Vercel gradient stops remain scoped,
and unproved diagonal events remain excluded from ordered plate sampling.

- Patch SHA-256: 6ed203d06e52a67339904a13ee4bc51674834911083b11a5fcbca76388d39d6b.
- Independent candidate renderer SHA-256: 3a2fb4f4346e187f6f123b4462ddfed8fe3912c569e57d7a1836d1e5ef171025.
- Canonical archived ten: only Tailwind changes refusal, from
  UnsupportedPositionScope to UnsupportedOwnedAutoColumnMember, after three
  original ordered responses; exit 1 and zero output. Native nonblank
  remains 1/10 in this harness.
- Whole retained replay: 2,067/2,067 identical (1,852 success and 215
  ordinary refusals). Expanded smoke 7/7 and eight authored differential
  inline controls match, including distinct error ordering. 341 Zig style
  units pass.
- Home gallery/heading, Home and React exact, React authored and Vercel
  standalone receipts preserved. Vercel exact archive and gradient controls
  byte-identical to v180. Plate and diagonal raster succeed individually;
  mixed authored input is atomically held by isolation admission, with no
  claim the runtime prefix gate is reached in that input.
- Tailwind authored: four sticky/owned-column exact RGB with four atomic
  negatives, three relative Grid geometries with one refusal, typed plate
  exact 18 corner pixels and zero non-glyph differences. 71/576 tile
  pixels differ around unhinted glyphs; no whole-tile or whole-site RGB claim.

Root independently rebuilt the same 12 exact source blobs; its distinct binary SHA-256 is `8e4f3263c9758e4e262aa141af5f23977b2c196e1215da22af0babb14f9a0f5b`. The archived ten, 2,067 retained outputs, exact Tailwind route, 7 retained smoke cases and 341/356/122 style/intake/layout units passed the corresponding checks.
