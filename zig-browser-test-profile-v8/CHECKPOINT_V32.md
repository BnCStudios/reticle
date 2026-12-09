# Zig browser checkpoint 32: first-frame scroll admission

## Native changes

* `--certify-static --fixed-first-frame` is an explicit zero-offset, fresh, inspection-only capture. It can admit literal `scroll-behavior` without changing output, because this command has no history, restoration, fragment, page-script execution, or scrolling action. Explicit scroll, activation, scripted/stable mode, and the fixture block-flow profile are refused in this mode. The existing commands and CSS feature-query behavior are unchanged.
* The scroll declaration projection retains every other declaration and source position. A scoped certificate retains the source digest before projection and counts the elisions. Unsupported scroll values are not interpreted or silently accepted.
* A pure Zig `line-height` value module distinguishes an inherited unitless multiplier from inherited resolved lengths and percentages. `normal` is left to font metrics, not guessed. This module is unit-tested, but not yet integrated into cascade/paint; it does not add CSS line-box compliance.

## Frozen Bootstrap Dashboard

The original archived document and both original stylesheets still travel over literal IPv4 loopback. The opt-in fixed first frame in the default motion environment gets past the smooth-scroll rule (normalized rule 4) and stops at body typography (normalized rule 5). With reduced motion the scroll rule is absent and the body remains rule 4. None of the four runs emitted a native frame or screenshot. Owned reduction probes separate the next gaps: font-family and line-height are still rejected by the cascade, while an isolated body margin parses but is refused later because the current layout does not own the body box.

Pinned Chromium's A/B verified separately: at 767, 768, and 1280 CSS px, changing only the winning root declaration after stylesheet verification, before sampling, kept the zero scroll offset, visible control rectangles, and RGB bytes identical. In a distinct owned fragment navigation, root smooth showed intermediate offset samples, while body smooth did not. These results do not count as native scroll-behavior support. Measured Chromium fonts and text geometry are recorded in `zig-browser-compliance-v5/standards/first-frame-v32/`.

## Reproduce

```sh
# In zig-browser-styled-runtime-v3:
zig build audit install -Dcpu=baseline -Doptimize=ReleaseSafe

# In zig-browser-style:
zig build test-line-height -Dcpu=baseline -Doptimize=ReleaseSafe

# In zig-browser-test-profile-v8:
zig build test-fixed-first-frame \
  -Dchromium=/path/to/pinned/chrome-headless-shell \
  -Dstyled-candidate=/path/to/zig-styled-browser \
  -Ddashboard-capture=/path/to/the/three/frozen/assets
```

The capture bytes are not redistributed in this archive. The headless browser supports only the previously bounded engine scope; this is not general Chromium parity. The next engineering step is to wire real text metrics, font selection, and line boxes rather than accepting Bootstrap's body styles without implementing them.

The pinned named typography inventory accounts for 1,387 CSS test paths (1,522 variants)
across line-height/line boxes, family/face, weight/size, and baseline/alignment. Only 114
candidate paths were already in the sealed static catalog; the inventory is not a test
result and does not count as coverage. The next adapter needs an explicit split between
script-free reftests, controlled font resources, and testharness tests.

Default standards replay also adds a fresh Chromium reference shard: 145 previously
unpaired sealed WPT cases were run in both engines. Five native passes already seen in the
previous run are now confirmed against Chromium; three native mismatches and 137
unsupported native cases were retained. These are new reference observations, not five
newly implemented features.

All 4,716 sealed CSS pairs were replayed in default native mode with unchanged dispositions:
4,517 unsupported, 62 mismatches, 134 native relationship matches, 3 uniform/inconclusive.
All prior 99 paired passes held; adding the 145 Chromium observations takes the paired count
to 104, with 3,403 reference observations (including one previously timed-out observation)
and 1,313 not yet run in Chromium. Neither the static corpus nor this checkpoint measures all CSS.
