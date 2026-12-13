# Authored form first frame with linked CSS

The engine can lay out the direct-body search form's label, empty text input,
and submit button when the controls specify their appearance, size, and box
paint. Both named and unnamed submitters use the original markup and linked
CSS, without substituting elements or rewriting the page.

1. Run the locked browser reference:
   `python3 form_chromium_reference.py CHROMIUM NotoSans-Regular.ttf /tmp/form-reference`.
2. Compare first-frame output from the old and new native build:
   `python3 form_surface_compare.py --fixture-dir /tmp/form-reference --replay ../portable-replay-v1/replay.py --font-regular NotoSans-Regular.ttf --font-bold NotoSans-Bold.ttf --baseline OLD_ZIG --candidate NEW_ZIG --require-matched --output /tmp/form-surface.json`.
3. To exercise the separate typed local GET result path, run
   `zig build -Doptimize=ReleaseSafe test-owned-form-result` in
   `zig-browser-styled-runtime-v3`.

The Chromium reference also captures a real blank-required check, typing,
submitting and history traversal; those states are an oracle, not claims
about what Zig already does. The Zig first-frame profile does not publish any
form actions, editable text, focus events, validation messages, or navigation.
The isolated transport check tests the URL Standard's UTF-8 form serializer and
requires an exact externally armed local request and response digest. It is
not wired to the browser's form UI or generic navigation. No site or upstream
compliance credit is awarded.
