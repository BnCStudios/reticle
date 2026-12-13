# A retained whole-field edit

The explicit, loopback-only form experiment `--owned-form-edit HTML_SHA ID CSS_SHA`
keeps the verified original HTML and linked CSS in memory. It starts at revision
1 with the named, source-bound field empty. The same renderer paints a new
candidate from those held bytes and the supplied literal value.

Commands are line-delimited JSON:

```json
{"command":"current"}
{"command":"fill","revision":1,"id":"query","value":"café & tea+?"}
```

A successful fill publishes the updated value and real rendered frame together.
A refused fill does not change the current revision, value, or frame and fetches
nothing. Single-line UTF-8, fitting text, and the existing author-painted form
scope are required. The profile does not imply a visible caret or selection,
native input events, mouse dispatch, form validation, submission, or history.

For the renderer-only comparison, `--owned-form-value HTML_SHA ID VALUE`
paints an unfocused value in a single snapshot without exposing an action.
Use `value_compare.py` with the balanced fixtures from
`form_chromium_reference.py` and the portable replay runner. The separate
`form_edit_compare.py` drives the retained CLI and checks stale revisions,
unknown fields, unfitting values, malformed input and unimplemented commands.
Neither test changes first-frame or standards scores.
