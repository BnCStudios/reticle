# Chromium parity by specification

**Goal:** approach Chromium's observable HTML/CSS/JavaScript behavior in pure
Zig. Chromium is an independent reference, not a runtime dependency. A
portable recorded scope makes a 100% claim falsifiable. It is not a claim
that every web standard is implemented, or that Chromium itself implements
every standard. For each pinned run, publish the actual result, the full
enrolled denominator and intentional exclusions with reasons. Unknowns,
not-run tests and unsupported behavior inside that denominator are not passes.

| Track | What to implement and compare | Primary spec | Evidence framework |
|---|---|---|---|
| HTML input | Byte decoding, preprocessing, tokenizer state transitions, attributes, references, script/RCDATA/RAWTEXT | [WHATWG parsing](https://html.spec.whatwg.org/multipage/parsing.html#parsing), [named references](https://html.spec.whatwg.org/multipage/named-characters.html), [Encoding Standard](https://encoding.spec.whatwg.org/) | WPT html tokenization/tree-construction cases; Chromium DOM projection first, then exact nodes, namespaces, attributes and token coverage |
| HTML tree | Effective insertion modes, implied tags, formatting reconstruction, table foster parenting, templates, foreign content, malformed recovery | [WHATWG tree construction](https://html.spec.whatwg.org/multipage/parsing.html#tree-construction) | WPT parser fixtures and independent Chromium holdout; preserve doctype and template observable gaps |
| HTML document behavior | Elements, forms and validation, load and iframe behavior, navigation, focus and interaction | [HTML Living Standard](https://html.spec.whatwg.org/) | WPT testharness and WebDriver integration; actual user interaction separately from synthetic events |
| CSS cascade | Syntax, values, selector matching, specificity, layers, inheritance, computed style and media queries | [CSS Snapshot 2026](https://www.w3.org/TR/2026/NOTE-css-2026-20260622/), [CSS Cascade](https://www.w3.org/TR/css-cascade-5/), [Selectors](https://www.w3.org/TR/selectors-4/) | WPT CSS testharness/reftests; pair Chromium computed styles and computed-value reasons, not just visibility |
| CSS layout and paint | Box geometry, inline/block/fragmentation, flex/grid, transforms, scroll and fonts, then actual painting | [CSS Snapshot modules](https://www.w3.org/TR/2026/NOTE-css-2026-20260622/), [CSSOM View](https://www.w3.org/TR/cssom-view-1/) | Pair same viewport, fonts, scale and settings; compare boxes separately from screenshots and WPT reftests |
| ECMAScript | Lexical grammar, evaluation, realms, builtins, modules, jobs and exceptions | [ECMA-262](https://tc39.es/ecma262/) | [Test262](https://github.com/tc39/test262), track metadata flags, harness includes, features, parse/runtime negative phase, and authored Chromium pairs |
| Browser JavaScript | DOM/Web IDL, events, task/microtask rules, page API effects, origin boundaries | [DOM Standard](https://dom.spec.whatwg.org/), [HTML web app APIs](https://html.spec.whatwg.org/multipage/webappapis.html), [Web IDL](https://webidl.spec.whatwg.org/) | WPT testharness/WebDriver with Chromium API trace; Node or primitive JS tests cannot stand in for the web host |
| Cross-layer behavior | One committed state from HTML through style, script, paint and human/agent input | Apply the component specs above | WPT when applicable, separate actual paired Chromium end-to-end interactions and full reference screenshots; performance only after correctness |

## Run levels

1. **Zig contract:** native unit/CLI regression and budget checks. Useful;
   does not certify Chromium behavior.
2. **Paired Chromium:** record version, input hashes, viewport/scale/mode,
   both outputs, and first differing observable. Keep an independent
   holdout after targeted repairs. Do not fix expected values to match Zig.
3. **Upstream standards:** exact source revision, licenses and file hashes.
   The [Test262 interpretation rules](https://github.com/tc39/test262/blob/main/INTERPRETING.md)
   and [WPT runner](https://web-platform-tests.org/running-tests/from-local-system.html)
   define the broad harness work. Bootstrap with the exact pinned Test262
   subset and the [WPT reftest](https://web-platform-tests.org/writing-tests/reftests.html)
   below, but do not label a narrow adapter as the official full runner.
4. **Release gate:** for a declared scope require all included upstream
   tests to run with proper harness metadata, no regressions in existing
   match IDs, and separate matching browser integration evidence.
   If Chromium and a standard diverge, record both with a versioned
   decision instead of silently changing the normative result.

The staged HTML oracle can improve tree construction before being used by the
styled browser. The current style/script path still has a source-backed
parser contract; no HTML-oracle match is credited as CSS/JS integration.
Prioritize carrying source spans and attributes through one document tree
before migrating those consumers. The official local WPT environment,
complete Test262 harness, async script and WebDriver coverage remain
dedicated workstreams, not badges granted by the current subset.
