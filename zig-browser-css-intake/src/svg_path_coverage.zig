//! Bounded device-space CPU coverage for typed SVG path commands. Caller
//! must preflight paint ownership, preserveAspectRatio and layer ordering.
const std = @import("std");
const svg = @import("svg_symbols.zig");
const Vec = struct {
    x: f64,
    y: f64,
    fn lerp(a: Vec, b: Vec) Vec {
        return .{ .x = (a.x + b.x) / 2, .y = (a.y + b.y) / 2 };
    }
};
const Edge = struct { a: Vec, b: Vec };
const Intersection = struct { x: f64, winding: i32 };

pub const Geometry = struct {
    x: f64,
    y: f64,
    scale: f64,
    sx: i32,
    sy: i32,
    width: u32,
    height: u32,
};

const max_edges = 2048;
const max_pixels = 4096;
const max_side = 128;
const samples: usize = 32;
const flatness = 1.0 / 256.0;
const max_depth = 10;
const max_operations = 8 * 1024 * 1024;

const Builder = struct {
    edges: []Edge,
    len: usize = 0,

    fn line(self: *Builder, a: Vec, b: Vec) !void {
        if (a.y == b.y) return;
        if (self.len == self.edges.len) return error.SvgCoverageEdgeLimit;
        self.edges[self.len] = .{ .a = a, .b = b };
        self.len += 1;
    }

    fn flat(a: Vec, p: Vec, b: Vec) bool {
        const vx = b.x - a.x;
        const vy = b.y - a.y;
        const px = p.x - a.x;
        const py = p.y - a.y;
        const area = vx * py - vy * px;
        const len2 = vx * vx + vy * vy;
        if (len2 == 0) return px * px + py * py <= flatness * flatness;
        const epsilon = flatness * @sqrt(len2);
        const proj = vx * px + vy * py;
        return @abs(area) <= epsilon and proj >= -epsilon and proj <= len2 + epsilon;
    }

    fn cubic(self: *Builder, a: Vec, c: Vec, d: Vec, b: Vec, depth: u4) !void {
        if (flat(a, c, b) and flat(a, d, b)) return self.line(a, b);
        if (depth == max_depth) return error.SvgCoverageCurveLimit;
        const ac = a.lerp(c);
        const cd = c.lerp(d);
        const db = d.lerp(b);
        const p = ac.lerp(cd);
        const q = cd.lerp(db);
        const middle = p.lerp(q);
        try self.cubic(a, ac, p, middle, depth + 1);
        try self.cubic(middle, q, db, b, depth + 1);
    }
};

fn point(g: Geometry, cursor: Vec, x: f64, y: f64, relative: bool) !Vec {
    const p: Vec = if (relative)
        .{ .x = cursor.x + x * g.scale, .y = cursor.y + y * g.scale }
    else
        .{ .x = g.x + x * g.scale, .y = g.y + y * g.scale };
    if (!std.math.isFinite(p.x) or !std.math.isFinite(p.y) or @abs(p.x) > 65536 or @abs(p.y) > 65536)
        return error.SvgCoverageCoordinateLimit;
    return p;
}

