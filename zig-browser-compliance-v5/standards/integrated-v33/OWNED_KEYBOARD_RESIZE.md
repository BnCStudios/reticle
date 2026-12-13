# Focus across a viewport change

This journey uses the installed Zig browser's NDJSON commands and the same
authored HTML/CSS via loopback in Chromium. It tabs to the second link at
450 × 240, resizes to 380 × 240, tabs backward, presses Enter, goes Back, and
tabs again. The linked media rule changes both hit rectangles from 120 × 40
to 70 × 40. The second link retains focus and its inset outline moves to the new
edges. A rejected short viewport does not change the old action map, paint,
focus, history, or client viewport. Resizing performs no HTTP requests.

Run from this directory with the pinned normal-sandbox headless Chromium and
Noto Sans Regular. Both native binaries must be built separately:

```sh
python3 owned_keyboard_resize_journey.py \
  --chromium /path/to/pinned/chrome-headless-shell \
  --font-regular /path/to/pinned/NotoSans-Regular.ttf \
  --baseline /path/to/pre-change/zig-styled-browser \
  --native /path/to/candidate/zig-styled-browser \
  --output /path/to/new/receipt.json
```

The existing keyboard profile still certifies a passive page containing an
ordered, fully visible roster of direct links with nonoverlapping boxes. The
resize must preserve the entire ordered roster and exact raw destinations.
The projector receives the held focus and proposed viewport together; a failed
certificate does not replace any part of the previous revision. Scrollable
keyboard pages, browser-chrome focus, page-script events and text entry are
outside this proof. This is a product journey, not unchanged upstream-test or
frozen-site credit.
