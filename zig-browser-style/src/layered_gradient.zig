//! Bounded legacy-sRGB three-layer background paint. Semantic sizes and colors
//! are copied before CSS variable scratch is released. No URL or external raster.
const std = @import("std");
const color = @import("color_cssom.zig");

pub const Error = error{UnsupportedLayeredGradient};
pub const Axis = enum { x, y };
pub const Stripe = struct { axis: Axis, ink: [4]u8, edge: u16 };
pub const Base = struct { axis: Axis, first: [3]u8, last: [3]u8, end_pct: u16 };
pub const Tile = struct { width: u16, height: u16 };
pub const Gradients = struct { stripes: [2]Stripe, base: Base };
pub const Resolved = struct {
    layers: Gradients,
    tiles: [2]Tile,
    anchor_x_end: bool,
    anchor_y_end: bool,

    fn dither(x: u32, y: u32) f64 {
        // Standard ordered 8×8 Bayer threshold, aligned to device space.
        const z = y ^ x;
        const m = ((z & 1) << 5) | ((x & 1) << 4) | ((z & 2) << 2) |
            ((x & 2) << 1) | ((z & 4) >> 1) | ((x & 4) >> 2);
        return (@as(f64, @floatFromInt(m)) * 2 - 63) / 128;
    }

    pub fn pixel(self: Resolved, w: u32, h: u32, x: u32, y: u32, device_x: u32, device_y: u32) [3]u8 {
        const base = self.layers.base;
        const extent = if (base.axis == .x) w else h;
        const along = if (base.axis == .x) x else y;
        const p = @min(1, (@as(f64, @floatFromInt(along)) + 0.5) * 100 /
            (@as(f64, @floatFromInt(extent)) * @as(f64, @floatFromInt(base.end_pct))));
        const phase = dither(device_x, device_y);
        var out: [3]u8 = undefined;
        for (&out, base.first, base.last) |*component, first, last| {
            const a: f64 = @floatFromInt(first);
            const b: f64 = @floatFromInt(last);
            component.* = @intFromFloat(@max(0, @min(255, @floor(a + (b - a) * p + phase + 0.5))));
        }
        for ([_]usize{ 1, 0 }) |i| {
            const stripe = self.layers.stripes[i];
            const tile = self.tiles[i];
            const repeat: u16 = if (stripe.axis == .x) tile.width else tile.height;
            const coord: i64 = if (stripe.axis == .x) x else y;
            const edge: i64 = if (stripe.axis == .x) w else h;
            const anchor_end = if (stripe.axis == .x) self.anchor_x_end else self.anchor_y_end;
            const offset = if (anchor_end) edge - repeat else 0;
            if (@mod(coord - offset, repeat) >= stripe.edge) continue;
            // Quantize each source-over stage, preserving overlaps/order.
            const alpha: u32 = stripe.ink[3];
            for (&out, stripe.ink[0..3]) |*dst, ink| {
                const top = (@as(u32, ink) * alpha + 127) / 255;
                dst.* = @intCast(@min(255, top + (@as(u32, dst.*) * (255 - alpha) + 127) / 255));
            }
        }
        return out;
    }
};

const ws = " \t\r\n\x0c";
fn trim(s: []const u8) []const u8 {
    return std.mem.trim(u8, s, ws);
}
fn eq(a: []const u8, b: []const u8) bool {
    return std.ascii.eqlIgnoreCase(a, b);
}

