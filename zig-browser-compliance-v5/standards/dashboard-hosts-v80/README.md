# Dashboard: prove three unreachable rules without changing the page

The opt-in Chromium stock fixed-first-frame profile now proves that three
additional archived author rules cannot match this immutable document:
the spin button, the exact search-type attribute selector, and the exact
search-type-attached cancel-button pseudo. The spin proof is limited to
recognized non-number source input types. The search proof overapproximates
raw type attributes on **all** elements (not just input elements).
Ambiguous raw spellings and potentially live controls remain refusals.
Portable or mutable modes do not adopt these assumptions.

The same [Dashboard URL](https://getbootstrap.com/docs/5.3/examples/dashboard/)
was replayed with the original response and two SHA-pinned CSS assets, no
network fetches or modified page/source bytes. It moves from normalized
rule 67, byte 9315 to rule 70, byte 9497. The next unsupported selector is
the bare WebKit search-decoration pseudo. No full Dashboard image exists.

- `reference.py`: original Chromium receipt plus real text, number, and
  search controls. The archive must provide the three original byte-pinned
  response bodies listed in the script.
- `replay.py`: exact original native requests, one authored RGB comparison,
  and refusal controls (including actual search, encoded or duplicate type,
  mutable scope, compound/generalized selectors, and bare cancel pseudo).
- `intake-tests.txt`: 191 ReleaseSafe intake and rollback checks.
- `container-regression.json`: all 14 previous opt-in container frame
  comparisons retained against pinned Chromium.
- `standard-differential.json.gz`: paired previous/current output for 2,067
  exact prior WPT HTML source/reference files in a common standards profile.
  Not a new scored WPT run.

Neither the standalone controls nor the site-loading milestone add public
suite credit. CSS 2,467/40,514 (6.09%); JavaScript Test262
7,113/53,832 (13.21%); inert HTML tree 1,933/1,973 (97.97%).
