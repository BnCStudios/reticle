# Zig browser verification checkpoint v131

This is a verified batch of the ongoing 50-iteration request, not a claim
that all 50 have shipped.

| Pinned inventory | Verified | Total | Percent |
| --- | ---: | ---: | ---: |
| CSS | 2,927 (+25) | 40,514 | 7.22% |
| JavaScript (Test262) | 9,167 (+144) | 53,832 | 17.03% |
| HTML tree construction | 1,956 | 1,973 | 99.14% |

Twenty-five of 28 exact flex-basis and float originals match their unchanged
references in both engines. Two escaping floats refuse and one shaped-text
pair differs by 726 native pixels. These three were not credited.

Eight true iterator implementation steps add 96 newly working Test262
originals. Another 48 previously working for-of originals were newly
verified, for 144 new verified originals in total. All 17,892 previous
diagnostic modes stayed byte-identical. The HTML inline classic script
preparation changes passed 57 isolated ReleaseSafe tests, 11 authored
native/Chromium controls and two already credited original tree controls.

The unchanged Tailwind archive advances past its nested flex layout refusal.
Its first new refusal is trusted typography on the text-free linked logo,
before paint. The authored nested fixed-layout raster and four further
geometry variants match pinned Chromium; responsive overflow/interactivity
and uncertain containing blocks still refuse. The unchanged Dashboard
paired host now reaches CSS rule57 rather than 34 at all four tested offsets;
it still produces no linked-scroll frame. Three authored captured font
wrap frames reduce the Chromium raster difference from 451 to 422 pixels;
that is not screenshot parity or a homepage render.

The exact ten offline captures remain **1/10**. Both Dashboard first-frame
PNGs are unchanged. All 2,067 old renderer outputs stayed byte-identical.
Integrated ReleaseSafe style, intake and layout tests passed **742**.

[Site and scoped controls](../zig-browser-compliance-v5/standards/site-next-blockers-v131/) ·
[Exact pinned evidence](../zig-browser-compliance-v5/standards/spec-checkpoint-v131/).