fn setup(segments: []const svg.PathSegment, g: Geometry, edges: *Builder) !void {
    if (segments.len == 0 or segments.len > svg.max_path_segments) return error.UnsupportedSvgCoverage;
    var cursor: Vec = .{ .x = g.x, .y = g.y };
    var start = cursor;
    var control: ?Vec = null;
    var started = false;
    for (segments) |segment| {
        const a = segment.operands();
        const name = @backingInt(segment.command);
        const relative = std.ascii.isLower(name);
        if (started == false and std.ascii.toUpper(name) != 'M') return error.UnsupportedSvgCoverage;
        switch (std.ascii.toUpper(name)) {
            'M' => {
                if (started) try edges.line(cursor, start);
                cursor = try point(g, cursor, a[0], a[1], relative);
                start = cursor;
                started = true;
                control = null;
            },
            'L', 'H', 'V' => {
                const next: Vec = switch (std.ascii.toUpper(name)) {
                    'H' => if (relative) try point(g, cursor, a[0], 0, true) else .{ .x = (try point(g, cursor, a[0], 0, false)).x, .y = cursor.y },
                    'V' => if (relative) try point(g, cursor, 0, a[0], true) else .{ .x = cursor.x, .y = (try point(g, cursor, 0, a[0], false)).y },
                    else => try point(g, cursor, a[0], a[1], relative),
                };
                try edges.line(cursor, next);
                cursor = next;
                control = null;
            },
            'C', 'S' => {
                const smooth = std.ascii.toUpper(name) == 'S';
                const c = if (smooth)
                    (if (control) |prev| Vec{ .x = 2 * cursor.x - prev.x, .y = 2 * cursor.y - prev.y } else cursor)
                else
                    try point(g, cursor, a[0], a[1], relative);
                const skip: usize = if (smooth) 0 else 2;
                const d = try point(g, cursor, a[skip], a[skip + 1], relative);
                const b = try point(g, cursor, a[skip + 2], a[skip + 3], relative);
                try edges.cubic(cursor, c, d, b, 0);
                cursor = b;
                control = d;
            },
            'Z' => {
                try edges.line(cursor, start);
                cursor = start;
                control = null;
            },
            else => return error.UnsupportedSvgCoverage,
        }
    }
    // Open contours are closed only for SVG fill; this is not stroke geometry.
    try edges.line(cursor, start);
}

fn less(_: void, a: Intersection, b: Intersection) bool {
    return a.x < b.x;
}

fn covered(rule: svg.Rule, winding: i32) bool {
    return if (rule == .evenodd) @mod(winding, 2) != 0 else winding != 0;
}

fn accumulate(row: []f64, origin_x: i32, left: f64, right: f64) void {
    const origin: f64 = @floatFromInt(origin_x);
    const limit: f64 = @floatFromInt(row.len);
    const l = std.math.clamp(left - origin, 0, limit);
    const r = std.math.clamp(right - origin, 0, limit);
    const start: usize = @intFromFloat(@floor(l));
    const end: usize = @intFromFloat(@ceil(r));
    for (start..end) |i| {
        const x: f64 = @floatFromInt(i);
        row[i] += @max(0, @min(r, x + 1) - @max(l, x));
    }
}

pub fn rasterize(segments: []const svg.PathSegment, g: Geometry, rule: svg.Rule, out: []u16) !void {
    if (g.width == 0 or g.height == 0 or g.width > max_side or g.height > max_side or
        g.width * g.height > max_pixels or out.len != g.width * g.height or
        !std.math.isFinite(g.scale) or g.scale < (1.0 / 1024.0) or g.scale > 64 or
        !std.math.isFinite(g.x) or !std.math.isFinite(g.y))
        return error.UnsupportedSvgCoverage;
    var edge_storage: [max_edges]Edge = undefined;
    var edges: Builder = .{ .edges = &edge_storage };
    try setup(segments, g, &edges);
    if (edges.len * g.height * samples > max_operations) return error.SvgCoverageWorkLimit;
    // No writes to output until path and work bounds are validated.
    var intersections: [max_edges]Intersection = undefined;
    var storage: [max_side]f64 = undefined;
    const row = storage[0..g.width];
    for (0..g.height) |j| {
        @memset(row, 0);
        for (0..samples) |k| {
            const y = @as(f64, @floatFromInt(g.sy)) + @as(f64, @floatFromInt(j)) +
                (@as(f64, @floatFromInt(k)) + 0.5) / @as(f64, @floatFromInt(samples));
            var n: usize = 0;
            for (edges.edges[0..edges.len]) |edge| {
                if (y < @min(edge.a.y, edge.b.y) or y >= @max(edge.a.y, edge.b.y)) continue;
                const t = (y - edge.a.y) / (edge.b.y - edge.a.y);
                intersections[n] = .{ .x = edge.a.x + t * (edge.b.x - edge.a.x), .winding = if (edge.a.y < edge.b.y) 1 else -1 };
                n += 1;
            }
            std.mem.sort(Intersection, intersections[0..n], {}, less);
            var winding: i32 = 0;
            var left: f64 = 0;
            for (intersections[0..n]) |cross| {
                if (covered(rule, winding)) accumulate(row, g.sx, left, cross.x);
                winding += cross.winding;
                left = cross.x;
            }
        }
        for (row, 0..) |v, i| out[j * g.width + i] = @intFromFloat(@round(std.math.clamp(v / samples, 0, 1) * 65535));
    }
}

