# Zig browser session v3 (fixture slice)

An interactive headless command process for testing browser-session semantics.
It wraps the actual Zig live-form engine and HTML parser from the sibling
`zig-browser-live-form` and `zig-headless` directories. Test on Linux with
Zig 0.17.1 and Python 3:

```sh
zig build audit --summary all
zig build audit -Doptimize=ReleaseSafe --summary all
zig build
zig-out/bin/zig-browser-session
```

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

Fixtures: `home`, `library`, `checkout`, `invalid` (deliberately
unclosed HTML for rollback tests). No URL input, network, filesystem fixture
loading or credentials. An action currently records the same local one-shot
selection as the live-form engine; it does not submit a real form or trigger
navigation. There is no GUI, server, page script execution, general-purpose web storage or
browser conformance claim.

The child process bounds each command to a 4096-byte reader buffer and rejects
an oversized line without dispatching it. Four tab slots and eight history
entries per tab are fixed capacities. Modeled failures are returned as
`{"error":"Name"}`. Successful publications use a process-local monotonic
revision. Other tabs keep their observed revision until changed themselves.
Closing a tab invalidates all its tokens via removal of its never-reused
identity. Returning to a page reconstructs from fixed fixture bytes: history
does not preserve forms, script state or viewport position.

### Synthetic origin storage (checkpoint 34)

`home` and `library` share the allowlisted `alpha` bucket; `checkout`
belongs to the allowlisted `beta` bucket. Only the published page determines
the bucket. A rejected navigation cannot change the bucket and back/forward
reselects the bucket from the restored page. No command accepts an origin
override. Same-origin tabs in one process share their bucket; a fresh process
starts empty. Each bucket has four entries, keys up to 24 bytes and values up
to 64 bytes. Keys and values are nonempty ASCII letters, digits, dot,
underscore and hyphen. The store never persists to disk, reads credentials,
or performs network I/O. Changes do not publish a new action revision because
the display does not read this store. This does not model URLs, cookies,
third-party partitioning, browser persistence, or the Web Storage API.

## Executable acceptance scenarios

The suite drives fresh, real CLI subprocesses rather than mocks. The audit
runs these distinct behaviors, not a count of assertions:

1. Project action names and availability from actual fixture HTML.
2. Publish fresh frames going both backward and forward.
3. Truncate the forward branch only on committed navigation.
4. Preserve the current frame, revision and forward branch after parse failure.
5. Do not consume a tab identity or revision on a rejected initial load.
6. Reject a stale action even when returning to its original page and node ID.
7. Reject an action intended for another tab.
8. Invalidate a closed identity and prevent slot reuse from reviving it.
9. Leave a different tab's action token valid through independent navigation.
10. Publish a successful selection exactly once and reject replay.
11. Reject disabled and invalid actions without changing the published frame.
12. Reject history capacity overflow without evicting older pages.
13. Reject tab capacity overflow and reuse a released slot without changing other tabs.
14. Reject arbitrary URL input and malformed command arity without mutation.
15. Reply on an open pipe before the caller closes stdin.
16. Reject overlong command input before any state transition.
17. Select storage only by the committed fixture origin across navigation,
    history, failed commits, and same-origin tabs; check that fresh processes
    start empty.
18. Reject oversized or excess storage without changing existing values, allow
    overwrite at capacity, and keep independent limits across origins.

The session API in `src/session.zig` is independent of terminal I/O. It is
serialized and synchronous; integrations should give each session one owner.
`Session.view` output slots belong to the caller; action names borrow the
active frame and must not be kept across mutation. Tokens are local consistency
handles, not authentication or authorization credentials. Separate processes
can naturally generate identical numeric tokens; a remotely exposed transport
would need explicit session identity and permission policy.
