# Checkpoint 28: keep real CSS variable dependencies beyond the old limit

The Move 37 static profile can now store **up to 512 distinct custom
properties** in a bounded heap-backed resolver, with a separate 64 KiB
expansion budget. A large custom-only rule compiles into compact,
arena-owned inputs. Existing normal declaration, selector, and rule
limits remain in place, and the ordinary non-opt-in resolver still
uses 24 entries. Unresolved and cyclic values retain their existing
semantics and computed parent values are inherited before child overrides.

Certificate admission still checks the exact stylesheet and document.
It can now prove an exact, unflagged `[data-*=value]` selector absent when
the DOM really lacks that value. Ambiguous syntax and unresolved attribute
decoding cannot establish absence. An actual match stays in the cascade.

## The actual Bootstrap replay

Both exact stylesheets are fetched from the bounded offline replay and
the primary stylesheet's authored integrity hash is verified. The
certificate now clears rule 1 with **85 of its 117 custom declarations
retained** conservatively for this full input set. It then rejects rule 2,
`[data-bs-theme=dark] { color-scheme:dark; … }`. The original document's
visible navbar actually carries that attribute (the pinned Chromium
reference computes `dark` on it). It cannot be pruned just because the
root has `data-bs-theme=auto`. There is still no native Dashboard frame.

The next-step Chromium-only control demonstrates why that behavior
matters: an authored dark color scheme is inherited by a nested button
and changes its native-provided colors. A `light dark` list instead uses
the user preference in the matching cases. See
[CSS Color Adjustment](https://www.w3.org/TR/css-color-adjust-1/#color-scheme-prop).
This is reference evidence, not already implemented Zig support. The
standalone Zig color-scheme parser and selection tests are next-step
groundwork; the module is not wired to style or paint.

## Evidence

* Six larger-roster controls: four native pages match pinned Chromium on
  79 observed color/geometry pairs; two matching dark-theme variants
  refuse (including an entity-encoded attribute).
* One fixture retains all 117 exact original declarations and paints 41
  button samples from distinct color/size dependencies, including late
  values. Another checks all 36 native widths after a descendant overrides
  the parent variable's source. The 117 figure describes retention, not
  an individual paint comparison for every one of those 117 values.
* Four extra dependency controls record inherited width (20px stays 20px
  after the child changes the basis to 90px), a registered non-inheriting
  value (Chromium 8px, native refuses), and the importance of unpainted
  flow (a hidden predecessor moves Chromium's button down 40px, native
  refuses to certify both unsupported hidden cases).
* Boundary tests cover 512 entries, precise 64 KiB expansion, allocation
  failures, cycle publication, and a projected exact-fit stylesheet.
  The latter exposed an extra-separator issue, now fixed and covered.
* 34 existing 1 MiB-stack loopback checks and the previous 12 certification
  checks still pass. Source-only archive; raw third-party CSS and
  screenshots are not included.

    zig build test-compact-css \
      -Dchromium=/path/to/pinned/chrome-headless-shell \
      -Dstyled-candidate=/path/to/zig-styled-browser \
      -Dbootstrap-css=/path/to/frozen/bootstrap.min.css

The final native executable reran all 4,716 admitted static CSS pairs with
3,258 available pinned Chromium reference attempts. All 99 previously
verified paired passes remained; 4,542 native cases are still unsupported.
This is not browser-wide parity. The standalone `color-scheme` grammar
probe has 38 matching in-scope outcomes against Chromium, not engine
style/color support.