/// Clip source to an opaque sRGB device before coverage in floating-point,
/// then quantize resulting RGB. Caller must supply the *actual* opaque pixels;
/// do not use this to guess a browser layer background or group compositing.
pub fn compositeOpaque(source: [3]f64, cover: []const u16, destination: [][3]u8) !void {
    if (cover.len != destination.len or cover.len > max_pixels) return error.UnsupportedSvgCoverage;
    for (source) |c| if (!std.math.isFinite(c)) return error.UnsupportedSvgCoverage;
    for (cover, destination) |weight, *rgb| {
        const w = @as(f64, @floatFromInt(weight)) / 65535;
        for (rgb, source) |*dst, c| {
            const target: f64 = @floatFromInt(dst.*);
            dst.* = @intFromFloat(@round(target * (1 - w) + 255 * std.math.clamp(c, 0, 1) * w));
        }
    }
}

test "bounded native coverage keeps fractional edges, closure, and two fill rules" {
    var storage: [16]svg.PathSegment = undefined;
    const decoded = try svg.decodePath("M.5 .5H3.5V3.5H.5 M1 1H3V3H1", &storage);
    const g: Geometry = .{ .x = 0, .y = 0, .scale = 1, .sx = 0, .sy = 0, .width = 4, .height = 4 };
    var out: [16]u16 = undefined;
    try rasterize(decoded, g, .nonzero, &out);
    try std.testing.expectEqual(@as(u16, 16384), out[0]);
    try std.testing.expectEqual(@as(u16, 65535), out[5]);
    try rasterize(decoded, g, .evenodd, &out);
    try std.testing.expectEqual(@as(u16, 0), out[5]);
    try std.testing.expectEqual(@as(u16, 32768), out[4]);
}

test "unsupported geometry refuses before touching the mask" {
    var typed: [16]svg.PathSegment = undefined;
    const path = try svg.decodePath("M0 0a1 2 0 0 0 4 4z", &typed);
    const g: Geometry = .{ .x = 0, .y = 0, .scale = 1, .sx = 0, .sy = 0, .width = 2, .height = 2 };
    var out: [4]u16 = @splat(42);
    try std.testing.expectError(error.UnsupportedSvgCoverage, rasterize(path, g, .nonzero, &out));
    try std.testing.expectEqualSlices(u16, &(@as([4]u16, @splat(42))), &out);
}

test "no 8-bit source quantization before blending and changeable backing" {
    const mask: []const u16 = &.{ 0, 32768, 65535 };
    var rgb: [3][3]u8 = .{ .{ 255, 255, 255 }, .{ 255, 0, 1 }, .{ 5, 8, 10 } };
    try compositeOpaque(.{ -0.13131879148683365, 0.7364118594919185, 1.0042939221782003 }, mask, &rgb);
    try std.testing.expectEqualDeep([3][3]u8{ .{ 255, 255, 255 }, .{ 127, 94, 128 }, .{ 0, 188, 255 } }, rgb);
}

/// A conservative fill hull used for tile/paint-order separation, never as
/// visible coverage. Bezier control points bound curves. Rotated SVG arcs use
/// corrected radii and a center/ellipse envelope, independent of the sweep.
pub const Hull = struct {
    left: f64 = std.math.inf(f64),
    top: f64 = std.math.inf(f64),
    right: f64 = -std.math.inf(f64),
    bottom: f64 = -std.math.inf(f64),

    fn add(self: *Hull, v: Vec) void {
        self.left = @min(self.left, v.x);
        self.top = @min(self.top, v.y);
        self.right = @max(self.right, v.x);
        self.bottom = @max(self.bottom, v.y);
    }

    /// Tile uses half-open bounds. Use a configured outward fringe when
    /// comparing unknown anti-alias/backing shapes in device coordinates.
    pub fn separatedX(a: Hull, b: Hull, fringe: f64) bool {
        return @ceil(a.right + fringe) <= @floor(b.left - fringe) or
            @ceil(b.right + fringe) <= @floor(a.left - fringe);
    }
};

