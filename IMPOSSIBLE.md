# IMPOSSIBLE.md

Empirical record of attempts blocked by a missing check, underspecified goal, or demonstrated implementation ceiling. An open entry is not evidence that an engine feature is impossible.

## 2026-12-13: Strict React replay after a fresh workspace restore

- **Status:** OPEN
- **Diagnosis:** missing-check
- **Harness:** portable replay v1, pinned Chrome for Testing 158.0.8127.107 and published Zig revision 4465c3a.
- **Goal:** Reproduce the original React first-frame result, then use it as a release regression check in a clean workspace.
- **Prompt used:** Restore authenticated original inputs; do not substitute newly fetched stylesheets or treat a missing response as engine failure.
- **Context:** The unchanged archived document is in the seed. The historical CSS body was authenticated in an earlier run but not retained with the report.
- **Failing check:** Input preflight reports `missing_fixture_assets` for `https://react.dev/_next/static/css/60bf68a92a5cf55a.css`. The engine was not invoked. The stylesheet pin is 108,763 bytes, SHA-256 `06357322880878857a585dd29a81d8d3d7f32875f39532d903d39557d1c96c45`.
- **Next time, try:** Identify the historical deployment or existing response archive by the original Next build ID `4SPreg_r62ImUyLzo0pcc`, then verify the exact CSS length and digest. A new capture may be useful as a separate test profile but cannot replace this row.
