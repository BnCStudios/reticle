# Sinebar native fixture-session record and replay

This slice launches the actual native Zig session CLI as separate processes for
capture and replay. The checked-in 16-command scenario exercises published
action maps, same-/cross-origin synthetic state, failed navigation rollback,
Back, a stale token and a successful action.

The evidence tool uses Sinebar's real versioned SBTR encoder, schema-checked
header decoder and budgeted trace decoder. Each consumer-defined
`TraceStep(Observation)` contains its ordered index, the no-fault plan, and a
SHA-256 digest of the exact embedded command plus its actual browser response
line; the digest is not a replacement trace format. Replay succeeds only after
all 16 recorded observations match and reports both validated and total steps.
It fails loudly for missing or extra response lines, malformed/short traces,
nonempty fault plans, out-of-order steps or changed observations. The test
changes only the last command for a separately run browser process and observes
failure at the last step. Separately, the normal run asserts selected expected
values; repeatability alone is not correctness.

## Build from extracted sources

Keep this directory alongside `zig-browser-session-v3`, `zig-browser-live-form`
and `zig-headless`. Build with Zig 0.17.1 and Python 3. The manifest pins public
Sinebar commit `60767863c3236084074a10c3b4b1582dc86c0894` with a Zig content
hash. Ordinary Zig package resolution checks the pin. If offline and the pinned
Sinebar source is already available locally, verify and seed it with:

```sh
cd zig-browser-sinebar-v3
expected=sinebar-0.1.1-X9PGUcigGQAL9FWyIBhHujWzwJxKlHR1G0S7wrx-EQWn
actual=$(zig fetch --pkg-dir "$PWD/zig-pkg" /path/to/pinned/sinebar-source)
test "$actual" = "$expected"
```

With the declared dependency available:

```sh
zig build audit --summary all
zig build audit -Doptimize=ReleaseSafe --summary all
zig build
set -o pipefail
zig-out/bin/zig-browser-session < src/scenario.txt |
  zig-out/bin/zig-browser-evidence record > fixture.sbtr
zig-out/bin/zig-browser-session < src/scenario.txt |
  zig-out/bin/zig-browser-evidence replay fixture.sbtr
```

Success prints `{"status":"pass","validated_steps":16,"total_steps":16}`.
The observer consumes exact JSON-line bytes from stdin; run the session
pipeline shown above to associate those bytes with actual native execution.
An SBTR file is regression evidence, not an authenticated provenance artifact.
The fixtures operate locally without live network or credentials. This does
not claim JavaScript, GUI, rendering, general URLs, crash/I/O fault replay or
renderer/process isolation. The Python audit supervises the two executables
and verifies they report the expected success or fail-closed result.
