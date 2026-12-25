//! The coverage of a blurred shadow. As in Skia, only the corners and one line
//! of each side are blurred if the shape is large enough, and that line is
//! repeated; the two parts are blended with different rounding.

const std = @import("std");
const layout_mod = @import("layout");
const corner_radii = @import("corner_radii.zig");
const clip_state_mod = @import("clip_state.zig");
const aa_fill = @import("aa_fill.zig");
const box_ring = @import("box_ring.zig");
const blur_mask = @import("blur_mask.zig");
const page = @import("page.zig");
const pixel_ops = @import("pixel_ops.zig");
const Mask = @import("folded_mask.zig").Mask;
const Outline = @import("shape_mask.zig").Outline;

const Rect = layout_mod.Rect;
const Radii = corner_radii.ResolvedCornerRadii;
const IntClip = clip_state_mod.IntClip;

/// The shadow of a box. Null if none of it is in `clip`.
pub fn ofBox(allocator: std.mem.Allocator, rect: Rect, radii: Radii, sigma: f32, clip: IntClip) error{OutOfMemory}!?Mask {
    if (radii.isZero() and sigma > 0) {
        const curve: blur_mask.BoxCurve = .init(sigma);
        if (IntClip.fromRect(rect).expand(curve.border()).intersect(clip).isEmpty()) return null;
        if (try sharp(allocator, rect, curve, clip)) |mask| return mask;
    }
    const blur: blur_mask.Blur = .init(sigma);
    const margin = blur.border();
    const whole = IntClip.fromRect(rect).expand(margin);
    const visible = whole.intersect(clip);
    if (visible.isEmpty()) return null;

    if (blur != .none and !radii.isZero()) if (small(rect, radii, margin)) |s| {
        const bounds: IntClip = .{ .x0 = 0, .y0 = 0, .x1 = @as(i32, @intFromFloat(s.rect.w)) + 2 * margin, .y1 = @as(i32, @intFromFloat(s.rect.h)) + 2 * margin };
        if (try blurred(allocator, .{ .x = @floatFromInt(margin), .y = @floatFromInt(margin), .w = s.rect.w, .h = s.rect.h }, radii, blur, bounds)) |alphas| return .{
            .alphas = alphas,
            .bounds = .{ .x0 = whole.x0, .y0 = whole.y0, .x1 = whole.x0 + bounds.x1, .y1 = whole.y0 + bounds.y1 },
            .visible = visible,
            .stretch = .{
                .column = s.column,
                .row = s.row,
                .wider = whole.x1 - whole.x0 - bounds.x1,
                .higher = whole.y1 - whole.y0 - bounds.y1,
            },
        };
    };
    const bounds = visible.expand(margin).intersect(whole);
    const alphas = try blurred(allocator, rect, radii, blur, bounds) orelse return null;
    return .{ .alphas = alphas, .bounds = bounds, .visible = visible };
}

/// The shadow of everything in `outer` that is not in `hole`.
pub fn around(allocator: std.mem.Allocator, outer: Rect, hole: Rect, hole_radii: Radii, sigma: f32, clip: IntClip) error{OutOfMemory}!?Mask {
    const blur: blur_mask.Blur = .init(sigma);
    const visible = IntClip.fromRect(outer).expand(blur.border()).intersect(clip);
    if (visible.isEmpty()) return null;
    const bounds = visible.expand(blur.border());
    const width: usize = @intCast(bounds.x1 - bounds.x0);
    const height: usize = @intCast(bounds.y1 - bounds.y0);
    if (@as(u64, width) * height > page.max_viewport_pixels) return null;
    const alphas = try allocator.alloc(u8, width * height);
    errdefer allocator.free(alphas);
    const done = !hole_radii.isZero() and try box_ring.around(allocator, bounds, outer, hole, hole_radii, alphas);
    if (!done) {
        try writeOutline(allocator, alphas, bounds, outer, .{}, .cover);
        try writeOutline(allocator, alphas, bounds, hole, hole_radii, .uncover);
    }
    try blur.apply(allocator, alphas, width, height);
    return .{ .alphas = alphas, .bounds = bounds, .visible = visible };
}

