# Offline navigation fixtures

A Zig 0.17.1 fixture navigator for four immutable response routes and four
acceptance cases. Run:

```sh
zig build audit -j2 --summary all
zig build run
python3 -B test_manifest.py
```

The executable embeds the manifest and page bytes, then validates ordinary
links, same-origin redirects, Back, and synthetic marker separation by session
and origin. The navigator resolves exact allowlisted URLs only. Unknown targets
fail without any network or filesystem lookup. A failed transition does not
commit a new page or change history.

This is deliberately not a standards HTML parser or a live Sluice client. The
fixture subset uses UTF-8, one text-only title, and literal
`<a href="...">Label</a>` markup, with explicit resource limits. It accepts only
the two synthetic HTTPS origins and plain absolute paths. Interactive pages,
credentials, cookies, cross-origin redirects, percent encodings, and arbitrary
URLs are outside this slice. Markers are synthetic state, not web storage or
credentials. The separate Python tests verify fixture consistency, not browser
behavior.
