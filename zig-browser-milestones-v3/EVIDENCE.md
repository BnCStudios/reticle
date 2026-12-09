# Verified checkpoint index — December 8, 2026 UTC

Only rows with a successful run appear in this ledger. The previous twelve
checkpoints are not counted here. Repeated build modes, reused documents,
and individual assertions are not additional checkpoints.

| ID | Verified behavior and reproduction |
|---|---|
| 13 | One real single-process IPv4 loopback Sluice-to-Zig-to-Burin frame; see `zig-browser-runtime-v3`, `zig build audit`. |
| 14 | The source label and four-coordinate rectangle agree between the JSON actions and independently parsed Burin SVG. |
| 15 | A non-success response or a rejected frame publishes zero snapshot bytes. |
| 16 | Exact cap accepted; larger declaration and early EOF rejected; an idle peer meets the explicit elapsed bound, with no snapshot. |
| 17 | Media, redirects and encoding fail closed in real loopback tests. |
| 18 | Two real connections yield byte-identical complete snapshots on identical inputs; changing input changes both views. |
| 19 | Rebuilt from an extracted ZIP and generated SVG and agent JSON; all three generated files match the bundled example byte-for-byte. See `verify_unpack.py`. |
| 20 | Debug and ReleaseSafe run the same 14 CLI scenarios; each runtime audit had 7/7 build steps. No repeat-count inflation. |
| 21 | Real HTML style blocks enter the cascade through the installed `zig-css-intake snapshot` binary. See `zig-browser-css-intake`, `zig build audit`. |
| 22 | Actual inline declarations override the appropriate individual properties; attributes remain bound to the original elements. |
| 23 | Separate stylesheet blocks prove both specificity and source-order tie breaking. |
| 24 | CSS-hidden subtree has no projected layout or actions; a disabled control keeps its geometry but loses actionability. |
| 25 | Native loopback proof: authored and inherited colors reach the actual Burin SVG glyphs; inline color wins when supplied. See `zig-browser-styled-runtime-v3`. |
| 26 | Stylesheet width and height, ID specificity, and inline height change both the independently parsed Burin SVG rectangles and the action map; subsequent vertical flow moves accordingly. Positive integer px are supported for layout-owning blocks; unsupported and overflow cases fail atomically. |
| 27 | Unsupported style syntax/mode and capacity failures preserve the previous frame; rejected CLI loads produce no partial JSON. |
| 28 | A single Zig executable fetches real loopback HTML, computes supported style/layout, paints via Burin, and emits the matching agent map. Composed subset: ASCII text, simple color/display cascade and bounded integer-pixel sizes. |
| 29 | Real fixture session CLI navigates through Back and Forward; see `zig-browser-session-v3`, `zig build audit`. |
| 30 | After a new page commits, forward history from the old branch is unreachable. |
| 31 | Failed document publication preserves the old committed frame and forward branch. |
| 32 | Revisited history entries get fresh revisions and old action tokens remain stale. |
| 33 | An action token from one tab fails against another tab, even for the same fixture. |
| 34 | Actual fixture CLI scopes bounded volatile data to trusted synthetic origins across navigation and tabs, and a fresh process starts empty. No live-network or browser storage claim. |
| 35 | Actual pinned Sluice fetches two loopback origins in one persistent native history CLI; Back/Forward restore exact respective paints without refetching and publish fresh handles. See `zig-browser-network-history-v3`. |
| 38 | Actual Zig WASM runs through the production host with a DOM test double and exports a versioned field-allowlisted trace. See `zig-browser-trace-v3`, `sh run-tests.sh`. |
| 39 | Trace verification rejects changed sequence, actor, revision, selection and outcome or a valid prefix. |
| 40 | Fresh record and verify processes agree on the entire 11-transition trace. No Sinebar claim. |
| 41 | Pinned native Sinebar encodes and decodes SBTR, then an independent native browser process matches all 16 records. Changed final response and legitimate prefix both fail. See `zig-browser-sinebar-v3`. |
| 42 | Real JavaScriptCore and Duktape C runtimes run the same fixed local fixtures. Both lack the browser event/timer host; only JavaScriptCore produced a Promise continuation by the next evaluation. Suitable for selecting further experiments, not a production engine choice. |
| 43 | On a fixed trusted fixture, an actual Node JavaScript listener receives a typed activation and Zig commits one SVG/agent revision. This does not execute page JavaScript. See `zig-browser-event-lab-v3`. |
| 44 | Fifteen fresh trusted fixture processes repeat the same listener, microtask, promise and next-task order byte-for-byte. |
| 45 | At each operation budget from zero through five, the fixed fixture publishes no frame. A fresh invocation with six operations completes, and the native frame also passes atomic retry. General script resource sandboxing is not claimed. |
| 46 | Native conformance: 10 fixture contracts and 5 reused-document TCP integration cases pass. See `zig-browser-conformance-v3`. |
| 47 | Six distinct standards gaps are reported separately; a stale known-gap marker causes a nonzero result, not a silent pass. |
| 52 | A Linux controller isolates the actual native snapshot in a separately bounded process, validates its complete reply, and reaps a stopped worker at deadline. No OS security-sandbox claim. See `zig-browser-worker-v3`. |
| 53 | Actual termination before handler dispatch and after receipt but before publication leaves the previous frame and revision intact. A subsequent worker succeeds. |
| 55 | Actual native page projection contains a policy-like extra control, but its source cannot change the independently supplied route grant. Owner grant positive control grants the same inert sink; denials emit no receipt, and no raw page input or handles appear in the typed audit. Fixture trust channel only. |
| 57 | The comparator emits an explicit incomplete result and null ratio when Chromium is missing. Its CLI and contract tests also distinguish wrong from unavailable. See `zig-browser-comparison-v3`. |

Not verified: real mouse/keyboard input, general sites, WPT, JavaScript DOM
execution, Caisson, browser-wide Sinebar replay, or a paired Chromium run.
The comparator verified the Zig side on eight fixtures. There is no speed ratio.
