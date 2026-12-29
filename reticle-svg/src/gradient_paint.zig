const std = @import("std");
const svg = @import("svg.zig");
const transform = @import("transform.zig");
const Box = @import("bounds.zig").Box;

/// A gradient as one shape uses it, with its lengths resolved.
pub const Sampler = struct {
    stops: []const svg.GradientStop,
    spread: svg.SpreadMethod,
    geometry: Geometry,
    /// From pixels to the user space of the shape.
    to_user: ?transform.Matrix,
    /// The box that spans the unit square, for gradients in its units.
    box: ?Box,
    to_gradient: ?transform.Matrix,

    /// Null if the gradient has no stops, and so paints nothing.
    pub fn init(g: *const svg.Gradient, viewport: svg.Size, to_user: ?transform.Matrix, shape_box: Box) ?Sampler {
        if (g.stops.len == 0) return null;
        const by_box = g.units == .object_bounding_box;
        const reference: svg.Size = if (by_box) .{ .width = 1.0, .height = 1.0 } else viewport;
        const has_area = shape_box.width() > 1e-5 and shape_box.height() > 1e-5;
        return .{
            .stops = g.stops,
            .spread = g.spread,
            .geometry = switch (g.kind) {
                .linear => .linear(g, reference),
                .radial => .radial(g, reference),
            },
            .to_user = to_user,
            .box = if (by_box and has_area) shape_box else null,
            .to_gradient = g.transform.inverse(),
        };
    }

    pub fn at(self: *const Sampler, dev_x: f32, dev_y: f32) svg.Color {
        var pt: transform.Point = .{ .x = dev_x, .y = dev_y };
        if (self.to_user) |m| pt = m.apply(pt);
        if (self.box) |b| {
            pt.x = (pt.x - b.min_x) / b.width();
            pt.y = (pt.y - b.min_y) / b.height();
        }
        if (self.to_gradient) |m| pt = m.apply(pt);

        const raw_t = self.geometry.offset(pt) orelse return stopColor(self.stops[self.stops.len - 1]);
        const t: f32 = switch (self.spread) {
            .pad => raw_t,
            .repeat => raw_t - @floor(raw_t),
            .reflect => blk: {
                const m = raw_t - 2.0 * @floor(raw_t * 0.5);
                break :blk if (m <= 1.0) m else 2.0 - m;
            },
        };
        return colorAt(self.stops, t);
    }
};

