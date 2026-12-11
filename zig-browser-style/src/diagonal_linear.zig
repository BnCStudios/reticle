//! Opaque legacy-sRGB linear gradients at signed 45-degree diagonals.
const std = @import("std");
const color = @import("color_cssom.zig");
const Error = error{UnsupportedDiagonalLinear};
const ws = " \t\r\n\x0c";
const prefix = "linear-gradient(";
// Bound storage independently of dither and positioning semantics.
pub const max_pixels = 400_000;

fn tilePhase(p: u32) u32 {
    // Software raster tiles have a 254-pixel interior and the first border
    // pixel retains phase 0. The next overlap belongs to the previous tile.
    return if (p == 0) 0 else (p - 1) % 254 + 1;
}
const Stop = struct { px: f64, rgb: [3]f64 };
pub const Gradient = struct {
    stops: [8]Stop = @splat(.{ .px = 0, .rgb = @splat(0) }),
    len: u8 = 0,
    right: bool,
    down: bool,

    pub fn pixel(self: Gradient, w: u32, h: u32, x: u32, y: u32, dx: u32, dy: u32) [3]u8 {
        const sx: f64 = @floatFromInt(if (self.right) x else w - 1 - x);
        const sy: f64 = @floatFromInt(if (self.down) y else h - 1 - y);
        const along = (sx + sy + 1) * @sqrt(@as(f64, 0.5));
        var a = self.stops[0];
        var b = a;
        if (along >= a.px) {
            for (self.stops[1..self.len]) |stop| {
                if (along < stop.px) {
                    b = stop;
                    break;
                }
                a = stop;
                b = stop;
            }
        }
        const t = if (b.px == a.px) 0 else (along - a.px) / (b.px - a.px);
        const tx = tilePhase(dx);
        const ty = tilePhase(dy);
        const z = ty ^ tx;
        const m = ((z & 1) << 5) | ((tx & 1) << 4) | ((z & 2) << 2) |
            ((tx & 2) << 1) | ((z & 4) >> 1) | ((tx & 4) >> 2);
        const phase = (@as(f64, @floatFromInt(m)) * 2 - 63) / 128;
        var out: [3]u8 = undefined;
        for (&out, a.rgb, b.rgb) |*c, lo, hi|
            c.* = @intFromFloat(@max(0, @min(255, @floor((lo + (hi - lo) * t) * 255 + phase + 0.5))));
        return out;
    }
};

fn trim(raw: []const u8) []const u8 {
    return std.mem.trim(u8, raw, ws);
}
fn decimal(raw: []const u8, unit: []const u8) ?f64 {
    if (!std.ascii.endsWithIgnoreCase(raw, unit) or raw.len <= unit.len) return null;
    const digits = raw[0 .. raw.len - unit.len];
    if (digits.len > 16) return null;
    for (digits, 0..) |c, i| if (!std.ascii.isDigit(c) and c != '.' and !(i == 0 and (c == '-' or c == '+'))) return null;
    const n = std.fmt.parseFloat(f64, digits) catch return null;
    return if (std.math.isFinite(n) and @abs(n) <= 4096) n else null;
}
fn angle(raw: []const u8) ?u16 {
    const a = decimal(raw, "deg") orelse return null;
    const canonical = @mod(a, 360);
    if (canonical == 45 or canonical == 135 or canonical == 225 or canonical == 315)
        return @intFromFloat(canonical);
    return null;
}

fn next(raw: *[]const u8) Error!?[]const u8 {
    const s = trim(raw.*);
    if (s.len == 0) return null;
    var depth: u8 = 0;
    for (s, 0..) |c, i| switch (c) {
        '(' => {
            if (depth == 8) return error.UnsupportedDiagonalLinear;
            depth += 1;
        },
        ')' => {
            if (depth == 0) return error.UnsupportedDiagonalLinear;
            depth -= 1;
        },
        ',' => if (depth == 0) {
            const item = trim(s[0..i]);
            if (item.len == 0 or trim(s[i + 1 ..]).len == 0) return error.UnsupportedDiagonalLinear;
            raw.* = s[i + 1 ..];
            return item;
        },
        '\'', '"', '\\', '/', '{', '}', '[', ']' => return error.UnsupportedDiagonalLinear,
        else => {},
    };
    if (depth != 0) return error.UnsupportedDiagonalLinear;
    raw.* = "";
    return s;
}

pub fn candidate(raw: []const u8) bool {
    const s = trim(raw);
    if (!std.ascii.startsWithIgnoreCase(s, prefix) or !std.mem.endsWith(u8, s, ")")) return false;
    var args = s[prefix.len .. s.len - 1];
    const head = (next(&args) catch return false) orelse return false;
    return angle(head) != null;
}
fn legacy(raw: []const u8) ?[3]f64 {
    if (raw.len == 0) return null;
    for ([_][]const u8{ "rgb(", "rgba(", "hsl(", "hsla(" }) |p| {
        if (!std.ascii.startsWithIgnoreCase(raw, p)) continue;
        if (std.mem.indexOfScalar(u8, raw, ',') == null) return null;
        const c = color.paintSdrUnquantized(raw, .{}) orelse return null;
        return if (c[3] == 1) c[0..3].* else null;
    }
    if (raw[0] != '#') for (raw) |b| {
        if (!std.ascii.isAlphabetic(b)) return null;
    };
    const c = color.paintSdrUnquantized(raw, .{}) orelse return null;
    return if (c[3] == 1) c[0..3].* else null;
}
pub fn parse(raw: []const u8) Error!Gradient {
    const s = trim(raw);
    if (s.len > 4096 or !candidate(s)) return error.UnsupportedDiagonalLinear;
    var args = s[prefix.len .. s.len - 1];
    const a = angle((try next(&args)).?) orelse unreachable;
    var out = Gradient{ .right = a < 180, .down = a > 90 and a < 270 };
    while (try next(&args)) |stop| {
        if (out.len == out.stops.len) return error.UnsupportedDiagonalLinear;
        const sep = std.mem.lastIndexOfAny(u8, stop, ws) orelse return error.UnsupportedDiagonalLinear;
        const px = decimal(trim(stop[sep..]), "px") orelse return error.UnsupportedDiagonalLinear;
        const rgb = legacy(trim(stop[0..sep])) orelse return error.UnsupportedDiagonalLinear;
        out.stops[out.len] = .{ .px = if (out.len == 0) px else @max(out.stops[out.len - 1].px, px), .rgb = rgb };
        out.len += 1;
    }
    if (out.len < 2) return error.UnsupportedDiagonalLinear;
    return out;
}

test "diagonal signs, clamped stops and legacy-only scope" {
    const g = try parse("linear-gradient(-45.00deg, #000 -10px, hsla(0, 0%, 92%, 1) 10px, #fff 9.5px)");
    try std.testing.expect(!g.right and !g.down);
    try std.testing.expectEqual(@as(f64, 10), g.stops[2].px);
    try std.testing.expectError(error.UnsupportedDiagonalLinear, parse("linear-gradient(45deg, rgb(1 2 3) 0px, #fff 10px)"));
    try std.testing.expectError(error.UnsupportedDiagonalLinear, parse("linear-gradient(45deg, rgba(1,2,3,.5) 0px, #fff 10px)"));
    try std.testing.expectError(error.UnsupportedDiagonalLinear, parse("linear-gradient(45deg, red 0px, blue 50%)"));
}
