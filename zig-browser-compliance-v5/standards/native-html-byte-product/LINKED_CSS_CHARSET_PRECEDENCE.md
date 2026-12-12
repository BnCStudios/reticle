# UTF-8 transport wins over an in-body stylesheet preamble

A checked same-origin HTTP UTF-8 declaration supplies the stylesheet encoding independently of the HTML encoding. After existing raw response validation, linked intake can omit one syntactically exact zero-offset `@charset "...";` preamble from its parsed view. It never uses the weaker label to select a decoder. Only a bounded ASCII token-shaped label is supported in this projection; empty, non-token, malformed, and excessive inputs still fail closed. A missing transport declaration does not acquire this authority merely because the HTML is UTF-8 or the sheet has a BOM.

No route, MIME, CORS, or size policy changes. The old CLI, foreign and imported stylesheet callbacks do not gain transport authority. The parser still sees an original UTF-8 slice, not generated CSS. Subresource integrity checks the complete raw response; hashing a byte-for-byte projected valid stylesheet after removing the preamble doesn't authorize the complete body.

The [CSS Syntax byte-stream rules](https://www.w3.org/TR/css-syntax-3/#input-byte-stream) establish the precedence. Two unchanged test pairs from the pinned WPT corpus independently demonstrate Chromium behavior. In `at-charset-002.xht`, the original HTTP Shift_JIS header beats the original Windows-1252 preamble. In `at-charset-042.xht`, the original UTF-8 BOM beats the original UTF-16BE preamble. The score for this patch does not include either case: the narrow candidate neither implements Shift_JIS intake nor admits BOM-only conflicts.

## Replay

Run `linked_css_charset_precedence.py --wpt <pinned-wpt-root> --wpt-receipt <reference.json> --native <styled-candidate> --chromium <pinned-chrome> --font <pinned-noto-sans> --out <candidate.json>` using this directory. The harness verifies the exact WPT document, stylesheet and header bytes against pinned digests before opening Chromium. The second matrix consists of 24 same-input styled positives for a UTF-8 header and a stale preamble in legacy-encoded HTML, 24 deliberate existing refusals without the authority, three malformed-preamble refusals, and one raw-integrity refusal. Use `--reference-only` only for the wave381 baseline or equivalent and never to certify the candidate.

Also run the unchanged 39-case linkage matrix directly via `linked_css_transport_product.py` after compiling. The root compiler should continue to replay the normal release retention gates and previous HTML/CSS BOM products.
