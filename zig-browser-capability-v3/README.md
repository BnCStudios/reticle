# Local fixture capability boundary (Zig + Caisson 0.5.0)

This package proves two fail-closed boundaries using synthetic local fixtures
only (zero live credentials, zero network I/O):

1. **Page/policy separation (`capability.py`)**: Two fixed pages run through
   the native Zig snapshot CLI (`zig-browser-live-form`). The second page
   renders a visible claim of an export permission and an actionable button
   labeled like a grant. Neither its text, action ID, nor snapshot can mutate
   the out-of-band owner grant table.
2. **Value-blind Caisson action capsule boundary (`src/boundary.zig`)**: Pins
   the real `caisson` 0.5.0 Zig package (`capability_handle`, `capsule`,
   `revocation`, `hpke`, `wipe`). Requests carry typed origin/session/generation
   identities and MAC-authenticated `csn_cap_v1.` handles. The broker enforces
   same-origin host binding, strict path hygiene, pre-unseal revocations
   (capsule, session-tag, runner, and global `min_epoch` floor), post-quantum
   X-Wing (`ML-KEM-768 + X25519`) Action Capsule unseal into a stack-local
   buffer wiped on exit, mandatory Ed25519 PoP with capped skew
   (`MAX_POP_SKEW_SECS = 300`) and bounded replay protection (`MAX_POP_NONCES = 64`),
   and value-blind receipt ordinals. Denied requests produce zero sink side
   effects, and no secret bytes ever appear in receipts or serialized output.

Keep beside `zig-browser-live-form` and `zig-headless`. Requires Python 3.10+
and Zig 0.17.1; set `ZIG` to an absolute compiler path if needed.

```sh
./run-tests.sh
zig build audit --summary all
zig-out/bin/zig-browser-capability demo
python3 -B capability.py demo
```

The native Zig boundary compiles cleanly for `aarch64-freestanding` with zero
OS or network dependencies. All credentials in tests and demos are static
synthetic fixture strings; no live vault, external identity provider, or
production network sink is invoked.
