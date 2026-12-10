//! Bounded, opaque legacy-sRGB conic gradients. Stop fixup is independent
//! from physical raster geometry and never sorts authored stops.
const std = @import("std");
const font = @import("font_length.zig");
const colors = @import("color_cssom.zig");
const Tokens = @import("visual_values.zig").Tokens;
pub const Fault = error{UnsupportedConicGradient};
const ws = " \t\r\n\x0c";
pub const Center = enum { middle, top_right, percentage };
pub const Stop = struct { color: [3]u8, alpha: u8 = 255, turn: f32 = 0 };
pub const Gradient = struct {
    center: Center = .middle,
    axis: enum { conic, toward_top } = .conic,
    size: u8 = 0,
    origin: [2]f32 = .{ 0.5, 0.5 },
    rotation: f32 = 0,
    stops: [4]Stop = @splat(.{ .color = @splat(0) }),

    pub fn hasAlpha(self: Gradient) bool {
        for (self.stops[0..self.size]) |sample| if (sample.alpha != 255) return true;
        return false;
    }
    pub fn pixel(self: Gradient, width: u32, height: u32, x: u32, y: u32) [3]u8 {
        const sample = self.rgba(width, height, x, y);
        return sample[0..3].*;
    }
    pub fn rgba(self: Gradient, width: u32, height: u32, x: u32, y: u32) [4]u8 {
        const w: f64 = @floatFromInt(width);
        const h: f64 = @floatFromInt(height);
        const cx = w * self.origin[0];
        const cy = h * self.origin[1];
        const dx = @as(f64, @floatFromInt(x)) + 0.5 - cx;
        const dy = @as(f64, @floatFromInt(y)) + 0.5 - cy;
        const rotated = std.math.atan2(dx, -dy) / (2 * std.math.pi) - self.rotation;
        const angle = rotated - @floor(rotated);
        const p: f32 = @floatCast(if (self.axis == .toward_top) 1 - (@as(f64, @floatFromInt(y)) + 0.5) / h else angle);
        const roster = self.stops[0..self.size];
        if (p < roster[0].turn) return packedColor(roster[0]);
        for (roster[1..], 1..) |hi, i| {
            if (p >= hi.turn) continue;
            const lo = roster[i - 1];
            const mix = (p - lo.turn) / (hi.turn - lo.turn);
            const left_alpha: f32 = @floatFromInt(lo.alpha);
            const right_alpha: f32 = @floatFromInt(hi.alpha);
            const alpha = left_alpha + (right_alpha - left_alpha) * mix;
            if (alpha <= 0) return .{ 0, 0, 0, 0 };
            var out: [4]u8 = undefined;
            out[3] = @intFromFloat(@round(alpha));
            for (lo.color, hi.color, out[0..3]) |a, b, *c| {
                const low: f32 = @floatFromInt(a);
                const high: f32 = @floatFromInt(b);
                c.* = @intFromFloat(@round(std.math.clamp((low * left_alpha * (1 - mix) + high * right_alpha * mix) / alpha, 0, 255)));
            }
            return out;
        }
        return packedColor(roster[roster.len - 1]);
    }
};
fn packedColor(sample: Stop) [4]u8 {
    return .{ sample.color[0], sample.color[1], sample.color[2], sample.alpha };
}
fn trim(raw: []const u8) []const u8 {
    return std.mem.trim(u8, raw, ws);
}
fn eq(a: []const u8, b: []const u8) bool {
    return std.ascii.eqlIgnoreCase(a, b);
}
pub fn candidate(raw: []const u8) bool {
    return std.ascii.startsWithIgnoreCase(trim(raw), "conic-gradient(") or std.ascii.startsWithIgnoreCase(trim(raw), "linear-gradient(to top,");
}
fn split(raw: *[]const u8) Fault!?[]const u8 {
    if (raw.len == 0) return null;
    const v = raw.*;
    var depth: usize = 0;
    for (v, 0..) |ch, i| switch (ch) {
        '(' => {
            depth += 1;
            if (depth > 3) return error.UnsupportedConicGradient;
        },
        ')' => {
            if (depth == 0) return error.UnsupportedConicGradient;
            depth -= 1;
        },
        ',' => if (depth == 0) {
            raw.* = trim(v[i + 1 ..]);
            const item = trim(v[0..i]);
            return if (item.len == 0 or raw.len == 0) error.UnsupportedConicGradient else item;
        },
        '"', '\'', '\\', '/', 0 => return error.UnsupportedConicGradient,
        else => {},
    };
    if (depth != 0) return error.UnsupportedConicGradient;
    raw.* = "";
    return trim(v);
}
fn parseAngle(raw: []const u8, allow_percent: bool) Fault!f64 {
    const suffix: usize, const divisor: f64 = if (std.ascii.endsWithIgnoreCase(raw, "deg")) .{ 3, 360 } else if (std.ascii.endsWithIgnoreCase(raw, "turn")) .{ 4, 1 } else if (allow_percent and std.mem.endsWith(u8, raw, "%")) .{ 1, 100 } else return error.UnsupportedConicGradient;
    const n = font.number(raw[0 .. raw.len - suffix]) orelse return error.UnsupportedConicGradient;
    return n / divisor;
}
fn parseTurn(raw: []const u8) Fault!f32 {
    const n = try parseAngle(raw, true);
    if (n < 0 or n > 1) return error.UnsupportedConicGradient;
    return @floatCast(n);
}
fn percentage(raw: []const u8) Fault!f32 {
    if (!std.mem.endsWith(u8, raw, "%")) return error.UnsupportedConicGradient;
    const n = font.number(raw[0 .. raw.len - 1]) orelse return error.UnsupportedConicGradient;
    if (n < -200 or n > 300) return error.UnsupportedConicGradient;
    return @floatCast(n / 100);
}
fn header(v: []const u8, gradient: *Gradient) Fault!bool {
    var parts = std.mem.tokenizeAny(u8, v, ws);
    var first = parts.next() orelse return error.UnsupportedConicGradient;
    if (eq(first, "from")) {
        const rotation = try parseAngle(parts.next() orelse return error.UnsupportedConicGradient, false);
        if (@abs(rotation) > 100) return error.UnsupportedConicGradient;
        gradient.rotation = @floatCast(rotation - @floor(rotation));
        first = parts.next() orelse return true;
        if (!eq(first, "at")) return error.UnsupportedConicGradient;
    }
    if (!eq(first, "at")) return false;
    const x = parts.next() orelse return error.UnsupportedConicGradient;
    const y = parts.next();
    if (parts.next() != null) return error.UnsupportedConicGradient;
    if (eq(x, "center") and y == null) return true;
    const second = y orelse return error.UnsupportedConicGradient;
    if ((eq(x, "top") and eq(second, "right")) or (eq(x, "right") and eq(second, "top"))) {
        gradient.origin = .{ 1, 0 };
        gradient.center = .top_right;
    } else {
        gradient.origin = .{ try percentage(x), try percentage(second) };
        gradient.center = .percentage;
    }
    return true;
}
fn stop(raw: []const u8, linear: bool) Fault!struct { color: [3]u8, alpha: u8, turn: ?f32 } {
    var parts: Tokens = .{ .raw = raw };
    const term = (parts.next() catch return error.UnsupportedConicGradient) orelse return error.UnsupportedConicGradient;
    if (term.len == 0) return error.UnsupportedConicGradient;
    // No polar/wide-gamut interpolation or dependency on currentColor.
    if (term[0] != '#' and !std.ascii.startsWithIgnoreCase(term, "rgb(") and
        !std.ascii.startsWithIgnoreCase(term, "rgba("))
    {
        for (term) |byte| if (!std.ascii.isAlphabetic(byte)) return error.UnsupportedConicGradient;
        if (@import("named_colors.zig").lookup(term) == null and !(linear and eq(term, "transparent"))) return error.UnsupportedConicGradient;
    }
    const ink = colors.paintSdrSample(term, .{}) orelse return error.UnsupportedConicGradient;
    if (!linear and ink[3] != 255) return error.UnsupportedConicGradient;
    const angle = parts.next() catch return error.UnsupportedConicGradient;
    if (linear and angle != null and !std.mem.endsWith(u8, angle.?, "%")) return error.UnsupportedConicGradient;
    if ((parts.next() catch return error.UnsupportedConicGradient) != null) return error.UnsupportedConicGradient;
    return .{ .color = ink[0..3].*, .alpha = ink[3], .turn = if (angle) |a| try parseTurn(a) else null };
}
pub noinline fn parse(raw: []const u8) Fault!Gradient {
    const clean = trim(raw);
    if (!candidate(clean) or clean.len > 2048 or clean[clean.len - 1] != ')') return error.UnsupportedConicGradient;
    const is_linear = std.ascii.startsWithIgnoreCase(clean, "linear-gradient(");
    const prefix = if (is_linear) "linear-gradient(to top," else "conic-gradient(";
    var rest = trim(clean[prefix.len .. clean.len - 1]);
    var gradient: Gradient = .{};
    var item = (try split(&rest)) orelse return error.UnsupportedConicGradient;
    if (is_linear) gradient.axis = .toward_top;
    if (!is_linear and try header(item, &gradient)) item = (try split(&rest)) orelse return error.UnsupportedConicGradient;
    var locations: [4]?f32 = @splat(null);
    while (true) {
        if (gradient.size == gradient.stops.len) return error.UnsupportedConicGradient;
        const s = try stop(item, is_linear);
        gradient.stops[gradient.size].color = s.color;
        gradient.stops[gradient.size].alpha = s.alpha;
        locations[gradient.size] = s.turn;
        gradient.size += 1;
        item = (try split(&rest)) orelse break;
    }
    if (gradient.size < 2) return error.UnsupportedConicGradient;
    if (locations[0] == null) locations[0] = 0;
    if (locations[gradient.size - 1] == null) locations[gradient.size - 1] = 1;
    var last: usize = 0;
    gradient.stops[0].turn = locations[0].?;
    for (1..gradient.size) |i| {
        const right = @max(locations[i] orelse continue, gradient.stops[last].turn);
        const left = gradient.stops[last].turn;
        for (last + 1..i + 1) |j| {
            const frac = @as(f32, @floatFromInt(j - last)) / @as(f32, @floatFromInt(i - last));
            gradient.stops[j].turn = left + (right - left) * frac;
        }
        last = i;
    }
    return gradient;
}
test "conic stop clamping preserves order and resolves missing runs" {
    const implicit = try parse("conic-gradient(at top right, rgb(199,106,21), #087ea4, #2b3491)");
    try std.testing.expectEqual(Center.top_right, implicit.center);
    try std.testing.expectEqual([3]u8{ 8, 126, 164 }, implicit.stops[1].color);
    try std.testing.expectEqual(@as(f32, 0.5), implicit.stops[1].turn);
    const q = try parse("conic-gradient(red 70%,lime 30%,blue)");
    try std.testing.expectEqual(q.stops[0].turn, q.stops[1].turn);
    try std.testing.expectEqual([3]u8{ 255, 0, 0 }, q.pixel(80, 80, 41, 1));
    const edge = try parse("conic-gradient(red 0deg,red 180deg,blue 180deg,blue 360deg)");
    try std.testing.expectEqual([3]u8{ 0, 0, 255 }, edge.pixel(80, 80, 39, 1));
    try std.testing.expectEqual([3]u8{ 255, 0, 0 }, edge.pixel(80, 80, 40, 1));
    try std.testing.expectError(error.UnsupportedConicGradient, parse("conic-gradient(red,rgba(0,0,0,.5))"));
}