// In this grammar quotes, escapes, enclosed brackets and comments are
// explicitly unsupported; commas in function arguments are not top-level.
fn next(s: *[]const u8) Error!?[]const u8 {
    const raw = trim(s.*);
    if (raw.len == 0) return null;
    var depth: u8 = 0;
    for (raw, 0..) |ch, i| switch (ch) {
        '(' => {
            if (depth == 8) return error.UnsupportedLayeredGradient;
            depth += 1;
        },
        ')' => {
            if (depth == 0) return error.UnsupportedLayeredGradient;
            depth -= 1;
        },
        ',' => if (depth == 0) {
            const item = trim(raw[0..i]);
            if (item.len == 0 or trim(raw[i + 1 ..]).len == 0) return error.UnsupportedLayeredGradient;
            s.* = raw[i + 1 ..];
            return item;
        },
        '\'', '"', '\\', '/', '{', '}', '[', ']' => return error.UnsupportedLayeredGradient,
        else => {},
    };
    if (depth != 0) return error.UnsupportedLayeredGradient;
    s.* = "";
    return raw;
}
fn mandatory(s: *[]const u8) Error![]const u8 {
    return (try next(s)) orelse error.UnsupportedLayeredGradient;
}
fn args(raw: []const u8) Error![]const u8 {
    const prefix = "linear-gradient(";
    if (!std.ascii.startsWithIgnoreCase(raw, prefix) or !std.mem.endsWith(u8, raw, ")"))
        return error.UnsupportedLayeredGradient;
    return raw[prefix.len .. raw.len - 1];
}
fn axis(raw: []const u8) ?Axis {
    if (eq(raw, "to right")) return .x;
    if (eq(raw, "to bottom")) return .y;
    return null;
}
fn positive(raw: []const u8, suffix: []const u8, max: u16) Error!u16 {
    if (raw.len <= suffix.len or !std.ascii.endsWithIgnoreCase(raw, suffix)) return error.UnsupportedLayeredGradient;
    const digits = raw[0 .. raw.len - suffix.len];
    if (digits.len > 4) return error.UnsupportedLayeredGradient;
    for (digits) |ch| if (!std.ascii.isDigit(ch)) return error.UnsupportedLayeredGradient;
    const n = std.fmt.parseInt(u16, digits, 10) catch return error.UnsupportedLayeredGradient;
    if (n == 0 or n > max) return error.UnsupportedLayeredGradient;
    return n;
}
fn separated(raw: []const u8) Error!struct { []const u8, []const u8 } {
    const sep = std.mem.lastIndexOfAny(u8, raw, ws) orelse return error.UnsupportedLayeredGradient;
    return .{ trim(raw[0..sep]), trim(raw[sep..]) };
}
fn rgba(raw: []const u8) Error![4]u8 {
    // Legacy sRGB sources only: these interpolate in legacy sRGB rather
    // than default modern Oklab/color-profile paths.
    if (raw.len == 0) return error.UnsupportedLayeredGradient;
    if (std.ascii.startsWithIgnoreCase(raw, "rgb(") or std.ascii.startsWithIgnoreCase(raw, "rgba(")) {
        if (std.mem.indexOfScalar(u8, raw, ',') == null) return error.UnsupportedLayeredGradient;
    } else if (raw[0] != '#') {
        for (raw) |byte| if (!std.ascii.isAlphabetic(byte)) return error.UnsupportedLayeredGradient;
    }
    return color.paintSolidBackground(raw, .{}) orelse error.UnsupportedLayeredGradient;
}
fn parseStripe(raw: []const u8) Error!Stripe {
    var tokens = try args(raw);
    const dir = axis(try mandatory(&tokens)) orelse return error.UnsupportedLayeredGradient;
    const a = try separated(try mandatory(&tokens));
    const b = try separated(try mandatory(&tokens));
    if (try next(&tokens) != null) return error.UnsupportedLayeredGradient;
    const edge = try positive(a[1], "px", 64);
    const ink = try rgba(a[0]);
    if (!eq(b[0], "transparent") or edge != try positive(b[1], "px", 64) or ink[3] == 0)
        return error.UnsupportedLayeredGradient;
    return .{ .axis = dir, .ink = ink, .edge = edge };
}
fn parseBase(raw: []const u8) Error!Base {
    var tokens = try args(raw);
    var start = try mandatory(&tokens);
    const dir = axis(start) orelse .y;
    if (axis(start) != null) start = try mandatory(&tokens);
    const last = try separated(try mandatory(&tokens));
    if (try next(&tokens) != null) return error.UnsupportedLayeredGradient;
    const a = try rgba(start);
    const b = try rgba(last[0]);
    if (a[3] != 255 or b[3] != 255) return error.UnsupportedLayeredGradient;
    return .{ .axis = dir, .first = a[0..3].*, .last = b[0..3].*, .end_pct = try positive(last[1], "%", 400) };
}
pub fn candidate(raw: []const u8) bool {
    var text = raw;
    for (0..3) |_| {
        const token = (next(&text) catch return false) orelse return false;
        if (!std.ascii.startsWithIgnoreCase(token, "linear-gradient(")) return false;
    }
    return text.len == 0;
}
pub fn parse(raw: []const u8) Error!Gradients {
    var text = raw;
    const a = try parseStripe(try mandatory(&text));
    const b = try parseStripe(try mandatory(&text));
    const base = try parseBase(try mandatory(&text));
    if (try next(&text) != null) return error.UnsupportedLayeredGradient;
    return .{ .stripes = .{ a, b }, .base = base };
}
pub fn sizes(raw: []const u8) Error![2]Tile {
    var text = raw;
    var out: [2]Tile = undefined;
    for (&out) |*t| {
        const pair = try separated(try mandatory(&text));
        t.* = .{ .width = try positive(pair[0], "px", 512), .height = try positive(pair[1], "px", 512) };
    }
    const pair = try separated(try mandatory(&text));
    if (!eq(pair[0], "100%") or !eq(pair[1], "100%") or try next(&text) != null) return error.UnsupportedLayeredGradient;
    return out;
}
pub fn anchor(raw: ?[]const u8) Error!struct { bool, bool } {
    if (raw == null) return .{ false, false };
    const xy = try separated(trim(raw.?));
    if (!eq(xy[0], "left") and !eq(xy[0], "right") and !eq(xy[0], "0%") and !eq(xy[0], "100%")) return error.UnsupportedLayeredGradient;
    if (!eq(xy[1], "top") and !eq(xy[1], "bottom") and !eq(xy[1], "0%") and !eq(xy[1], "100%")) return error.UnsupportedLayeredGradient;
    return .{ eq(xy[0], "right") or eq(xy[0], "100%"), eq(xy[1], "bottom") or eq(xy[1], "100%") };
}
