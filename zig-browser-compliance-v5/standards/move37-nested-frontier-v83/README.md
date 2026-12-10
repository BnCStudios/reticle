# Move 37: nested container frontier

This is a measured gap report, not a renderer change or evidence of dynamic container support. No WPT pass credit is claimed.

The native v82 renderer and isolated v83 fractional-container candidate returned identical results on the 11 owned fixtures at 400 × 160. Stock Chromium ran all owned fixtures offline with page scripts disabled and produced the observed target colors.

- One fixed inline-size host still works through an intervening ordinary, ineligible block.
- Nested container guards (both true, only outer false, or only inner false) and a media group inside a container group all stop at UnprovedNestedContainerScope. The collector rejects nested nonqualified marks; its leaf metadata currently holds only one scope.
- A second eligible host, either nested or a sibling, stops at UnprovenContainerFrame. Chromium demonstrates that a nearer eligible host that fails its condition does not fall back to a farther host that would pass it.
- A named condition without a matching host also stops at UnprovenContainerFrame: the frame stage currently rejects names, separate from the singleton host gate. Size containment on the block axis stops at UncertifiedStylesheet.

The exact original pinned WPT container-nested.html and deep-nested-inline-size-containers.html require a script harness and were not executed. The strict native input route refused those files without publishing a frame. The untouched script-free multiple-conditions-001 and display-in-container test/reference pairs did match in stock Chromium (full RGB at 512 × 400), but the native route refused their original inputs. The first of those additionally needs comma/range query grammar and inline style; the second needs size containment and flex/display support. They are not stand-ins for the nested guard tests.

Recommended split: preserve the ordered guard chain per qualified rule through media and layer provenance, then test true/true, true/false and false/true for an existing host. Replace the singleton host with a bounded per-source registry next: resolve the complete same-subject ancestry, prove each independent host before styling its children, and confirm every consumed measurement against final geometry. Begin with explicit integer nested and sibling hosts. Add case-sensitive named selection and verify independent reverse-named guard evaluation afterward.

## Reproduce

With Python, Pillow, Playwright, the pinned Chromium Headless Shell, the two candidate binaries and the corresponding directory of the exact WPT checkout:

    python3 nested_frontier.py /path/to/v82 /path/to/isolated-v83 /path/to/chromium /path/to/wpt/css/css-conditional/container-queries > /tmp/nested.json
    python3 wpt_pair_probe.py /path/to/chromium /path/to/wpt/css/css-conditional/container-queries > /tmp/pairs.json

Current pinned WPT revision: 87fa1c988337be8a0629c8f78d7a89c8d29d8c32. Observations, original source hashes, and tool identities are in evidence.json and wpt-pairs.json. No upstream page scripts are executed.
