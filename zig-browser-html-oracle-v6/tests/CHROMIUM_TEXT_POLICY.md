# Inert Chromium text differential

This checks an explicit, non-default tree projection, not the styled runtime.
The ordinary commands and the standards ledger stay unchanged. No case IDs or
reference answers enter the engine. There are **zero new WPT credits**.

From the repository root, use Zig 0.17.1 and Python with Playwright installed.
Set `WPT` to the unmodified WPT checkout at
`87fa1c988337be8a0629c8f78d7a89c8d29d8c32` and `CHROME` to the pinned Linux
Chrome Headless Shell 158.0.8127.107. No site archive or private input is needed.

```sh
(cd zig-browser-html-oracle-v6 && zig build -Doptimize=ReleaseSafe)
python3 zig-browser-html-oracle-v6/tests/chromium_text_policy.py \
  --native zig-browser-html-oracle-v6/zig-out/bin/zig-html-tree \
  --chromium "$CHROME" --wpt "$WPT"
```

The runner checks the complete hashes of the five WPT data files and Chrome.
It compares the same UTF-8 bytes in the two native modes and in sandboxed,
offline Chromium using inert DOMParser or fragment innerHTML. Comparisons
include element, text, parent, namespace and attributes, not comments, doctypes,
template content fragments, pixels, scripting or interactive navigation.
The reference receipt hashes sorted case IDs with input hash, context,
normalized Chrome row digest and whether the default matches. Compiler flags
and path can change the binary hash. The saved receipt used ReleaseSafe,
self-hosted codegen and linking, stripped.

* `snapshot-chromium-dom`: literal U+0000 directly reconsumed after a raw
  less-than becomes U+FFFD. A decoded `&lt;` is not a tokenizer transition.
  U+FFFD surrounded by ASCII whitespace does not itself inhibit a frameset
  replacing an implied body. Actual text and explicit body rules are preserved.
* `snapshot-chromium-fragment html title` and the corresponding textarea
  context: initial RCDATA drops ordinary literal NUL, except when reconsumed
  from less-than or a candidate end tag. Real title/textarea elements keep
  their ordinary replacement behavior. Bytes are not joined before decoding.

Of 17 frozen originals where WPT and Chrome disagree, the default matched
Chrome for 9 and WPT for 8. The opt-in projection matched Chrome for all 17.
The 527 authored controls cover literal and referenced characters, state
boundaries, nested elements, raw text, frameset and foreign content. A separate
baseline replay of 1,956 prior credited commands against 754e692 was byte
identical in default routes; 1,933 inert DOM/fragment routes were also unchanged
under opt-in. The other 23 use different APIs and were not tested as opt-in.
