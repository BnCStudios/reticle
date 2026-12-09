# Next 50 Zig browser checkpoints

This starts after the 12 prior checkpoints. Each row is a new capability with an observable pass condition. No row counts until the named behavior has run at the stated boundary. Three levels are distinct: subsystem, integrated local runtime and real browser. Release gates remain separate. No Chromium win is implied.

## One running browser: 13–20
- **13. Single-process network-to-frame:** On real loopback, one Zig process fetches a page via Sluice and emits its Burin paint and agent map; no transport or parser subprocess.
- **14. Matched rendered action coordinates:** Independently read the network-derived SVG; match the emitted action rectangle and confirm descriptive name came from the served HTML.
- **15. Transactional network failure:** A rejected live response yields a nonzero exit with zero frame bytes, even if it contains apparently usable HTML.
- **16. Network bounds enforced by the composed entry point:** Oversize, incomplete and timed-out controlled responses terminate without a published frame; measure the deadline from the test driver.
- **17. Network response policy:** Redirect and unsupported media/encoding cases are rejected by the composed entry point, with a nearby valid content control.
- **18. Repeatable live capture:** Two identical fixture responses yield byte-identical full frames despite different loopback connections.
- **19. Full local workflow packaged:** One supported command starts the controlled fixture, takes a real native frame, and emits a viewable SVG plus agent map, usable after extracting the bundle.
- **20. Local runtime build modes:** End-to-end fixture suite passes in Debug and ReleaseSafe without changing observable output.

## Styles from real HTML: 21–28
- **21. Actual embedded stylesheet intake:** Read supported rules from real HTML style blocks rather than caller-supplied metadata.
- **22. Actual per-element style intake:** Inline declarations remain tied to the intended element, with precedence verified against author rules.
- **23. Specificity and document order:** On one document, confirm type/class/ID conflict and equal-specificity tie both resolve correctly.
- **24. Cascade reaches the frame:** From HTML alone, a CSS-hidden control loses both visual and agent projection, with a visible sibling control.
- **25. Paint picks up declared colors:** Inspect the actual painted output for author colors, with known baseline and an inherited/default behavior control.
- **26. Layout picks up authored dimensions:** CSS choice changes visible geometry and agent rectangle by matching values.
- **27. Unsupported CSS stays bounded:** Report unsupported rules without applying them; reject an over-budget document without a partial style commit.
- **28. Styled native network composition:** Complete 21–27 as applicable through a single loopback fetch/render path; report unsupported behavior.

## Navigation, state and input: 29–37
- **29. Tab-local committed history:** A fixture session navigates A→B→Back→Forward and verifies both content and current entry.
- **30. Branching history:** A navigation after Back discards forward history only after the new page commits.
- **31. Failed navigation rollback:** Failed resolution or projection changes neither history, emitted frame, nor action validity.
- **32. Revision stability guarantees:** Revisited history entries get a fresh monotonic revision; old named action handles reject.
- **33. Tab handle isolation:** Equal-looking actions in two tabs cannot authorize one another.
- **34. Origin storage isolation:** Same-origin controlled fixture retains declared state while a second origin gets no copy.
- **35. Real network history:** Cover navigation and Back/Forward through the running browser, not only the session fixture adapter.
- **36. Physical pointer parity:** A real human pointer activation and same-frame named agent activation independently reach the same visible outcome.
- **37. Physical keyboard parity:** Tab/Enter, accessible name and agent activation reach the same outcome through actual input delivery.

## Deterministic execution and replay: 38–45
- **38. Validated trace export:** An actual Zig fixture run emits a versioned trace with revision, action disposition and no form values.
- **39. Trace consistency:** Replay validates monotonic sequence, rejects wrong revision/action outcome and requires total-step completion.
- **40. Cross-process replay:** Independent fresh processes on the same fixture yield matching verified trace evidence.
- **41. Actual Sinebar producer/consumer replay:** Version-pinned Sinebar verifies a complete native browser trace, with a controlled negative.
- **42. JavaScript realm decision locked:** Exercise two scoped implementations on the same fixture/constraints, then record why one wins or both fail; no generic evaluator exposed.
- **43. Minimal DOM event path:** In an isolated benign fixture, registered script receives typed click or input event and changes the shared committed frame.
- **44. Deterministic task ordering:** Known synchronous, queued and microtask order yields identical trace in repeated clean local runs.
- **45. Script budget and rollback:** Bounded benign long work fails predictably; fresh navigation still succeeds and publishes correct state.

## Compatibility, isolation and Chromium: 46–62
- **46. Native CLI conformance corpus:** Run distinct self-authored HTML/semantics fixtures and report each result through the Zig entry point.
- **47. Known gaps never counted as passes:** Expected gaps, stale gap markers and real regressions are separately detected in executable corpus reports.
- **48. Independent oracle fixtures:** Compare nontrivial HTML projection to a separately generated browser reference, preserving exact fixtures and expected outputs.
- **49. Pinned WPT subset enrollment:** Archive revision and provenance and run relevant tests with explicit executed/skipped/failure totals.
- **50. Focus-order compatibility:** Run supported realistic nested controls against an independent browser result, with exclusions explicit.
- **51. Basic form compatibility:** Verify labels, default values and successful local form semantics against a reference where implemented.
- **52. Worker boundary:** Execute parsing/layout out of process, with fixtures proving bounded resource usage and no hung controller.
- **53. Crash recovery:** Terminate the controlled worker at two lifecycle points and confirm old frames survive or become unusable as designed.
- **54. Capability-only Caisson adapter:** Run a synthetic consent and revocation fixture; inspect that the browser gets only handles, no raw credentials.
- **55. Trust-boundary negation:** Owner-approved synthetic page text cannot grant new agent capabilities; verify independent policy decisions and sanitized trace.
- **56. Runnable equal-work comparator:** One command checks both engines against the same semantic oracle before emitting a ratio.
- **57. Comparator no-result behavior:** Missing engine, wrong answer, or incompatible workload returns a clearly typed no-result with no ratio.
- **58. Same-host Chromium correctness:** Both real engines meet the same local fixture contract on the same host before measuring.
- **59. Cold-start p50/p95:** Measured from process launch through verified output; separate cold-vs-warm labels, environment and versions.
- **60. Warm navigation p50/p95:** Same prestarted workload and document on both engines, with repeat counts and sample variability.
- **61. Human-and-agent task cost:** Compare successful full actions on the same fixtures; count observations, input steps and result validity as well as elapsed time.
- **62. Bounded comparative claim:** Publish only within the private project a reproducible scorecard with wins, losses, unsupported features and remaining fleet limitations.

