# CSS Color Adjustment 1: standalone color-scheme grammar

Against the pinned Web Platform Tests revision recorded in the JSON, Chromium
158.0.8127.107 agreed on acceptance/rejection for all 38 projected WPT inputs and
5 supplemental inputs. The standalone Zig parser agreed on all 38 inputs in its
profile across that combined set. Four valid CSS-wide inputs are delegated to
the cascade; one supplemental escaped identifier is explicitly unsupported.

This compares only grammar acceptance with Chromium's `CSS.supports`. It does
not execute the original WPT harness or check serialization, computed styles,
color choice/rendering, or native browser integration.

Reproduce offline from the project root (Python Playwright, the pinned WPT
checkout, an installed Chromium Headless Shell, and Zig required):

```sh
python zig-browser-compliance-v5/standards/compact-css-v28/color-scheme-grammar.py \
  --wpt /path/to/pinned-wpt-checkout \
  --chromium /path/to/chrome-headless-shell \
  --zig /path/to/zig
```

The command emits JSON on success and tests the standalone Zig module. The JSON
records source SHA-256s and every case disposition.