pub fn visualHull(segments: []const svg.PathSegment) !Hull {
    if (segments.len == 0 or segments.len > svg.max_path_segments or
        (segments[0].command != .move and segments[0].command != .move_relative))
        return error.UnsupportedSvgCoverage;
    const local: Geometry = .{ .x = 0, .y = 0, .scale = 1, .sx = 0, .sy = 0, .width = 1, .height = 1 };
    var h: Hull = .{};
    var cursor: Vec = .{ .x = 0, .y = 0 };
    var start = cursor;
    var control: ?Vec = null;
    var previous: u8 = 0;
    for (segments) |segment| {
        const a = segment.operands();
        const name = @backingInt(segment.command);
        const relative = std.ascii.isLower(name);
        const kind = std.ascii.toUpper(name);
        switch (kind) {
            'M', 'L', 'T' => {
                const next = try point(local, cursor, a[0], a[1], relative);
                if (kind == 'M') start = next;
                if (kind == 'T') {
                    control = if (control != null and (previous == 'Q' or previous == 'T'))
                        .{ .x = 2 * cursor.x - control.?.x, .y = 2 * cursor.y - control.?.y }
                    else
                        cursor;
                    h.add(control.?);
                } else control = null;
                cursor = next;
            },
            'H' => {
                cursor.x = (try point(local, cursor, a[0], 0, relative)).x;
                control = null;
            },
            'V' => {
                cursor.y = (try point(local, cursor, 0, a[0], relative)).y;
                control = null;
            },
            'C', 'S', 'Q' => {
                const smooth = kind == 'S';
                const c: Vec = if (smooth) (if (control != null and (previous == 'C' or previous == 'S'))
                    .{ .x = 2 * cursor.x - control.?.x, .y = 2 * cursor.y - control.?.y }
                else
                    cursor) else try point(local, cursor, a[0], a[1], relative);
                h.add(c);
                const n: usize = if (smooth) 0 else 2;
                if (kind == 'Q') {
                    control = c;
                    cursor = try point(local, cursor, a[2], a[3], relative);
                } else {
                    control = try point(local, cursor, a[n], a[n + 1], relative);
                    h.add(control.?);
                    cursor = try point(local, cursor, a[n + 2], a[n + 3], relative);
                }
            },
            'A' => {
                const next = try point(local, cursor, a[5], a[6], relative);
                if (a[0] > 0 and a[1] > 0 and (next.x != cursor.x or next.y != cursor.y)) {
                    const middle = cursor.lerp(next);
                    const phi = a[2] * std.math.pi / 180;
                    const c = @cos(phi);
                    const s = @sin(phi);
                    const dx = cursor.x - middle.x;
                    const dy = cursor.y - middle.y;
                    const ux = (c * dx + s * dy) / a[0];
                    const uy = (-s * dx + c * dy) / a[1];
                    const k = @max(1, @sqrt(ux * ux + uy * uy));
                    const rx = k * a[0];
                    const ry = k * a[1];
                    const ex = 2 * @sqrt((rx * c) * (rx * c) + (ry * s) * (ry * s));
                    const ey = 2 * @sqrt((rx * s) * (rx * s) + (ry * c) * (ry * c));
                    if (!std.math.isFinite(ex) or !std.math.isFinite(ey) or ex > 65536 or ey > 65536)
                        return error.SvgCoverageCoordinateLimit;
                    h.add(.{ .x = middle.x - ex, .y = middle.y - ey });
                    h.add(.{ .x = middle.x + ex, .y = middle.y + ey });
                }
                cursor = next;
                control = null;
            },
            'Z' => {
                cursor = start;
                control = null;
            },
            else => return error.UnsupportedSvgCoverage,
        }
        h.add(cursor);
        previous = kind;
    }
    return h;
}

