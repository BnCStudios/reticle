# Conditional stylesheet reload on an owned scroll journey

`zig-styled-browser PORT --document-path PATH --local-journey --revalidate-local
--owned-scroll --owned-auto-restore --font-regular FILE` can use the same
already-authorized pinned static route roster as ordinary owned scroll.
Include the two to three existing `--owned-static-route PATH HTML_SHA
CSS_PATH CSS_SHA` entries. This is a literal 127.0.0.1 loopback profile.

* HTML is fetched fresh and independently verified every time a page is
  prepared. The only validator is scoped to the currently committed
  document owner, exact same stylesheet path, representation and port.
  No validator crosses documents, even if both use the same CSS URL.
* A matching 304 contributes no wire body. The retained copy must still
  pass the exact CSS byte digest and real owned viewport/layout admission.
  A differing fresh 200 never overwrites a pin or the committed CSS cache.
* Scroll and resize are transport-free and keep their separately held CSS;
  a no-store result releases its HTTP validator without deleting live paint
  inputs. Resize, Reload and Back/Forward preserve the existing independent
  entry state/rollback contracts. Automatic restoration keeps or clamps the
  selected entry's offset, without consuming Forward on Reload.
* Script, click-event, keyboard-focus and parent-edge owners, external
  origins, byte-encoding/capture modes, and arbitrary request authority
  remain excluded. No generic HTTP cache or BFCache semantics are claimed.

Run the exact installed gate:

```sh
python3 -B tests/conditional_scroll_journey.py --native zig-out/bin/zig-styled-browser \
  --chromium /path/to/pinned/chrome-headless-shell \
  --font /usr/share/fonts/truetype/noto/NotoSans-Regular.ttf
```

The gate checks two immutable, authored page bodies and shared stylesheet
over actual loopback. It compares initial/Back reload and Forward action
bounds, both independent offsets, and actual style/media results to stock
Chrome, and checks exact conditional/no-payload wire outcomes on a single
owner. Malformed/unsolicited 304, changed CSS/HTML pins, and no-store
retirement are separate native controls, not new Chromium behavior or
standards inventory credit.
