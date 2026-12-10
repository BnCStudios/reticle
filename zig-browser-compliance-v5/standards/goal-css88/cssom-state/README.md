# CSSOM state v88: declaration slots and mutable keyframe declarations

The six unchanged pinned CSS WPT originals in this lane exercise 89 stock
testharness groups, projected to 360 native checks. Five originals are new
whole verified passes. The sixth, `CSSKeyframesRule.html`, passes the full
native projection but has two reference failures in pinned Chromium and is
not credited. No authored or individual assertion is counted as a WPT URL.

Implemented in the native Zig CSSOM state module:

- CSS-wide resets are expanded into the actual longhands of heterogeneous
  shorthands. `getPropertyValue` refuses to falsify a mixed-priority or
  mixed-wide shorthand, and `removeProperty` erases its real constituents.
- CSSOM setters move only declarations crossing potentially overlapping
  physical/logical slots. Value edits of non-conflicting properties retain
  order. A parsed CSS text declaration list preserves priority winners and
  visits surviving normal entries before important entries, unlike direct
  setter mutation order.
- Ordinary border, outline, border-radius, marker and color-background
  shorthands have typed components, including explicit/implicit reset
  distinction, relative radii preservation, side overwrites and CSS-wide
  handling. Arbitrary multi-image background shorthand and complete font
  shorthand state remain out of this lane.
- Declaration text recovery consumes at-rules as whole blocks or statements,
  respects nested braces and comments, separates priority syntax from
  values, and preserves unaffected declarations.
- The keyframe rule roster indexes real CSS rule blocks even beside ordinary
  style rules, handles quoted names containing delimiter-looking characters,
  and gives every child its own mutable declaration block. A PutForwards
  replacement clears/repopulates only that child. These APIs do not imply
  DOM bindings or an animation engine.

The authored mixed-state controls are separate. One known stock serialization
difference is retained honestly: Chromium groups four equal physical padding
longhands across interposed logical padding longhands after a direct setter
has moved one physical side; this native serializer keeps the declaration order
instead of silently changing which side wins on a logical remap. The queried
longhand values in that control match. It earns no official count.

## Reproduction

With the pinned workspace at `W`, checkout at `R`, and scratch output at
`OUT`, run:

```sh
mkdir -p "$OUT/cache"
Z="$W/zig-build-toolchain-0.17.1/zig-x86_64-linux-0.17.1/zig"
export ZIG_GLOBAL_CACHE_DIR="$OUT/global" PYTHONDONTWRITEBYTECODE=1
"$Z" build-exe -fno-llvm -fno-lld -OReleaseSafe --cache-dir "$OUT/cache" \
  "$R/zig-browser-style/src/cssom_tokens_probe.zig" -femit-bin="$OUT/cssom-state"
S="$R/zig-browser-compliance-v5/standards"
A="$S/goal-css88/cssom-state"
C="$(find "$W/chromium-reference-local" -name chrome-headless-shell -type f | head -1)"
python3 -B "$A/replay.py" --standards "$S" --corpus-root "$W" \
  --ledger "$S/goal-css87/release-css-all-v87.json" --native "$OUT/cssom-state" \
  --chromium "$C" --output "$OUT/exact-v88.json.gz"
```

Add `--retain` to replay and reverify all 25 exact v87 originals.
`verify-ordinary.py --native "$OUT/cssom-state" --chromium "$C" --output
"$OUT/authored-ordinary.json.gz"` runs the separate authored controls.
