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
        if (SharpFold.init(rect, .init(sigma))) |fold| {
            const visible = fold.whole.intersect(clip);
            return if (visible.isEmpty()) null else try fold.mask(allocator, visible);
        }
    }
    const blur: blur_mask.Blur = .init(sigma);
    const margin = blur.border();
    const whole = IntClip.fromRect(rect).expand(margin);
    const visible = whole.intersect(clip);
    if (visible.isEmpty()) return null;

    if (blur != .none and !radii.isZero()) if (small(rect, radii, margin)) |s| {
        const bounds: IntClip = .{ .x0 = 0, .y0 = 0, .x1 = @as(i32, @intFromFloat(s.rect.w)) + 2 * margin, .y1 = @as(i32, @intFromFloat(s.rect.h)) + 2 * margin };
        const stretch: Mask.Stretch = .{
            .column = s.column,
            .row = s.row,
            .wider = whole.x1 - whole.x0 - bounds.x1,
            .higher = whole.y1 - whole.y0 - bounds.y1,
        };
        if (stretch.fits(bounds)) {
            if (try blurred(allocator, .{ .x = @floatFromInt(margin), .y = @floatFromInt(margin), .w = s.rect.w, .h = s.rect.h }, radii, blur, bounds)) |alphas| return .{
                .alphas = alphas,
                .bounds = .{ .x0 = whole.x0, .y0 = whole.y0, .x1 = whole.x0 + bounds.x1, .y1 = whole.y0 + bounds.y1 },
                .visible = visible,
                .stretch = stretch,
            };
        }
    };
    const bounds = visible.expand(margin).intersect(whole);
    const alphas = try blurred(allocator, rect, radii, blur, bounds) orelse return null;
    return .{ .alphas = alphas, .bounds = bounds, .visible = visible };
}

/// The shadow of everything in `outer` that is not in `hole`. The coverage of a path depends on where the
/// mask ends, so the mask has everything in `picture`, and any `clip` in it gives the same pixels.
pub fn around(allocator: std.mem.Allocator, outer: Rect, hole: Rect, hole_radii: Radii, sigma: f32, picture: IntClip, clip: IntClip) error{OutOfMemory}!?Mask {
    const blur: blur_mask.Blur = .init(sigma);
    const all = IntClip.fromRect(outer).expand(blur.border()).intersect(picture);
    const visible = all.intersect(clip);
    if (visible.isEmpty()) return null;
    var bounds = all.expand(blur.border());
    if (@as(u64, bounds.width()) * bounds.height() > page.max_viewport_pixels) bounds = visible.expand(blur.border());
    const width: usize = bounds.width();
    const height: usize = bounds.height();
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

/// How Skia blurs a sharp box that is large enough: each side is first moved to the nearest pixel
/// (`SkBlurMask::BlurRect`), so the blur only knows whole pixels. Smaller ones keep their fractions,
/// because they are blurred as other shapes are. Chrome shows both.
const SharpFold = struct {
    curve: blur_mask.BoxCurve,
    /// With the blur.
    whole: IntClip,
    /// Without the middle.
    bounds: IntClip,
    stretch: Mask.Stretch,

    /// Null if the box is too small.
    fn init(rect: Rect, curve: blur_mask.BoxCurve) ?SharpFold {
        const margin = curve.border();
        const x1 = rect.x + rect.w;
        const y1 = rect.y + rect.h;
        const box: IntClip = .{ .x0 = nearest(rect.x), .y0 = nearest(rect.y), .x1 = nearest(x1), .y1 = nearest(y1) };
        // The size of `SkBlurMaskFilterImpl::filterRectsToNine` counts all pixels that the box touches.
        const touched = IntClip.fromRect(rect);
        const column = (box.x1 - box.x0) - (touched.x1 - touched.x0) + 2 * @as(i32, margin) + 2;
        const row = (box.y1 - box.y0) - (touched.y1 - touched.y0) + 2 * @as(i32, margin) + 2;
        const stretch: Mask.Stretch = .{
            .column = column,
            .row = row,
            .wider = touched.x1 - touched.x0 - (column + 1),
            .higher = touched.y1 - touched.y0 - (row + 1),
        };
        if (stretch.wider < 0 or stretch.higher < 0) return null;
        // What is left without the middle must be a box, too.
        if (kept(column, rect.x, x1, touched.x0, touched.x1) < 2 or kept(row, rect.y, y1, touched.y0, touched.y1) < 2) return null;
        const whole = box.expand(margin);
        const bounds: IntClip = .{ .x0 = whole.x0, .y0 = whole.y0, .x1 = whole.x1 - stretch.wider, .y1 = whole.y1 - stretch.higher };
        // `mask` writes to the middle, also if it is not repeated.
        if (!stretch.fits(bounds) or column >= bounds.width() or row >= bounds.height()) return null;
        return .{ .curve = curve, .whole = whole, .bounds = bounds, .stretch = stretch };
    }

    /// The pixel side next to `v`; a half goes up. In 32 bits the sum would itself be rounded.
    fn nearest(v: f32) i32 {
        return @intFromFloat(std.math.clamp(@floor(@as(f64, v) + 0.5), -IntClip.limit, IntClip.limit));
    }

    /// How long the box is without its middle: the pixels up to `middle`, but not what the box
    /// does not cover of the pixels at its ends.
    fn kept(middle: i32, start: f32, stop: f32, first: i32, end: i32) f64 {
        const before = @as(f64, start) - @as(f64, @floatFromInt(first));
        const after = @as(f64, @floatFromInt(end)) - @as(f64, stop);
        return @as(f64, @floatFromInt(middle + 1)) - before - after;
    }

    fn mask(self: SharpFold, allocator: std.mem.Allocator, visible: IntClip) error{OutOfMemory}!Mask {
        const width: usize = self.bounds.width();
        const height: usize = self.bounds.height();
        const lines = try allocator.alloc(u8, width + height);
        defer allocator.free(lines);
        const across = lines[0..width];
        const down = lines[width..];
        self.curve.fill(across);
        self.curve.fill(down);
        const alphas = try allocator.alloc(u8, width * height);
        for (alphas, 0..) |*v, i| v.* = pixel_ops.mulDiv255(across[i % width], down[i / width]);
        // Skia fills the middle, whatever the pixel there has (`draw_nine`).
        alphas[@as(usize, @intCast(self.stretch.row)) * width + @as(usize, @intCast(self.stretch.column))] = 255;
        return .{ .alphas = alphas, .bounds = self.bounds, .visible = visible, .stretch = self.stretch };
    }
};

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
