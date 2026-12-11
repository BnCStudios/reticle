# PR #8 Review Artifact — Source-Bound Paint Hooks & Thin Wiring Patch (`af8a230`)

- **Target `zig` base commit:** `af8a2308789aa0f9d82b22f65ffcb4655cd62b36`
- **Shared Steps sizing commit used:** `2edf28ed82c88b549aea7f9e986743fb038e61dd` (`zig-browser-layout/grid_tracks.zig::sizeMeasuredLeadingAutoEqualFlex` via `zig-browser-css-intake/src/step_triplet_grid.zig`)
- **PR state:** Draft (no merge or direct push to `zig`; no `paint_clipped` placeholders, cap increases, or bypasses).

## 1. Verified Modular Hooks Building Against `af8a230`

All modular hooks below compile and pass `zig test` with Zig 0.17.1 against `af8a230`'s `step_triplet_grid.zig` + `grid_tracks.zig`:

| Module | SHA-256 | Test Result |
|---|---|---|
| `zig-browser-css-intake/src/owned_section_paint_hooks.zig` | `7d9b64e01174b5b69709b041d48ed46c3a65a7be067c6e589c368d25df36eb8f` | 15/15 pass (transitive across Steps, Callout, Footer, Bottom Bar + negative provenance/ring controls) |
| `zig-browser-css-intake/src/steps_grid_publish.zig` | `9cfc6d444e527938f397109504e1414f667b0c4f209905e8b49e2be9622a9fb8` | 7/7 pass |
| `zig-browser-css-intake/src/steps_grid_measure.zig` | `e18e736e75206e06ce939d69004f65b56c9d66b42b9d3534384ca3add15b5192` | 5/5 pass (delegates Steps track sizing to `step_triplet_grid.format` -> `layout.grid.sizeMeasuredLeadingAutoEqualFlex`) |
| `zig-browser-css-intake/src/callout_card.zig` | on PR #8 | 3/3 pass |
| `zig-browser-css-intake/src/footer_columns.zig` | on PR #8 | 3/3 pass |
| `zig-browser-css-intake/src/bottom_bar.zig` | on PR #8 | 3/3 pass |
| `zig-browser-style/src/ring_shadow_stack.zig` | on PR #8 | 40/40 pass |
| `zig-browser-style/src/generated_content.zig` | on PR #8 | 2/2 pass |

## 2. Thin Unified Diff for `zig-browser-style/src/cascade.zig`

Because `cascade.zig` (~656 KB) exceeds single-call GitHub MCP file-write argument limits, the thin callsite wiring is provided here for local review/application.

- **`zig` `af8a230` git blob SHA:** `4389090bee1db6730dc8a309ad3c68306defe0fe`
- **Local tested base SHA-256:** `2c5f781965cc0ad54b83efe70492c953eda7f9d00f4257c83cc6110c0110dc58`
- **Local tested proposed SHA-256:** `9f74aa1ae143ea939a19c456d99553ba8e374fdda0233e723021ebf3ce2d44df`