test "native conservative ink hull recognizes real separation and retains reflected control and adjusted arcs" {
    var storage: [16]svg.PathSegment = undefined;
    const first = try visualHull(try svg.decodePath("M2 2 C3 2 6 5 4 3 S6 4 6 6z", &storage));
    try std.testing.expect(first.top <= 1 and first.right >= 6);
    const near = try visualHull(try svg.decodePath("M4 0 A1 1 0 0 0 10 0", &storage));
    try std.testing.expect(near.left <= 1 and near.right >= 13);
    try std.testing.expect(!first.separatedX(near, 1));
    const far = try visualHull(try svg.decodePath("M20 0 l6 6 v3z", &storage));
    try std.testing.expect(first.separatedX(far, 1));
}

/// A tiny opaque orthogonal path on an integral device pixel grid has no
/// antialiasing overlap and needs no predecessor backdrop. This proof
/// rejects merely near-integer coords, curves, diagonal closures and
/// transform scaling; a final full-coverage check guards the same edges.
pub fn integralIdentityMask(segments: []const svg.PathSegment, width: u8, height: u8, rule: svg.Rule, mask: *[256]u16) ![]const u16 {
    if (width == 0 or height == 0 or width > 16 or height > 16 or segments.len == 0 or segments.len > 64)
        return error.UnsupportedSvgCoverage;
    var cursor: Vec = .{ .x = 0, .y = 0 };
    var start = cursor;
    var open = false;
    const g: Geometry = .{ .x = 0, .y = 0, .scale = 1, .sx = 0, .sy = 0, .width = width, .height = height };
    for (segments) |segment| {
        const name = @backingInt(segment.command);
        const a = segment.operands();
        const relative = std.ascii.isLower(name);
        const last = cursor;
        switch (std.ascii.toUpper(name)) {
            'M' => {
                if (open and last.x != start.x and last.y != start.y) return error.UnsupportedSvgCoverage;
                cursor = try point(g, cursor, a[0], a[1], relative);
                start = cursor;
                open = true;
            },
            'L', 'H', 'V', 'Z' => {
                if (!open) return error.UnsupportedSvgCoverage;
                cursor = switch (std.ascii.toUpper(name)) {
                    'L' => try point(g, cursor, a[0], a[1], relative),
                    'H' => .{ .x = if (relative) cursor.x + a[0] else a[0], .y = cursor.y },
                    'V' => .{ .x = cursor.x, .y = if (relative) cursor.y + a[0] else a[0] },
                    'Z' => start,
                    else => unreachable,
                };
                if (last.x != cursor.x and last.y != cursor.y) return error.UnsupportedSvgCoverage;
            },
            else => return error.UnsupportedSvgCoverage,
        }
        if (cursor.x != @floor(cursor.x) or cursor.y != @floor(cursor.y) or
            cursor.x < 0 or cursor.y < 0 or cursor.x > @as(f64, @floatFromInt(width)) or
            cursor.y > @as(f64, @floatFromInt(height))) return error.UnsupportedSvgCoverage;
    }
    if (cursor.x != start.x and cursor.y != start.y) return error.UnsupportedSvgCoverage;
    const support = mask[0 .. @as(usize, width) * height];
    try rasterize(segments, g, rule, support);
    for (support) |val| if (val != 0 and val != 65535) return error.UnsupportedSvgCoverage;
    return support;
}

test "integral native fill spans over empty SVG cells, rejects fractional coverage and implicit diagonals" {
    var commands: [32]svg.PathSegment = undefined;
    var mask: [256]u16 = undefined;
    const shape = try svg.decodePath("M2 0h1v2h2v1h-2v2h-1v-2h-2v-1h2z", &commands);
    const coverage = try integralIdentityMask(shape, 5, 5, .nonzero, &mask);
    for (coverage, 0..) |v, i| try std.testing.expectEqual(@as(u16, if (i / 5 == 2 or i % 5 == 2) 65535 else 0), v);
    for ([_][]const u8{ "M0 0H5V5", "M0.0001 0H5V5H0.0001Z", "M0 0Q5 0 5 5Z", "M0 0H6V5H0Z" }) |text| {
        const invalid = try svg.decodePath(text, &commands);
        try std.testing.expectError(error.UnsupportedSvgCoverage, integralIdentityMask(invalid, 5, 5, .nonzero, &mask));
    }
}
