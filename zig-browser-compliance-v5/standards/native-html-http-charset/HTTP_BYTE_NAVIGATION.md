# Byte-aware passive navigation

Enable this path on the checked loopback journey, for example:

```sh
zig-styled-browser PORT --document-path /docs/start.html --local-journey --http-html-bytes --font-regular PATH_TO_APPROVED_TTF --viewport 320 180
```

This opt-in uses the same bounded response decoder as a byte-aware one-shot snapshot. It handles document input before parser, style and hit-map construction, so Open, Click, Back, Forward and Reload use the encoding of each real response. The transport MIME and size checks and the allowed route set are unchanged. An explicitly labelled or BOM-identified UTF-8 linked stylesheet has its own authority. If the parent uses UTF-16, the current path does not guess an unlabelled sheet's encoding from ASCII-looking bytes.

HTTP Refresh and an active HTML refresh pragma are held before fetching linked CSS. A failed click leaves the previous frame, route and revision committed. This hold is not implementation of refresh navigation. The raw/default path, owned classic scripts and conditional cache modes do not pick up the byte-aware policy implicitly.

The fixture scripts in this directory run unchanged inputs against pinned Chromium and the installed CLI. They exercise UTF-16 transport, BOM precedence, UTF-8 metadata, exact CSS requests and hit regions over the navigation sequence, actual live metadata vs inert template/comment forms, and transactional rollback when a refresh is refused. CSS/JS/HTML-tree benchmark credit and first-frame site credit are tracked independently from these product controls.
