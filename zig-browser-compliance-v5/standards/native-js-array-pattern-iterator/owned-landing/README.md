# Exact linked iterator landing

These five authored input files and their content pins are immutable. They check one linked-script iterator lifecycle and one ordinary passive landing; they are not external-page inputs or WPT credit.

Use Python 3 (with Playwright for the independent browser run), a verified installed browser, and the exact local font files provisioned by the workspace. The gate will not download anything.

    python -B gate.py --native /path/to/zig-styled-browser --native-sha ACTUAL_RELEASE_BUILD_SHA \
      --noto /path/to/NotoSans-Regular.ttf --serif /path/to/LiberationSerif-Regular.ttf --out native.json
    python -B fresh_chromium.py --chromium /path/to/pinned/chrome-headless-shell --out chromium.json

The native proof requires identical active frames with and without a lease, then actual physical click and direct passive landing, back/forward, original 134×34 action bounds, exact GET route rosters, trusted single-line glyph geometry, and atomic wrong-font, missing-font, invalid-body/CSS and mixed/malformed scope refusals. The no-lease renderer intentionally keeps the earlier landing refusal. The fresh Chromium proof verifies the same immutable fixture and click independently. This is action, geometry and color evidence, not whole-frame pixel equivalence or a general-purpose font policy.
