# zig-browser-e2e-v1

End-to-end consumer integration proof wiring the pinned Zig `0.17.1` BnC stack packages with zero stubs:

1. **Sluice (`sluice` `0.3.0`, `core` profile):** Real HTTP/1.1 loopback fetch via `sluice_client.requestHttp1` with explicit SSRF loopback opt-in, bounded redirects (`max_redirects`), bounded response bytes (`max_body_bytes`), and read/write/total timeouts.
2. **Burin (`burin` `0.1.0`):** Deterministic static-capacity display-list paint (`burin.instance.Instance`, packed self-describing `.glyph` codepoints) and SVG export (`burin.svg_export.writeSvg`).
3. **Sinebar (`sinebar` `0.1.0`):** `SBTR` binary trace encoding (`encodeTraceInto`), header validation (`decodeHeader`), bounded fixed-buffer decoding (`decodeTraceWithBudget`), and cold-replay differential oracle verification across two independent runs.

## Audit Commands

```sh
zig build audit --summary all
zig build audit -Doptimize=ReleaseSafe --summary all
```

`audit` runs:
- `test-unit`: unit tests for `display_paint`, `replay_oracle`, and `loopback_fetch`
- `test-e2e`: live loopback HTTP server test verifying redirect chain (`/start -> /hop -> /page`), deterministic frame/SVG digests across cold CLI invocations, Sinebar differential oracle match, redirect-loop bound failure, and oversized-body bound failure
- `fmt-check`: `zig fmt --check` on `build.zig` and `src/`
- `freestanding`: `aarch64-freestanding` object compilation of the Burin + Sinebar core (`src/freestanding.zig`)