```diff
--- a/zig-browser-style/src/cascade.zig
+++ b/zig-browser-style/src/cascade.zig
@@ -3321,6 +3321,20 @@
 fn boxShadow(value: []const u8, extended: bool) ParseError!BoxShadow {
     if (std.ascii.eqlIgnoreCase(value, "none")) return .none;
     if (unorderedOpaqueInsetShadow(value)) |inset| return inset else |_| {}
+    if (@import("ring_shadow_stack.zig").compactSingleRing(value)) |maybe_ring| {
+        const ring = maybe_ring orelse return .none;
+        const c: Color = .{ .r = ring.color[0], .g = ring.color[1], .b = ring.color[2], .a = ring.color[3] };
+        if (ring.inset) return .{ .inset = .{ .x = 0, .y = 0, .spread = ring.spread_px, .color = c } };
+        if (extended or (c.r == 0 and c.g == 0 and c.b == 0)) {
+            return .{ .exterior = .{
+                .x = .{ .magnitude = 0, .unit = .px },
+                .y = .{ .magnitude = 0, .unit = .px },
+                .blur = .{ .magnitude = 0, .unit = .px },
+                .spread = .{ .magnitude = @floatFromInt(ring.spread_px), .unit = .px },
+                .color = c,
+            } };
+        }
+    } else |_| {}
     var tokens: Visual.Tokens = .{ .raw = value };
     const first = (try tokens.next()) orelse return error.UnsupportedValue;
     if (!std.ascii.eqlIgnoreCase(first, "inset")) {
@@ -4017,11 +4031,12 @@
         },
         BackdropFilter => try parseBackdropFilter(value),
         TextDecorationColor => if (std.ascii.eqlIgnoreCase(value, "currentcolor")) .current_color else ink: {
-            const basic = ColorCSSOM.paintSolidBackground(value, .{}) orelse return error.UnsupportedValue;
-            // Contextual color functions/system colors require independent
-            // used-color binding. Keep this lane to literal colors.
-            if (ColorCSSOM.isPaintFunction(value) or SystemColor.lookup(value) != null) return error.UnsupportedValue;
-            break :ink .{ .rgba = .{ .r = basic[0], .g = basic[1], .b = basic[2], .a = basic[3] } };
+            if (ColorCSSOM.paintSolidBackground(value, .{})) |basic| {
+                if (ColorCSSOM.isPaintFunction(value) or SystemColor.lookup(value) != null) return error.UnsupportedValue;
+                break :ink .{ .rgba = .{ .r = basic[0], .g = basic[1], .b = basic[2], .a = basic[3] } };
+            }
+            const rgb = @import("absolute_color.zig").parse(value) orelse return error.UnsupportedValue;
+            break :ink .{ .rgba = .{ .r = rgb[0], .g = rgb[1], .b = rgb[2], .a = 255 } };
         },
         BackgroundClip => try keyword(value, BackgroundClip, &.{ .{ "border-box", .border_box }, .{ "padding-box", .padding_box }, .{ "content-box", .content_box } }),
         BackgroundAttachment => try keyword(value, BackgroundAttachment, &.{ .{ "scroll", .scroll }, .{ "fixed", .fixed }, .{ "local", .local } }),
@@ -5527,6 +5542,18 @@
     if (comptime std.mem.eql(u8, field, "box_shadow")) {
         if (certify_values) {
             if (compactInsetShadowStack(value)) |compact| return compact else |_| {}
+            if (@import("ring_shadow_stack.zig").compactSingleRing(value)) |maybe_ring| {
+                const ring = maybe_ring orelse return .none;
+                const c: Color = .{ .r = ring.color[0], .g = ring.color[1], .b = ring.color[2], .a = ring.color[3] };
+                if (ring.inset) return .{ .inset = .{ .x = 0, .y = 0, .spread = ring.spread_px, .color = c } };
+                return .{ .exterior = .{
+                    .x = .{ .magnitude = 0, .unit = .px },
+                    .y = .{ .magnitude = 0, .unit = .px },
+                    .blur = .{ .magnitude = 0, .unit = .px },
+                    .spread = .{ .magnitude = @floatFromInt(ring.spread_px), .unit = .px },
+                    .color = c,
+                } };
+            } else |_| {}
         }
     }
     if (comptime std.mem.eql(u8,field,"grid_template_columns") or std.mem.eql(u8,field,"grid_template_rows")) {
```

## 3. Thin Callsite Contract for `intake.zig` (`StyledBox` Bridge)

`owned_section_paint_hooks.PaintSink` produces bounded, strictly source-bound `PaintOp` entries (1-based `source_node` verified against `doc.nodes.len`, monotonic `paint_order`, non-zero `Rect64`, validated `ExteriorRing`, and `step_code.Rect` scroll clips). Each `PaintOp` maps 1-to-1 to `intake.StyledBox`:

- `source_node` -> `StyledBox.source_node`
- `rect` -> `StyledBox.geometry` (`x`, `y`, `width`, `height` + precise subpixel offsets)
- `background` -> `StyledBox.background_color`
- `border_color` / `border_all_px` / `border_left_px` -> `StyledBox.border_color` / `border_width` / `border_edges`
- `radius_px` -> `StyledBox.radii`
- `exterior_ring` -> `StyledBox.exterior_shadow`
- `scroll_clip` -> `StyledBox.line_scroll_clip`
- `paint_order` -> `StyledBox.paint_order`

## 4. Remaining Measured Blockers (Owned on `bees-knees` / Local Host Side)

1. **Stock font / text flow wrapping inside `SubgridFlowProbe.measure` (`layout.zig:1295`):** Currently returns `UnsupportedTextWrapping` -> `UnsupportedGridScope` on the unchanged Tailwind docs main column; left untouched per coordination so it does not conflict with `bees-knees`'s stock font/text flow fix.
2. **Monolithic `intake.zig` (~1.66 MB) callsite wiring & product gate:** Application of the thin `cascade.zig` diff + `owned_section_paint_hooks` -> `StyledBox` callsite inside `intake.zig`, followed by unchanged Tailwind Vite native frame vs. pinned Chromium comparison and Bootstrap + 2,067 regression verification.
