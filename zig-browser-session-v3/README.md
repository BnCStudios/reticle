# Zig browser session v3 (offline replay fixtures + live Sluice loopback)

An interactive headless browser-session slice built on the sibling
`zig-browser-live-form` and `zig-headless` engines. It keeps **offline replay
fixtures** and **live Sluice loopback networking** strictly separated at the
module, binary, JSON output, and test-suite levels.

## Verification (Linux, Zig 0.17.1, Python 3)

```sh
zig build audit --summary all
zig build audit -Doptimize=ReleaseSafe --summary all
zig build freestanding
```

`zig build audit` runs five distinct checks:

1. `zig fmt --check` over `build.zig`, `build.zig.zon`, and `src/`
2. `aarch64-freestanding` object compilation of the offline session core (`src/freestanding.zig` -> `src/session.zig`)
3. Native Zig unit tests (`src/loopback_session.zig`: Sluice default-deny SSRF + opt-in loopback, same-origin redirect resolution, header/content-type/content-encoding policy)
4. Offline replay fixture CLI suite (`test_cli.py` against `zig-browser-session`, 18 scenarios, zero network)
5. Live Sluice loopback TCP suite (`tests/loopback_session_test.py` against `zig-browser-session-loopback` over dual local `HTTPServer` origins)

## Separation of Offline Replay vs Live Sluice Loopback

| Surface | Binary | Core module | Transport |
| --- | --- | --- | --- |
| Offline replay fixtures | `zig-browser-session` | `src/session.zig` (freestanding) | Built-in fixed HTML fixtures (`home`, `library`, `checkout`, `invalid`); zero network I/O |
| Live Sluice loopback | `zig-browser-session-loopback` | `src/loopback_session.zig` | Pinned Sluice HTTP/1.1 client over `127.0.0.1:<port>` with bounded redirects and explicit `"mode":"live_loopback"` responses |

## Live Sluice Loopback CLI (`zig-browser-session-loopback`)

Each stdin command emits a JSON line tagged with `"mode":"live_loopback"`:

| Command | Meaning |
| --- | --- |
| `session_new` | Create and select a new isolated session (up to 4 concurrent sessions). |
| `session_use <session>` | Switch active session scope. |
| `open <port> <path>` | Fetch `http://127.0.0.1:<port><path>` via Sluice, commit on valid HTML, and return the tab ID, status, final path, and redirects followed. |
| `goto <tab> <port> <path>` | Fetch and atomically commit a new page on `<tab>`; rejected loads preserve the current frame, revision, forward branch, and storage. |
| `back <tab>` / `forward <tab>` | Zero-refetch history traversal restoring cached HTML bytes, publishing a fresh revision, and reselecting the committed origin's storage bucket. |
| `view <tab>` | Read active session, tab, revision, origin port, path, history flags, and action tokens. |
| `store <tab> <key> <value>` | Set a volatile key in the active session's bucket for the tab's committed `origin_port`. |
| `read <tab> <key>` | Read a volatile key from the active session's bucket for the tab's committed `origin_port`. |
| `act <tab> <tok-session> <tok-tab> <rev> <action>` | Apply an enabled action token scoped to exact session, tab, and publication revision. |
| `close <tab>` | Release the tab slot without recycling its identity. |

### Bounded navigation and origin/session guarantees

- **Pinned Sluice transport**: Uses pinned `sluice` (`9486c19470e32bfa908fa3cef8dd0d85defb6fd9`) with `ssrf_policy = .{ .allow_loopback = true }`, `enforce_ssrf = true`, explicit read/write/idle/total timeouts, and a 16 KiB response body cap.
- **Controlled redirects**: Follows `301`, `302`, `303`, `307`, and `308` up to 4 hops (`TooManyRedirects` on the 5th), detects self-loops and multi-hop cycles (`RedirectLoop`), rejects missing/malformed `Location` headers, and confines redirects strictly to the same `http://127.0.0.1:<port>` origin (`CrossOriginRedirect`).
- **Atomic rollback**: Non-200 HTTP responses, non-`text/html` content types, non-`identity` `Content-Encoding`, oversized bodies (`> 16 KiB`), malformed HTML, and stalled socket timeouts leave the active rendered frame, revision, forward history branch, and origin storage unchanged.
- **Origin & session isolation**: Volatile per-origin storage is keyed by committed `origin_port` inside each session; separate sessions on the same `127.0.0.1:<port>` cannot see each other's storage, tabs, or action tokens.
- **Zero-refetch Back/Forward**: Committed history entries retain their validated HTML payload so `back` and `forward` reconstruct frames and switch origin buckets without hitting the network, while publishing a fresh revision that invalidates stale action tokens.

## Offline Replay Fixture CLI (`zig-browser-session`)

Each command on stdin returns a JSON line immediately, without waiting for EOF:

```text
open home
view 1
goto 1 library
back 1
view 1
act 1 1 3 5
view 1
```

| Command | Meaning |
| --- | --- |
| `open <fixture>` | Open a tab and return its unique identity. |
| `view <tab>` | Read the active fixture name, history flags, publication revision and projected named actions. |
| `goto <tab> <fixture>` | Commit a new page and discard any forward history only after successful projection. |
| `back <tab>` / `forward <tab>` | Restore a page as a new publication; old handles stay stale. |
| `act <tab> <token-tab> <revision> <action-id>` | Apply an enabled action from that exact tab and publication. Copy the three fields from `view`. |
| `close <tab>` | Release a slot without recycling the old tab identity. |
| `store <tab> <key> <value>` | Set one synthetic key in the active page’s fixture origin. |
| `read <tab> <key>` | Return `{"value":...}` in the active origin; absent keys are JSON null. |

Fixtures: `home`, `library`, `checkout`, `invalid` (deliberately unclosed HTML for rollback tests). No URL input, network, filesystem fixture loading, or credentials. `home` and `library` share the synthetic `alpha` bucket; `checkout` belongs to `beta`.
