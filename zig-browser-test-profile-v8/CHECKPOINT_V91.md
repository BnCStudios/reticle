# Checkpoint 91: flex layout, CSSOM, optional chaining, and parser scripts

| Scope | Verified / full pinned inventory | Coverage | New |
|---|---:|---:|---:|
| CSS WPT variants | 2,784 / 40,514 | 6.87% | +31 |
| JavaScript Test262 originals | 8,402 / 53,832 | 15.61% | +48 |
| HTML tree construction | 1,952 / 1,973 | 98.94% | +2 |
| Original desktop site profiles with a native frame | 0 / 10 | 0% | 0 |

- **CSSOM:** 30 whole shorthand fixtures and one whole clip-path fixture. Nineteen required implementation changes, and 12 already worked and were newly verified. All 5,666 previously verified specified-value observations were unchanged. [Original-fixture proof](../zig-browser-compliance-v5/standards/goal-css91/cssom-shorthands/)
- **JavaScript:** optional chaining and logical-assignment semantics account for 32 fixes, with another 16 complete existing behaviors newly verified. All 16,573 earlier diagnostic outcomes were unchanged. [Test262 proof](../zig-browser-compliance-v5/standards/goal-js91/)
- **HTML:** the opt-in parser harness runs bounded parser-inserted classic scripts and lets `document.write` feed the same tokenizer. Two original cases now match WPT and Chromium. On the final JS module, all 1,950 previously scored CLI outputs remained unchanged. Four candidates need DOM mutation during parsing; 17 reference splits remain uncredited. This does not enable script execution by default. [Parser proof](../zig-browser-compliance-v5/standards/goal-html91/)
- **Layout:** sticky flex rows, nested flex with signed gutters, and bounded main-axis auto margins matched 76 authored full-frame comparisons. All 2,067 default-profile outputs were unchanged. Unmodified [Bootstrap Dashboard](https://getbootstrap.com/docs/5.3/examples/dashboard/) now clears its sticky navbar and nested grid row built with flexbox, but still fails on the live offcanvas subtree inside the sidebar flex item. No frame or new WPT credit from the layout work. [Layout and exact-site proof](../zig-browser-compliance-v5/standards/layout-v91/)

[Integrated verification](verification-v91.json)
