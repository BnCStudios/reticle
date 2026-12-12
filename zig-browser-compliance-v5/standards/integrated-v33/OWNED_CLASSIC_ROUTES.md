# Owned classic scripts for linked local documents

The normal local-journey entry stays script-free. The explicitly bounded local
authority admits at most one parser-positioned classic script per enrolled
document, and no document can enroll or borrow another document's pin.

    --owned-classic-route DOC_PATH DOC_SHA256 CSS_PATH CSS_SHA256 JS_PATH JS_SHA256 JS_BYTES

Enroll each desired document separately, in navigation-start order, with
an explicit static roster pin for unsigned-script destinations. Existing
host limits: at most three enrolled documents; a local IPv4 loopback origin;
a same-origin literal source path; exact nonempty verified HTML, CSS and JS
representation; existing JS response type, source size and markup admission.
The script must be the final authored script in the supported body profile and
must pass the existing bounded owned DOM checks. Module, async, crossorigin,
wrong-source, redirects and changed script bytes do not execute. No generic
fetch or credential scope is added.

The old global script option remains for the existing initial inline-only
roster and cannot coexist with these per-document script pins. Scroll and
conditional-GET modes remain passive. Navigation, Reload, Back and Forward
all prepare and publish atomically or leave the displayed revision intact.

Use the installed production binary with the adjacent authored Chromium
comparison. It exercises two separate pinned scripts with same relative
source spelling in different directories, real hit points, a passive end
page, 10 states and 28 requests, and failure/rollback controls. This is not a
website-compatibility count or a WPT scoring test.