fn sharp(allocator: std.mem.Allocator, rect: Rect, curve: blur_mask.BoxCurve, clip: IntClip) error{OutOfMemory}!?Mask {
    const margin = curve.border();
    const box = IntClip.fromRect(rect);
    const edge = 2 * @as(i32, margin) + 2;
    const wider = box.x1 - box.x0 - (edge + 1);
    const higher = box.y1 - box.y0 - (edge + 1);
    if (wider < 0 or higher < 0) return null;
    const whole = box.expand(margin);
    const size: usize = @intCast(edge + 1 + 2 * @as(i32, margin));
    const line = try allocator.alloc(u8, size);
    defer allocator.free(line);
    curve.fill(line);
    const alphas = try allocator.alloc(u8, size * size);
    for (alphas, 0..) |*v, i| v.* = pixel_ops.mulDiv255(line[i % size], line[i / size]);
    return .{
        .alphas = alphas,
        .bounds = .{ .x0 = whole.x0, .y0 = whole.y0, .x1 = whole.x0 + @as(i32, @intCast(size)), .y1 = whole.y0 + @as(i32, @intCast(size)) },
        .visible = whole.intersect(clip),
        .stretch = .{ .column = edge, .row = edge, .wider = wider, .higher = higher },
    };
}

/// Whole numbers up to here are exact, also after adding a margin.
const largest = 1e6;

const Small = struct { rect: Rect, column: i32, row: i32 };

/// The smallest box with the same corners and a line between their blurs.
fn small(rect: Rect, r: Radii, margin: u31) ?Small {
    if (!(rect.w <= largest and rect.h <= largest)) return null;
    const m: f32 = @floatFromInt(margin);
    const left = @ceil(@max(r.tl_x, r.bl_x)) + m;
    const top = @ceil(@max(r.tl_y, r.tr_y)) + m;
    const w = left + @ceil(@max(r.tr_x, r.br_x)) + m + 1;
    const h = top + @ceil(@max(r.bl_y, r.br_y)) + m + 1;
    if (w >= rect.w or h >= rect.h) return null;
    return .{ .rect = .{ .x = 0, .y = 0, .w = w, .h = h }, .column = @intFromFloat(left + m), .row = @intFromFloat(top + m) };
}

fn blurred(allocator: std.mem.Allocator, rect: Rect, radii: Radii, blur: blur_mask.Blur, bounds: IntClip) error{OutOfMemory}!?[]u8 {
    const width: usize = @intCast(bounds.x1 - bounds.x0);
    const height: usize = @intCast(bounds.y1 - bounds.y0);
    if (@as(u64, width) * height > page.max_viewport_pixels) return null;
    const alphas = try allocator.alloc(u8, width * height);
    errdefer allocator.free(alphas);
    @memset(alphas, 0);
    if (aa_fill.supports(rect)) {
        var writer: Writer = .{ .alphas = alphas, .bounds = bounds };
        aa_fill.fill(rect, radii, .auto, &writer);
    } else try writeOutline(allocator, alphas, bounds, rect, radii, .cover);
    try blur.apply(allocator, alphas, width, height);
    return alphas;
}

fn writeOutline(allocator: std.mem.Allocator, alphas: []u8, bounds: IntClip, rect: Rect, radii: Radii, how: enum { cover, uncover }) error{OutOfMemory}!void {
    var outline: Outline = try .init(allocator, rect, radii, bounds.y0, bounds.y1);
    defer outline.deinit(allocator);
    const width: usize = @intCast(bounds.x1 - bounds.x0);
    var y = bounds.y0;
    while (y < bounds.y1) : (y += 1) {
        const row = outline.row(y);
        const line = alphas[@as(usize, @intCast(y - bounds.y0)) * width ..][0..width];
        for (line, 0..) |*v, i| {
            const covered = outline.at(row, bounds.x0 + @as(i32, @intCast(i)), y);
            v.* = if (how == .cover) covered else v.* -| covered;
        }
    }
}

const Writer = struct {
    alphas: []u8,
    bounds: IntClip,

    pub fn row(self: *Writer, r: aa_fill.Row) void {
        const b = self.bounds;
        if (r.y < b.y0 or r.y >= b.y1) return;
        const width: usize = @intCast(b.x1 - b.x0);
        const line = self.alphas[@as(usize, @intCast(r.y - b.y0)) * width ..][0..width];
        var x = @max(r.x0, b.x0);
        while (x < @min(r.end(), b.x1)) : (x += 1) line[@intCast(x - b.x0)] = r.at(x);
    }
};
