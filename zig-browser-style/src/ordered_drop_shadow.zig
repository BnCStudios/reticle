//! A narrow, post-substitution proof of an authored CSS drop-shadow chain.
//! No paint is authorized here. A consumer needs a real filter stack
//! context, an attached exact premultiplied input surface and clip, and
//! the correct device kernel. A stage consumes the entire prior result.
const std = @import("std");
const space = " \t\r\n\x0c";
pub const Unsupported = error{UnsupportedFilterChain};
pub const Layer = struct {
    dx_px: i16,
    dy_px: i16,
    sigma_px: u16,
    alpha_millionths: u32,
};
pub const Chain = struct {
    layers: [4]Layer = @splat(.{ .dx_px = 0, .dy_px = 0, .sigma_px = 0, .alpha_millionths = 0 }),
    len: usize = 0,

    pub fn order(self: *const Chain) []const Layer {
        return self.layers[0..self.len];
    }

    /// Slot zero is the source graphic. Stage i consumes slot i; output
    /// slot i+1 retains the complete composited result, including its ink.
    pub fn wire(self: *const Chain, index: usize) Unsupported![2]usize {
        if (index >= self.len) return error.UnsupportedFilterChain;
        return .{ index, index + 1 };
    }
};

fn clean(value: []const u8) []const u8 {
    return std.mem.trim(u8, value, space);
}
fn length(raw: []const u8) Unsupported!i16 {
    if (std.mem.eql(u8, raw, "0")) return 0;
    if (!std.mem.endsWith(u8, raw, "px") or raw.len < 3) return error.UnsupportedFilterChain;
    const t = raw[0 .. raw.len - 2];
    const digits = if (t[0] == '-' or t[0] == '+') t[1..] else t;
    if (digits.len == 0 or digits.len > 3) return error.UnsupportedFilterChain;
    for (digits) |d| if (!std.ascii.isDigit(d)) return error.UnsupportedFilterChain;
    const n = std.fmt.parseInt(i16, t, 10) catch return error.UnsupportedFilterChain;
    if (@abs(n) > 128) return error.UnsupportedFilterChain;
    return n;
}
fn alpha(raw: []const u8) Unsupported!u32 {
    var parts = std.mem.splitScalar(u8, raw, '.');
    const whole = parts.next() orelse return error.UnsupportedFilterChain;
    if (whole.len > 1 or (whole.len == 1 and whole[0] != '0' and whole[0] != '1'))
        return error.UnsupportedFilterChain;
    const sub = parts.next() orelse "";
    if (parts.next() != null or sub.len > 6 or (sub.len == 0 and whole.len == 0))
        return error.UnsupportedFilterChain;
    var value: u32 = 0;
    var scale: u32 = 100000;
    for (sub) |c| {
        if (!std.ascii.isDigit(c)) return error.UnsupportedFilterChain;
        value += (c - '0') * scale;
        scale /= 10;
    }
    if (std.mem.eql(u8, whole, "1")) value += 1000000;
    if (value == 0 or value > 1000000) return error.UnsupportedFilterChain;
    return value;
}

fn shape(raw: []const u8) Unsupported!Layer {
    var args = std.mem.tokenizeAny(u8, raw, space);
    const dx = try length(args.next() orelse return error.UnsupportedFilterChain);
    const dy = try length(args.next() orelse return error.UnsupportedFilterChain);
    const sigma = try length(args.next() orelse return error.UnsupportedFilterChain);
    if (sigma < 0 or sigma > 64) return error.UnsupportedFilterChain;
    const after = clean(args.rest());
    if (!std.mem.startsWith(u8, after, "rgba(") or !std.mem.endsWith(u8, after, ")"))
        return error.UnsupportedFilterChain;
    var channels = std.mem.splitScalar(u8, after[5 .. after.len - 1], ',');
    for (0..3) |_| {
        if (!std.mem.eql(u8, clean(channels.next() orelse return error.UnsupportedFilterChain), "0"))
            return error.UnsupportedFilterChain;
    }
    const a = try alpha(clean(channels.next() orelse return error.UnsupportedFilterChain));
    if (channels.next() != null) return error.UnsupportedFilterChain;
    return .{ .dx_px = dx, .dy_px = dy, .sigma_px = @intCast(sigma), .alpha_millionths = a };
}

pub fn parse(raw: []const u8) Unsupported!Chain {
    if (raw.len > 512) return error.UnsupportedFilterChain;
    const open = "drop-shadow(";
    var out: Chain = .{};
    var rest = clean(raw);
    while (rest.len != 0) {
        if (out.len == out.layers.len or !std.mem.startsWith(u8, rest, open))
            return error.UnsupportedFilterChain;
        var depth: u8 = 1;
        var i: usize = open.len;
        while (i < rest.len) : (i += 1) switch (rest[i]) {
            '(' => {
                if (depth != 1) return error.UnsupportedFilterChain;
                depth += 1;
            },
            ')' => {
                depth -= 1;
                if (depth == 0) break;
            },
            else => {},
        };
        if (depth != 0 or i == rest.len) return error.UnsupportedFilterChain;
        out.layers[out.len] = try shape(rest[open.len..i]);
        out.len += 1;
        rest = clean(rest[i + 1 ..]);
    }
    if (out.len == 0) return error.UnsupportedFilterChain;
    return out;
}
