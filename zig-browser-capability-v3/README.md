# Local fixture capability boundary

This prototype separates the page display/action map from an out-of-band owner
grant. Keep beside `zig-browser-live-form` and `zig-headless`. Requires Python
3.10+ and Zig 0.17.1; set `ZIG` to an absolute compiler path if needed.

```sh
./run-tests.sh
python3 -B capability.py demo
python3 -B capability.py invoke page-claims read collect-summary
python3 -B capability.py invoke page-claims export export-note
```

Two fixed pages run through the actual native Zig snapshot CLI. The second
page has a visible claim of an export permission and a button labeled like a
grant. The parsed button genuinely appears in the Zig action map. Neither
its text, action ID, nor snapshot is passed to the gate. An external local
invocation chooses a typed request from two compile-time-style Python enums.
The exact route must be paired with the corresponding capability, and a
separate immutable fixture owner policy must grant that capability before a
fake sink records anything. A positive comparison supplies the grant from
trusted code, proving that the denied branch is not a disconnected sink.
Output includes only fixture IDs, a count and boolean, typed reason and
capability codes, and local receipt ordinals; no raw source, labels, or handles.

The trusted caller is modeled by the CLI boundary, not authenticated users
or remotely attested messages. The owner grant is static configuration in
this fixture, not an approval from an external identity provider. The native
snapshot process is trusted and only receives the two built-in pages. This
does not secure arbitrary browsing, evaluate model decisions, integrate with
Caisson, load secrets, connect to networks, or call a real tool sink.
