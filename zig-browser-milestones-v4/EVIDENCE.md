# Verified CSS/JavaScript development evidence — Checkpoint 04

No previous tranche checkpoint is counted again. Standalone kernels, native controlled HTML, TCP and independent reference are different verification boundaries. Test sources and native entry points are in the bundle.

| ID | Evidence |
|---|---|
| 63 | Cascade Debug/ReleaseSafe: grouped selector arms contribute their own matching specificity. |
| 64 | Native intake HTML fixture uses actual parent chains; wrong descendant path does not match. |
| 65 | Native intake and real HTTP paint: direct-child selector reaches the matching derived color; nested negative control differs. |
| 66 | Cascade and intake distinguish present empty/boolean attributes from missing attributes. |
| 67 | Selector and intake test literal values, ASCII character reference decode, and exact value matching. |
| 68 | Native intake counts parsed element siblings for first-/last-child; source text nodes do not become element siblings. |
| 69 | Native intake state test covers disabled fieldset and its first-legend exception, not arbitrary HTML form semantics. |
| 70 | Cascade test distinguishes the explicit root element from ordinary candidate nodes. |
| 71 | Native stdin test proves important author rules beat normal inline and important inline wins the tie. |
| 72 | Actual Sluice TCP + Burin runtime checks nested selectors, conflicting specificity, glyph colors, and consistent action labels. |
| 73 | Actual Burin SVG parses authored control and non-control backgrounds; adjacent glyphs/actions stay independent. |
| 74 | Actual Burin SVG shows four authored border edges plus one full action rectangle; width includes the specified border. |
| 75 | Native kernel and composed CLI reject over-limit/unsupported styles atomically; boundary near unsupported media proved. |
| 76 | Layout native test proves unequal top/right/bottom/left padding offsets text and action area. |
| 77 | Layout native boxes shift adjacent flow and margins remain outside hit rectangles. |
| 78 | Layout native tests verify content-box versus border-box, including border and line-count change. |
| 79 | Native layout/HTML stdin nowrap works where it fits; oversized nowrap rejects without partial output. |
| 80 | Native HTML stdin and layout tests preserve explicit spaces and newlines in preformatted text. |
| 81 | Native layout test preserves labeled byte spans and explicit blank lines while pre-wrap breaks at word boundaries. |
| 82 | Actual SVG and action map agree at two selected widths; media rule can swap which button is visible. |
| 83 | Actual runtime scroll replaces offscreen action and reports rectangle identical to translated Burin SVG. |
| 84 | Actual partial clipping test checks exact visible action rectangle and matching SVG glyph clip paths. |
| 85 | Actual stdin and loopback executions produce byte-identical default snapshots; stdin exact byte cap and over-limit are tested. |
| 87 | Native JS executable checks actual comments, literal tokens, invalid escapes and bounded source/token/depth limits. |
| 88 | Native JS eval verifies grouping, precedences, associativity, remainder and decimal exponent behavior. |
| 89 | Native JS eval verifies operand-valued short-circuit, strict comparison and skipped host calls. |
| 90 | Native VM tests prove mutable assignment and commit/rollback across caller-held State invocations; page handlers still get fresh local VM binding scopes. |
| 91 | Native JS core tests reject const writes and temporal dead zone access with previous state intact. |
| 92 | Native CLI executes only the selected if/else branch and checks scope; lazy ternary independently regression tested. |
| 93 | Native evaluator handles UTF-8, hexadecimal/UTF-16 escapes and bounded concatenation; DOM tests additionally prove edited text is escaped markup. |
| 94 | Explicit execution fuel on the actual Zig CLI: 1+2 fails at three steps and succeeds at four. VM test confirms an earlier assignment is not committed on fuel exhaustion. |
| 95 | Native VM and DOM tests exercise evaluated typed dotted host arguments, disallowed names and skipped host effects. |
| 96 | Actual compiled Zig CLI interprets source from stdin without calling any external JS interpreter. |
| 97 | 20 fixed supported/invalid source examples agree with optional independent Node reference; this is test-only, not the production engine. |
| 98 | Actual HTML fixture binds Zig script block or a restricted inline button handler to typed activation. |
| 99 | Native scripted page queries named element text, visibility and disabled state with safe missing-target behavior. |
| 100 | Actual scripted page publishes text and action changes together; composed Burin runtime paints that same frame directly. |
| 101 | Actual handler hides Confirm and reveals Finish; SVG and named action map agree after a single revision transition. |
| 102 | Actual typed host or relayout failure discards staged edits, leaving prior page/revision intact and allowing retry. |
| 103 | Actual multi-action HTTP run rejects stale revision with no partial output; scripted Page tests show fresh valid follow-up. |
| 104 | Actual disabled control remains painted but is unavailable for scripted activation; native page tests verify restoration. |
| 105 | Native event CLI verifies capture, target, bubble and current-target ordering across a real fixture tree. |
| 106 | Native event CLI verifies cancelable versus passive request and propagation distinction; script round-trip exposes cancellation status. |
| 107 | Native event CLI tests successful once removal, explicit removal and repeated stable registration order. |
| 108 | Native dispatcher verifies bounded FIFO and error rollback of queue and once-listener state; no physical inputs. |
| 109 | One native page uses real events, Zig VM, CSS and one shared layout for the Burin SVG and named agent map. |
| 110 | Actual Sluice TCP controlled fixture reaches revisions 1–3 in the composed native executable with no JavaScript child process. |
| 111 | Extracted source rebuilds and replays the static and native-script demonstrations byte-for-byte, and separately audits JS, DOM and events. No prebuilt programs included. |
| 112 | Native ELF inspection shows no dynamic section; build uses unchanged Burin/Sluice pins and all new logic is Zig. Python/Node only verify. |

## Open

86, independent CSS browser reference, remains unverified. The build executor lacks a runnable independent browser, and the cloud browser would not open the local fixture route. Native comparisons are not browser standards tests. The 13 remaining checks from checkpoint 03 stay open, including physical pointer/keyboard parity, real browser comparisons, standards fixtures and Caisson. No claim of full CSS, full ECMAScript/DOM, arbitrary sites, Chromium parity or a speed win.
