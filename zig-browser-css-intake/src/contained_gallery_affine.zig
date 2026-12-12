//! A source-owned gallery retains exact signed rotated border corners.
//! The section's actual paint clip, not these AABBs, decides whether any
//! material could reach the current viewport. No pointer/ink admission.
const std = @import("std");
const cascade = @import("cascade");
const A = cascade.AffineGeometry;
const gallery = @import("contained_gallery_fallback.zig");
const guard = error.UnprovedGalleryAffine;

pub const Generated = struct {
    // Material is in owner-local coordinates before the ancestor affine.
    shadow_source: u16,
    shadow: cascade.ExteriorList.ObservedExterior,
    ramp_source: u16,
    ramp: cascade.StaticBackground.ObservedRamp.Ramp,
    ramp_transform: cascade.Translate.Value,
};
pub const Shape = struct {
    element: u16,
    clip_owner: u16,
    radians: f64,
    reference: ?cascade.TransformOrigin.Value,
    generated: Generated,
};
pub const Used = struct {
    outer_corner_bounds: A.Rect,
    material_count: usize,
};
pub fn place(geometry: gallery.Used, source: gallery.Track, shapes: []const Shape, signed_track_translation: [2]i64) !Used {
    if (shapes.len == 0 or source.tiles.len != shapes.len or shapes.len > 16 or
        geometry.inline64 != source.laid_out_inline64 or geometry.row_block64 == 0 or
        !geometry.retains_repeat_absolutely_positioned or source.inner_inline_padding64 >= geometry.inline_minimum_tile64)
        return guard;
    const tile_w: i64 = geometry.inline_minimum_tile64;
    const pad: i64 = source.inner_inline_padding64;
    if (@rem(pad, 2) != 0) return guard;
    const available = tile_w - pad;
    var bound: ?A.Rect = null;
    for (shapes, source.tiles, 0..) |shape, t, i| {
        const width: i64 = geometry.used_tile_inline64[i];
        const block: i64 = geometry.row_block64;
        if (!(t.source < shape.element and shape.element < shape.clip_owner and shape.clip_owner < t.image) or
            !std.math.isFinite(shape.radians) or shape.radians == 0 or width <= 0 or block <= 0)
            return guard;
        const left = @as(i64, @intCast(i)) * tile_w + @divExact(pad, 2) + @divTrunc(available - width, 2);
        const outer: A.Rect = .{
            .left = @as(f64, @floatFromInt(left)) / 64,
            .top = @as(f64, @floatFromInt(source.top_padding64)) / 64,
            .width = @as(f64, @floatFromInt(width)) / 64,
            .height = @as(f64, @floatFromInt(block)) / 64,
        };
        const origin = try cascade.TransformOrigin.used(shape.reference, .{ .css_border = .{ .width = outer.width, .height = outer.height } });
        const m = try A.rotateAbout(shape.radians, outer, .{ .x = origin.x, .y = origin.y }, .{
            .x = @floatFromInt(signed_track_translation[0]),
            .y = @floatFromInt(signed_track_translation[1]),
        }, 0);
        if (shape.generated.shadow_source != shape.element or shape.generated.ramp_source != shape.clip_owner or
            !std.math.isFinite(shape.generated.ramp.middle_alpha) or shape.generated.ramp.middle_alpha <= 0 or
            shape.generated.ramp.middle_alpha >= 1 or shape.generated.shadow.source_len < 2 or
            @popCount(shape.generated.shadow.live_source_mask) != 1) return guard;
        const shift = shape.generated.ramp_transform;
        // The absolute pseudo's four zero insets resolve to its true
        // local clip width. Keep signed LayoutUnit support: no rounding of
        // the actual (often subpixel) transform to a whole CSS pixel.
        if (!shift.enabled or shift.reflected() or shift.exchange != null or shift.identity_context or
            shift.planar_rotation_rad != null or shift.x.px != 0 or shift.x.percent != -100 or shift.x.em != 0 or
            shift.x.rem != 0 or !std.meta.eql(shift.y, cascade.Translate.Axis{})) return guard;
        const local_ramp_support: [2]i64 = .{ -width, 0 };
        if (local_ramp_support[0] >= 0 or local_ramp_support[1] != 0) return guard;
        const exact_corners = try m.corners(outer);
        const envelope = try A.enclosing(exact_corners);
        if (bound) |b| {
            const l = @min(b.left, envelope.left);
            const top = @min(b.top, envelope.top);
            bound = .{
                .left = l,
                .top = top,
                .width = @max(b.left + b.width, envelope.left + envelope.width) - l,
                .height = @max(b.top + b.height, envelope.top + envelope.height) - top,
            };
        } else bound = envelope;
    }
    return .{ .outer_corner_bounds = bound orelse return guard, .material_count = shapes.len };
}
