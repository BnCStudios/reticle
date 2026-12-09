# Source-backed local anchor admission

This bounded opt-in helper accepts only exact authored HTML anchor opening
spans from the selected page revision. It reparses the original bytes with
the HTML tree oracle, requires an authored HTML anchor with matching first
and last offsets, then rejects duplicate raw href attributes before the
normalized parser view could hide them. Fake anchors in comments, text,
attributes, scripts, inert template contents, or a foreign namespace cannot
supply a navigation action. It preserves a precise raw name/value span and
copies the decoded href and resolved target into bounded owned storage.

Only canonical ASCII root-relative and document-relative paths are admitted:
no ambient base, external authority, schemes, whitespace, fragments, query
strings, backslashes, percent escapes, or dot-segment normalization. A live
HTML base element, default-action handler, download, ping, attribution or
non-self target is outside this profile. Browser handling of these cases may
be legal; refusal is a deliberate opt-in navigation constraint, not a browser
conformance claim. Inactive template or comment base bytes do not change
resolution. Maximum source size is 16 KiB; maximum target path 512 bytes.

The source SHA-256 is an identity fingerprint, not a signature or a grant.
The consumer must separately verify the published action and its revision,
bind to the already selected loopback origin and revalidate the URL at
transport. The helper makes no network request and neither opens a target
nor dispatches events. Presence of arbitrary scripts elsewhere in a source
is outside this anchor-specific check; runtime uses separate static-page
admission and script policy.

Reproduce the independent ReleaseSafe check:

```sh
zig test -O ReleaseSafe -mcpu baseline --dep dom --dep link_target \
  -Mroot=zig-browser-html-oracle-v6/src/anchor_source.zig \
  -Mdom=zig-headless/src/dom.zig \
  -Mlink_target=zig-browser-css-intake/src/link_target.zig
zig build-exe -O ReleaseSafe -mcpu baseline --dep dom --dep link_target \
  -Mroot=zig-browser-html-oracle-v6/src/anchor_oracle_v39.zig \
  -Mdom=zig-headless/src/dom.zig \
  -Mlink_target=zig-browser-css-intake/src/link_target.zig -femit-bin=anchor-oracle
python -B zig-browser-html-oracle-v6/tests/anchor_admission_v39.py --help
```

The detached Chromium harness checks attribute interpretation and local URL
resolution for the authorized cases. It does not click any anchor, navigate,
execute copied markup or load resources.

The final evidence contains 48 verified controls: 15 admitted links agree
with pinned Chromium on decoded href and bounded path, and 33 controls
exercise explicit refusal. The report reproduced byte-for-byte. The
standalone HTML source build ran 45 tests and the shared pure target
module ran four tests.
