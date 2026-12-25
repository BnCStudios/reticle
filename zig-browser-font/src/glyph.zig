//! Turns one glyph into a mask of pixel coverage.

const std = @import("std");
const ttf = @import("ttf.zig");
const aa_path = @import("aa_path.zig");
const aa_edge = @import("aa_edge.zig");
const hint_outline = @import("hint_outline.zig");
const hint_edges = @import("hint_edges.zig");
const hint_metrics = @import("hint_metrics.zig");
const bytecode_glyph = @import("bytecode_glyph.zig");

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

pub const Hinting = union(enum) {
    none,
    automatic: Automatic,
    program: *bytecode_glyph.Program,
};

pub const Automatic = struct {
    metrics: *const hint_metrics.Metrics,
    non_base: bool = false,
    /// See `hint_edges.Options`.
    whole: bool = false,
    italic: bool = false,
};

/// The advance in whole pixels, rounded as FreeType does: twice.
pub fn scaledAdvance(font: ttf.Font, glyph: u16, size: f32) f32 {
    return @floatFromInt(hint_edges.round(scaledWidth(font, glyph, .plain(size, font.head.units_per_em))) >> 6);
}

fn scaledWidth(font: ttf.Font, glyph: u16, scale: hint_metrics.Scale) i32 {
    const units = if (font.horizontalMetrics(glyph)) |m| m.advance_width else |_| 0;
    return hint_outline.multiply(units, scale.x);
}

/// How far text goes on after a glyph whose width was fitted.
pub fn fittedAdvance(allocator: std.mem.Allocator, font: ttf.Font, glyph: u16, automatic: Automatic, size: f32) error{OutOfMemory}!f32 {
    var arena_state: std.heap.ArenaAllocator = .init(allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var outline = try load(arena, font, glyph) orelse return scaledAdvance(font, glyph, size);
    const place = try fit(arena, &outline, font, glyph, automatic, size);
    return @floatFromInt((place.end -| place.start) >> 6);
}

/// Where the glyph's own space starts and ends, in 1/64 pixels.
const Space = struct { start: i32, end: i32 };

fn fit(arena: std.mem.Allocator, outline: *hint_outline.Outline, font: ttf.Font, glyph: u16, automatic: Automatic, size: f32) error{OutOfMemory}!Space {
    const metrics = automatic.metrics;
    const scale: hint_metrics.Scale = .init(metrics, size, font.head.units_per_em);
    outline.analyze();
    const sides = try hint_edges.hint(arena, outline, metrics, scale, .{
        .size = size,
        .non_base = automatic.non_base,
        .whole = automatic.whole,
        .italic = automatic.italic,
    });
    const width = scaledWidth(font, glyph, scale);
    const s = sides orelse return .{ .start = 0, .end = hint_edges.round(width) };
    if (metrics.ideographic) return .{ .start = 0, .end = hint_edges.round(width) };
    const before = s.left.opos;
    const after = width -| s.right.opos;
    var start = hint_edges.round(s.left.pos -| before -| @as(i32, if (before < 24) 8 else 0));
    var end = hint_edges.round(s.right.pos +| after +| @as(i32, if (after < 24) 8 else 0));
    if (start >= s.left.pos and before > 0) start -|= 64;
    if (end <= s.right.pos and after > 0) end +|= 64;
    return .{ .start = start, .end = end };
}

pub fn rasterize(
    allocator: std.mem.Allocator,
    font: ttf.Font,
    glyph: u16,
    hinting: Hinting,
    options: Options,
) error{OutOfMemory}!Mask {
    if (!(options.size > 0) or options.size > max_size) return .{};
    var arena_state: std.heap.ArenaAllocator = .init(allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var outline = try fitted(arena, font, glyph, hinting, options) orelse return .{};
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

/// The points in 1/64 pixels. Null for a glyph that draws nothing, or is broken.
fn fitted(arena: std.mem.Allocator, font: ttf.Font, glyph: u16, hinting: Hinting, options: Options) error{OutOfMemory}!?hint_outline.Outline {
    // A slanted glyph is no longer upright, so it does not fit the pixels.
    const hinted = !options.oblique and options.size <= max_hinted_size;
    if (hinted and hinting == .program and !hinting.program.off) {
        const drawn = try hinting.program.draw(arena, glyph) orelse return null;
        return if (drawn.outline.points.len == 0) null else drawn.outline;
    }
    var outline = try load(arena, font, glyph) orelse return null;
    if (hinted and hinting == .automatic) {
        const place = try fit(arena, &outline, font, glyph, hinting.automatic, options.size);
        if (hinting.automatic.whole) for (outline.points) |*p| {
            p.x -|= place.start;
        };
    } else {
        const scale: hint_metrics.Scale = .plain(options.size, font.head.units_per_em);
        for (outline.points) |*p| {
            p.x = hint_outline.multiply(p.fx, scale.x);
            p.y = hint_outline.multiply(p.fy, scale.y);
        }
    }
    return outline;
}

fn load(arena: std.mem.Allocator, font: ttf.Font, glyph: u16) error{OutOfMemory}!?hint_outline.Outline {
    const source = font.decodeGlyph(arena, glyph) catch |err| switch (err) {
        error.OutOfMemory => |e| return e,
        else => return null,
    };
    return if (source.isEmpty()) null else try .init(arena, source, font.head.units_per_em);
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
        return .{ .x = p.x, .y = p.y };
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
                moved[i].x +|= std.math.lossyCast(i32, @round(outwards * sum[0] / share * reach));
                moved[i].y +|= std.math.lossyCast(i32, @round(outwards * sum[1] / share * reach));
            }
            if (i == contour.last) break;
        }
    }
    outline.points = moved;
}

fn direction(a: hint_outline.Point, b: hint_outline.Point) [2]f32 {
    const dx: f32 = @floatFromInt(b.x -| a.x);
    const dy: f32 = @floatFromInt(b.y -| a.y);
    const length = @sqrt(dx * dx + dy * dy);
    return if (length == 0) .{ 0, 0 } else .{ dx / length, dy / length };
}