const Geometry = union(enum) {
    /// All of it has the color of the last stop.
    degenerate,
    /// `wide_dx` and `wide_dy` are the same vector, also where it does not fit
    /// into single precision.
    line: struct { x: f32, y: f32, dx: f32, dy: f32, square: f32, wide_dx: f64, wide_dy: f64 },
    circle: struct { x: f32, y: f32, r: f32 },
    /// Circles that grow from the focal point to the outer circle, whose center
    /// is at `cx`, `cy` from there. `inner` is its radius squared less the square
    /// of that distance, and above zero.
    focal: struct { fx: f64, fy: f64, cx: f64, cy: f64, inner: f64 },

    fn linear(g: *const svg.Gradient, reference: svg.Size) Geometry {
        const x = g.x1.of(reference.width);
        const y = g.y1.of(reference.height);
        const x2 = g.x2.of(reference.width);
        const y2 = g.y2.of(reference.height);
        const dx = x2 - x;
        const dy = y2 - y;
        if (dx == 0.0 and dy == 0.0) return .degenerate;
        const square = dx * dx + dy * dy;
        return .{ .line = .{
            .x = x,
            .y = y,
            .dx = dx,
            .dy = dy,
            .square = square,
            .wide_dx = @as(f64, x2) - x,
            .wide_dy = @as(f64, y2) - y,
        } };
    }

    fn radial(g: *const svg.Gradient, reference: svg.Size) Geometry {
        const x = g.cx.of(reference.width);
        const y = g.cy.of(reference.height);
        const r = g.r.of(reference.diagonal());
        if (!(r > 0.0)) return .degenerate;
        const fx = if (g.fx) |v| v.of(reference.width) else x;
        const fy = if (g.fy) |v| v.of(reference.height) else y;
        if (fx == x and fy == y) return .{ .circle = .{ .x = x, .y = y, .r = r } };

        // Double precision holds the squares of every finite f32.
        var from_x = @as(f64, fx) - x;
        var from_y = @as(f64, fy) - y;
        const radius: f64 = r;
        const distance = @sqrt(from_x * from_x + from_y * from_y);
        var inner = radius * radius - (from_x * from_x + from_y * from_y);
        if (inner <= 0.0) {
            // As SVG 1.1 has it, a focal point outside the circle moves to its edge.
            // A millionth of the radius within, every point has an offset.
            const farthest = radius * (1.0 - 1e-6);
            from_x *= farthest / distance;
            from_y *= farthest / distance;
            inner = radius * radius - (from_x * from_x + from_y * from_y);
        }
        // Not finite, or a radius whose square is.
        if (!(inner > 0.0 and std.math.isFinite(inner))) return .{ .circle = .{ .x = x, .y = y, .r = r } };
        return .{ .focal = .{ .fx = x + from_x, .fy = y + from_y, .cx = -from_x, .cy = -from_y, .inner = inner } };
    }

    /// Where `p` lies between the start, 0, and the end, 1. Null for the last stop.
    fn offset(self: Geometry, p: transform.Point) ?f32 {
        switch (self) {
            .degenerate => return null,
            .line => |l| {
                if (l.square >= std.math.floatMin(f32) and std.math.isFinite(l.square)) {
                    const t = ((p.x - l.x) * l.dx + (p.y - l.y) * l.dy) / l.square;
                    if (std.math.isFinite(t)) return t;
                }
                // Lengths or products that do not fit into single precision.
                const x = @as(f64, p.x) - l.x;
                const y = @as(f64, p.y) - l.y;
                return narrow((x * l.wide_dx + y * l.wide_dy) / (l.wide_dx * l.wide_dx + l.wide_dy * l.wide_dy));
            },
            .circle => |c| {
                const t = transform.length(p.x - c.x, p.y - c.y) / c.r;
                if (std.math.isFinite(t)) return t;
                const x = @as(f64, p.x) - c.x;
                const y = @as(f64, p.y) - c.y;
                return narrow(@sqrt(x * x + y * y) / c.r);
            },
            .focal => |f| {
                // The positive t for which `p` is on the circle with the radius
                // t r around the point t of the way from the focus to the center.
                const dx = @as(f64, p.x) - f.fx;
                const dy = @as(f64, p.y) - f.fy;
                const along = dx * f.cx + dy * f.cy;
                const square = dx * dx + dy * dy;
                if (square == 0.0) return 0.0;
                const root = @sqrt(along * along + f.inner * square);
                // Both are the same number. Neither subtracts near values.
                return narrow(if (along > 0.0) square / (along + root) else (root - along) / f.inner);
            },
        }
    }
};

/// The nearest finite single, so that `repeat` and `reflect` stay in order.
fn narrow(t: f64) f32 {
    const most = std.math.floatMax(f32);
    return @floatCast(std.math.clamp(t, -most, most));
}

/// The color at `t`: the first stop before all of them, the last one after them,
/// at the offset that several share, and where `t` has no order.
fn colorAt(stops: []const svg.GradientStop, t: f32) svg.Color {
    if (t < stops[0].offset) return stopColor(stops[0]);
    for (stops[0 .. stops.len - 1], stops[1..]) |s0, s1| {
        if (!(t < s1.offset)) continue;
        const u = (t - s0.offset) / (s1.offset - s0.offset);
        const c0 = stopColor(s0);
        const c1 = stopColor(s1);
        return .{
            .r = lerpU8(c0.r, c1.r, u),
            .g = lerpU8(c0.g, c1.g, u),
            .b = lerpU8(c0.b, c1.b, u),
            .a = lerpU8(c0.a, c1.a, u),
        };
    }
    return stopColor(stops[stops.len - 1]);
}

fn stopColor(s: svg.GradientStop) svg.Color {
    return .{
        .r = s.color.r,
        .g = s.color.g,
        .b = s.color.b,
        .a = svg.toByte(@as(f32, @floatFromInt(s.color.a)) * s.opacity),
    };
}

fn lerpU8(a: u8, b: u8, t: f32) u8 {
    const fa: f32 = @floatFromInt(a);
    const fb: f32 = @floatFromInt(b);
    return svg.toByte(fa + (fb - fa) * t);
}
