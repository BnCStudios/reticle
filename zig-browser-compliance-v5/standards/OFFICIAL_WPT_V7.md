# Official WPT runner bootstrap, checkpoint 07

**Result: blocked before the official runner ran any tests.** This is separate
from the successful Chromium pixel comparison through the project's custom
single-reftest runner. Neither result is a Zig WPT pass.

- Upstream: [web-platform-tests/wpt](https://github.com/web-platform-tests/wpt/tree/87fa1c988337be8a0629c8f78d7a89c8d29d8c32), detached clean checkout of `87fa1c988337be8a0629c8f78d7a89c8d29d8c32`, using a shallow blob-filtered sparse checkout. No official harness source patched.
- Target: `/css/css-cascade/all-prop-inherit-color.html` (SHA-256 `6caaf2d45b4d306fba80680216510dab5cae9681236b2be4237b3eefd08b3c8d`); reference `css/css-cascade/reference/ref-green-text.html` (SHA-256 `b7a9dcf82ab486cbdcd2652c4f11908645a0f19335a672d8e852b16c8229cb1d`).
- Official runner's Python venv initialized; `./wpt run --help` completed. Test-only ChromeDriver 158.0.8127.107 installed with `@puppeteer/browsers@3.3.1`; binary SHA-256 `8a60838e8719fe8182cc1eaa65551261d1b979ab398f62c5c82347a5d6274b31`. The target used the existing same-version Chromium Headless Shell.
- Invocation (with the full local paths bound to shell variables):

      ./wpt run --yes --binary "$chrome" --webdriver-binary "$chromedriver" \
        --test-types reftest --no-manifest-download --no-enable-webtransport-h3 \
        --no-enable-websocket-h3 --ssl-type none --log-wptreport "$report" \
        --log-mach - --include /css/css-cascade/all-prop-inherit-color.html headless_shell

  The reftest was an HTTP test only. The upstream headless_shell backend
  uses a loopback server and Chromium's built-in .test mapping; no system
  hosts, permissions, root settings, or sandbox flags were changed.
- Actual stop: upstream `wptrunner.environment.TestEnvironment` could not
  initialize `multiprocessing.Manager()`: its child listener's socket
  creation raised `PermissionError: [Errno 1] Operation not permitted`.
  The parent then raised `EOFError`. The CLI exited 70 before a browser
  test started; the wptreport was empty. This is an infrastructure blocker,
  not a failing reftest, browser mismatch, or pass.
- Retry only in an approved runner environment that supports official WPT's
  IPC. Do not replace its manager or weaken the execution sandbox to
  manufacture an official run.

Primary upstream instructions: [Local WPT setup](https://web-platform-tests.org/running-tests/from-local-system.html)
and [Chrome/Chromium](https://web-platform-tests.org/running-tests/chrome.html).
