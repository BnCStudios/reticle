//! Fills boxes with a colour or a gradient.

const std = @import("std");
const layout_mod = @import("layout");
const layers = @import("layers.zig");
const clip_state_mod = @import("clip_state.zig");
const corner_radii = @import("corner_radii.zig");
const box_sdf = @import("box_sdf.zig");
const aa_fill = @import("aa_fill.zig");
const pixel_ops = @import("pixel_ops.zig");
const page = @import("page.zig");
const Shader = @import("gradient_shader.zig").Shader;

const RenderTarget = layers.RenderTarget;
const ClipState = clip_state_mod.ClipState;
const IntClip = clip_state_mod.IntClip;
const TransformEntry = clip_state_mod.TransformEntry;
const roundedRectSdf = box_sdf.roundedRectSdf;
const rectSdf = box_sdf.rectSdf;
const Rgba = pixel_ops.Rgba;

pub const Source = union(enum) {
    /// Premultiplied.
    solid: Rgba,
    gradient: *const Shader,

    fn full(self: Source, span: layers.Span, y: i32) void {
        switch (self) {
            .solid => |color| {
                if (color[3] == 255) {
                    const pixels: [][4]u8 = @ptrCast(span.bytes);
                    @memset(pixels, color);
                } else for (0..span.len()) |i| span.store(i, pixel_ops.over(color, span.load(i)));
            },
            .gradient => |g| for (0..span.len()) |i| {
                const x = span.x0 + @as(i32, @intCast(i));
                if (!g.clear(x, y)) span.store(i, g.over(span.load(i), x, y, 255));
            },
        }
    }

    fn covered(self: Source, span: layers.Span, y: i32, coverage: []const u8, row: *const aa_fill.Row, masked: bool) void {
        for (coverage, 0..) |c, i| {
            if (c == 0) continue;
            const x = span.x0 + @as(i32, @intCast(i));
            const d = span.load(i);
            span.store(i, switch (self) {
                .gradient => |g| if (g.clear(x, y)) continue else g.over(d, x, y, c),
                .solid => |color| if (!masked and inPair(row, x))
                    pixel_ops.overPair(color, d, c)
                else
                    pixel_ops.overCovered(color, d, c),
            });
        }
    }

    fn inPair(row: *const aa_fill.Row, x: i32) bool {
        for (row.pairs) |pair| if (pair) |p| if (x == p or x == p + 1) return true;
        return false;
    }
};

const Painter = struct {
    target: RenderTarget,
    clip: IntClip,
    clip_state: *const ClipState,
    source: Source,
    masked: bool,

    pub fn row(self: *const Painter, r: aa_fill.Row) void {
        if (r.y < self.clip.y0 or r.y >= self.clip.y1) return;
        if (self.clip_state.has_complex) return self.clippedRow(r);
        self.edge(&r, r.x0, r.left);
        const x0 = @max(r.fullStart(), self.clip.x0);
        const x1 = @min(r.full_end, self.clip.x1);
        if (self.target.span(r.y, x0, x1)) |span| self.source.full(span, r.y);
        self.edge(&r, r.full_end, r.right);
    }

    fn edge(self: *const Painter, r: *const aa_fill.Row, x0: i32, coverage: []const u8) void {
        const a = @max(x0, self.clip.x0);
        const b = @min(x0 + @as(i32, @intCast(coverage.len)), self.clip.x1);
        const span = self.target.span(r.y, a, b) orelse return;
        self.source.covered(span, r.y, coverage[@intCast(span.x0 - x0)..][0..span.len()], r, self.masked);
    }

    fn clippedRow(self: *const Painter, r: aa_fill.Row) void {
        const span = self.target.span(r.y, @max(r.x0, self.clip.x0), @min(r.end(), self.clip.x1)) orelse return;
        var buffer: [page.max_viewport_dim]u8 = undefined;
        const coverage = buffer[0..span.len()];
        for (coverage, 0..) |*c, i| c.* = r.at(span.x0 + @as(i32, @intCast(i)));
        self.clip_state.applyRow(r.y, span.x0, coverage);
        const plain: aa_fill.Row = .{ .y = r.y, .x0 = 0, .left = &.{}, .full_end = 0, .right = &.{} };
        self.source.covered(span, r.y, coverage, &plain, false);
    }
};

/// Moves the sides of a box to whole pixels, each to the nearest one. A thin
/// box keeps one pixel, so that it does not vanish.
pub fn snapToPixels(rect: layout_mod.Rect) layout_mod.Rect {
    const x = roundHalfUp(rect.x);
    const y = roundHalfUp(rect.y);
    return .{ .x = x, .y = y, .w = snapSize(rect.x, x, rect.w), .h = snapSize(rect.y, y, rect.h) };
}

