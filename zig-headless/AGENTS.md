# Local reference slice
- Zig 0.17.1. Run `zig build audit`; use `zig build test-dom`,
  `test-response`, or `test-cli` to focus on one boundary.
- Keep file/OS IO in the host, parser and adapters allocation-aware, and
  values bounded before allocating or indexing. Asserts protect internal
  invariants; return explicit errors for bad inputs.
- Synthetic fixture tests must be deterministic and require no network.
- `zig build audit-map` is informational, not a file size policy.
