//! Turns one glyph into a mask of pixel coverage.

const std = @import("std");
const ttf = @import("ttf.zig");
const aa_path = @import("aa_path.zig");
const aa_edge = @import("aa_edge.zig");
const hint_outline = @import("hint_outline.zig");
const hint_edges = @import("hint_edges.zig");
const hint_metrics = @import("hint_metrics.zig");

/// Coverage around the glyph's origin; `y` grows downwards.
pub const Mask = struct {
    x: i32 = 0,
    y: i32 = 0,
    width: u32 = 0,
    height: u32 = 0,
    pixels: []u8 = &.{},

    pub fn deinit(self: *Mask, allocator: std.mem.Allocator) void {
        allocator.free(self.pixels);
        self.* = .{};
    }
};

/// Larger text is drawn as designed, without hinting.
pub const max_hinted_size = 1024;
pub const max_size = 4000;

pub const Options = struct {
    size: f32,
    /// Quarters of a pixel to the right.
    offset: u2 = 0,
    /// Slant or thicken a font that has no such face.
    oblique: bool = false,
    bold: bool = false,
};

/// Null `metrics` means that the glyph belongs to no script that can be hinted.
pub fn rasterize(
    allocator: std.mem.Allocator,
    font: ttf.Font,
    glyph: u16,
    metrics: ?*const hint_metrics.Metrics,
    non_base: bool,
    options: Options,
) error{OutOfMemory}!Mask {
    if (!(options.size > 0) or options.size > max_size) return .{};
    var arena_state: std.heap.ArenaAllocator = .init(allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const source = font.decodeGlyph(arena, glyph) catch |err| switch (err) {
        error.OutOfMemory => |e| return e,
        // A broken glyph draws nothing.
        else => return .{},
    };
    if (source.isEmpty()) return .{};
    const units = font.head.units_per_em;
    var outline: hint_outline.Outline = try .init(arena, source, units);
    if (metrics != null and !options.oblique and options.size <= max_hinted_size) {
        outline.analyze();
        try hint_edges.hint(arena, &outline, metrics.?, .init(metrics.?, options.size, units), non_base);
    } else {
        const scale: hint_metrics.Scale = .plain(options.size, units);
        for (outline.points) |*p| {
            p.ox = hint_outline.multiply(p.fx, scale.x);
            p.y = hint_outline.multiply(p.fy, scale.y);
        }
    }
    if (options.bold) try thicken(arena, &outline, options.size);

    var path = try trace(arena, outline);
    if (options.oblique) for (path.points.items) |*p| {
        p.x -= p.y / 4;
    };
    path.translate(@as(f32, @floatFromInt(options.offset)) / 4, 0);
    const area = path.bounds() orelse return .{};
    const pixels = try allocator.alloc(u8, @as(usize, area.width()) * area.height());
    errdefer allocator.free(pixels);
    try aa_path.fill(allocator, path, area, pixels);
    return .{ .x = area.x0, .y = area.y0, .width = area.width(), .height = area.height(), .pixels = pixels };
}

/// The outline as lines and curves, in pixels.
fn trace(arena: std.mem.Allocator, outline: hint_outline.Outline) error{OutOfMemory}!aa_path.Path {
    var path: aa_path.Path = .{};
    for (outline.contours) |contour| {
        const points = outline.points[contour.first .. @as(usize, contour.last) + 1];
        if (points.len < 2) continue;
        const last = points[points.len - 1];
        var rest = points;
        const start: Place = if (points[0].on_curve) blk: {
            rest = points[1..];
            break :blk .of(points[0]);
        } else if (last.on_curve) blk: {
            rest = points[0 .. points.len - 1];
            break :blk .of(last);
        } else .between(.of(last), .of(points[0]));
        try path.moveTo(arena, start.pixels());
        var control: ?Place = null;
        for (rest) |p| {
            const place: Place = .of(p);
            if (control) |c| {
                const to = if (p.on_curve) place else Place.between(c, place);
                try path.quadTo(arena, c.pixels(), to.pixels());
            } else if (p.on_curve) {
                try path.lineTo(arena, place.pixels());
            }
            control = if (p.on_curve) null else place;
        }
        if (control) |c| try path.quadTo(arena, c.pixels(), start.pixels());
    }
    return path;
}

/// 1/64 pixels.
const Place = struct {
    x: i32,
    y: i32,

    fn of(p: hint_outline.Point) Place {
        return .{ .x = p.ox, .y = p.y };
    }

    fn between(a: Place, b: Place) Place {
        return .{ .x = @divTrunc(a.x +| b.x, 2), .y = @divTrunc(a.y +| b.y, 2) };
    }

    fn pixels(self: Place) aa_edge.Point {
        return .{ .x = @as(f32, @floatFromInt(self.x)) / 64.0, .y = -@as(f32, @floatFromInt(self.y)) / 64.0 };
    }
};

/// Moves every point outwards by half of the extra stroke width.
fn thicken(arena: std.mem.Allocator, outline: *hint_outline.Outline, size: f32) error{OutOfMemory}!void {
    const t = std.math.clamp((size - 9.0) / (36.0 - 9.0), 0.0, 1.0);
    const reach = size * std.math.lerp(1.0 / 24.0, 1.0 / 32.0, t) * 64.0 / 2.0;
    const outwards: f32 = if (outline.windsClockwise()) -1 else 1;
    const moved = try arena.dupe(hint_outline.Point, outline.points);
    for (outline.contours) |contour| {
        var i = contour.first;
        while (true) : (i += 1) {
            const p = outline.points[i];
            const a = direction(outline.points[contour.previous(i)], p);
            const b = direction(p, outline.points[contour.next(i)]);
            // The two sides' normals, joined at the corner.
            const sum: [2]f32 = .{ -(a[1] + b[1]), a[0] + b[0] };
            const share = 1.0 + a[0] * b[0] + a[1] * b[1];
            if (share > 0.25) {
                moved[i].ox += @intFromFloat(@round(outwards * sum[0] / share * reach));
                moved[i].y += @intFromFloat(@round(outwards * sum[1] / share * reach));
            }
            if (i == contour.last) break;
        }
    }
    outline.points = moved;
}

fn direction(a: hint_outline.Point, b: hint_outline.Point) [2]f32 {
    const dx: f32 = @floatFromInt(b.ox -| a.ox);
    const dy: f32 = @floatFromInt(b.y -| a.y);
    const length = @sqrt(dx * dx + dy * dy);
    return if (length == 0) .{ 0, 0 } else .{ dx / length, dy / length };
}
