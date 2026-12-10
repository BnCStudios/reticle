# Move 37: nested container guard chains

The opt-in fixed first-frame route now preserves up to four authored size-container guards per qualified leaf, in source order. Each guard is evaluated independently against the same eligible ancestor and exact content-box width. The rule enters the cascade only if all guards match. An unresolved guard still refuses publication, even if a different guard is false. Query guard counts remain per selector-reached leaf.

Media inside and between the guards remains in the established certified media pass and reads the viewport independently; container evaluation never uses it as a fallback for unresolved layout. Layers wrapped around groups preserve exact compiler ordinals, rule identities and layer ranks. Defining layers inside a container remains out of scope. The source stylesheet hash distinguishes opposite guard chains even when their compiler carrier is identical.

The actual native snapshot CLI and pinned Chromium matched full RGB, exact padded content width and both action rectangles on all 13 owned cases. These cover true/false in either guard, logical inline-size, negation, four scopes, media inside or outside, layered priority, and duplicate compiled leaf text in different guard chains. The v83 baseline and the candidate opt-out still refuse all 13 with no partial frames. Six additional controls reject a fifth guard, nested layer changes, and invalid or unproved branches.

Retained 27 prior authored full RGB captures, including byte-identical v83 snapshot JSON for all 13 prior fractional cases. One prior refusal (media nested in a container, unchanged owned input) now certifies and matches Chromium. Retained the other 33 prior negative controls. The ReleaseSafe intake suite passed 198/198. The historical 2,067-file opt-out check detected no stdout, stderr or exit changes, not a WPT scoring rerun.

No named, nested physical, or multiple host selection; no dynamic DOM, partial frame, real site, or WPT credit. The exact scripted WPT container-nested.html has additional names, height, and script-harness requirements.

## Reproduce

Requires pinned Chromium Headless Shell 158.0.8127.107, Python with Pillow and Playwright, and Inkscape. The comparison uses the native styled snapshot CLI, not the detached model.

    python3 verify.py --baseline /path/to/v83 --candidate /path/to/v84 \
      --chromium /path/to/chrome-headless-shell --out /tmp/result.json

The two bundled retention verifiers adapt the previous authored checks: one promotes the fixed media-in-container negative control into a Chromium-verified positive, and one compares v83 and v84 accepted output byte for byte. They use the same baseline and candidate flags; the v79 verifier takes output directory, and the v83 verifier takes an output JSON path. Binary hashes may differ across otherwise equivalent debug builds.
