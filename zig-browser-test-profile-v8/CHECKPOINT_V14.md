# Zig headless browser: checkpoint 14

Fixes are measured on the same source inputs, Chromium executable,
and test criteria as checkpoint 13. Active upstream tests and production
dependencies were not added. The official full WPT runner is still
separate from these local comparators.

- **HTML projection:** 1,050 → 1,107 of the 1,109 Chromium-observed cases.
  Zig also matches 1,107 of the pinned upstream expectations. Four
  `search-element.dat` cases have a different Chromium and upstream result;
  Zig matches the pinned upstream side in two and Chromium in the other
  two. All 1,105 cases where the two references agree now match both.
  The 864 excluded records are still excluded. This is not HTML APIs,
  document fragments, production-default parser migration or browser-wide
  compliance. See the [HTML parsing specification](https://html.spec.whatwg.org/multipage/parsing.html).
- **JavaScript:** 265 → 330 of the same 399 enrolled standalone Test262
  cases, no execution mismatches and 69 engine gaps. Chromium matched
  all 399. Native Zig now implements bounded primitive operator coercion,
  right-associative exponentiation, named updates and script-level
  `var` hoisting; the separate 29 Chromium primitive controls pass.
  This does not cover the additional 53,433 standalone cases outside
  the current adapter.
- **CSS:** Added actual bounded custom-property cascade, inheritance
  and `var()` substitution including fallback and cycle rules. Both
  of the existing CSS WPT shard's measured mismatches resolved, so
  paired passes went from one to three (154 unsupported). Geometry
  stays 21/24. See [CSS_VARIABLES_V14.md](CSS_VARIABLES_V14.md) for the
  separate, category-wide comparison and six authored controls.

## Reproduce

Start with [UPSTREAM_V12.md](UPSTREAM_V12.md). Use immutable checkpoint-13
reports for `-Dupstream-baseline=...` (copy them to `wide_html_report.json`,
`wide_js_report.json` and `wide_css_report.json` in a clean directory).
`test-extended` continues to guard the earlier known behavior. For
independent test results, see the exact report JSON files in this bundle.