fn snapSize(start: f32, snapped_start: f32, size: f32) f32 {
    const snapped = roundHalfUp(start + size) - snapped_start;
    return if (snapped == 0 and size > 4.0 / 64.0) 1 else snapped;
}

fn roundHalfUp(v: f32) f32 {
    return @floor(v + 0.5);
}

pub fn fillShape(
    target: RenderTarget,
    rect: layout_mod.Rect,
    radii: corner_radii.ResolvedCornerRadii,
    source: Source,
    clip_state: ClipState,
) void {
    const area = IntClip.fromRect(rect);
    const clip = area.intersect(clip_state.bounds());
    if (clip.isEmpty()) return;
    if (source == .solid and source.solid[3] == 0) return;
    const rounded = !radii.isZero();
    const painter: Painter = .{
        .target = target,
        .clip = clip,
        .clip_state = &clip_state,
        .source = source,
        .masked = rounded and !clip_state.has_complex and aa_fill.usesMask(rect),
    };
    if (rounded and aa_fill.supports(rect)) {
        aa_fill.fill(rect, radii, if (painter.masked) .mask else .runs, &painter);
        return;
    }
    var y = clip.y0;
    while (y < clip.y1) : (y += 1) {
        if (!rounded) {
            painter.row(.{ .y = y, .x0 = clip.x0, .left = &.{}, .full_end = clip.x1, .right = &.{} });
            continue;
        }
        var buffer: [page.max_viewport_dim]u8 = undefined;
        const coverage = buffer[0..@min(buffer.len, @as(usize, @intCast(clip.x1 - clip.x0)))];
        for (coverage, 0..) |*c, i| {
            const px = @as(f32, @floatFromInt(clip.x0 + @as(i32, @intCast(i)))) + 0.5;
            const d = roundedRectSdf(px, @as(f32, @floatFromInt(y)) + 0.5, rect, radii);
            c.* = pixel_ops.unitToByte(0.5 - d);
        }
        painter.row(.{ .y = y, .x0 = clip.x0, .left = coverage, .full_end = clip.x0 + @as(i32, @intCast(coverage.len)), .right = &.{} });
    }
}

pub fn drawFillRect(
    target: RenderTarget,
    rect: layout_mod.Rect,
    color: layout_mod.Color,
    opacity: f32,
    clip_state: ClipState,
) void {
    drawRoundedRect(target, rect, .{}, color, opacity, clip_state);
}

pub fn drawFillRectAny(
    target: RenderTarget,
    rect: layout_mod.Rect,
    color: layout_mod.Color,
    opacity: f32,
    clip_state: ClipState,
    xf: TransformEntry,
) void {
    if (xf.is_identity) {
        drawFillRect(target, rect, color, opacity, clip_state);
    } else {
        drawRoundedRectTransformed(target, rect, .{}, color, opacity, clip_state, xf);
    }
}

pub fn drawRoundedRect(
    target: RenderTarget,
    rect: layout_mod.Rect,
    radii: corner_radii.ResolvedCornerRadii,
    color: layout_mod.Color,
    opacity: f32,
    clip_state: ClipState,
) void {
    fillShape(target, rect, radii, .{ .solid = pixel_ops.premultiplyScaled(color, opacity) }, clip_state);
}

pub fn drawRoundedRectTransformed(
    target: RenderTarget,
    rect: layout_mod.Rect,
    radii: corner_radii.ResolvedCornerRadii,
    color: layout_mod.Color,
    opacity: f32,
    clip_state: ClipState,
    xf: TransformEntry,
) void {
    const inv = xf.inv orelse return;
    if (rect.w <= 0.0 or rect.h <= 0.0) return;
    const aabb = xf.mat.transformRectBounds(rect);
    const bounds = IntClip.fromRect(aabb).expand(1).intersect(clip_state.bounds());
    if (bounds.isEmpty()) return;

    const has_radii = !radii.isZero();
    var y = bounds.y0;
    while (y < bounds.y1) : (y += 1) {
        const py = @as(f32, @floatFromInt(y)) + 0.5;
        var x = bounds.x0;
        while (x < bounds.x1) : (x += 1) {
            const px = @as(f32, @floatFromInt(x)) + 0.5;
            const pt = inv.apply(px, py);
            const d = if (has_radii) roundedRectSdf(pt.x, pt.y, rect, radii) else rectSdf(pt.x, pt.y, rect);
            var cov = std.math.clamp(0.5 - d * xf.aa_scale, 0.0, 1.0);
            if (cov <= 0.0) continue;
            if (clip_state.has_complex) {
                cov *= clip_state.coverageAt(px, py);
                if (cov <= 0.0) continue;
            }
            target.blendPixel(@intCast(x), @intCast(y), color, cov * opacity);
        }
    }
}
