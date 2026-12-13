# A form submits and returns through local history

Add `--owned-form-result EXACT_QUERY_TARGET RESULT_HTML_SHA` to the existing
`--owned-form-edit HTML_SHA INPUT_ID CSS_SHA` profile. The named submitter
comes from the original form and the certified visible frame. The command
accepts only that ID and the observed revision, not a destination or value:

```json
{"command":"fill","revision":1,"id":"query","value":"café & tea+?"}
{"command":"submit","revision":2,"id":"go"}
{"command":"back","revision":3}
{"command":"forward","revision":4}
```

An empty required field only updates logical focus and validity; it does not
fetch or create a history entry. A nonempty value uses the committed field,
the actual submitter's authored name/value, and the caller's independently
pinned encoded query and result document. The result stylesheet has the
same independently supplied pin. The result is rendered before publication.
Back restores the form entry's value; Forward replays the frozen submitted
value, not newer edits made after Back. No generic query navigation, scripts,
caret, validation popup, mouse events, POST, or external HTTP is enabled.

The existing Chromium reference source generates the balanced fixture and
screenshots. Run `submit_compare.py --help` for the pinned engine, font, and
fixture options. It compares both named and unnamed forms, actual same-input
layouts, literal GET sequences, and rollback when pinned response bytes change.
These are authored product journeys, not new original sites or upstream credit.
