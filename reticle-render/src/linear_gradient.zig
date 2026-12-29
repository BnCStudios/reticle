const std = @import("std");
const layout_mod = @import("layout");
const css_mod = @import("css");
const gradient_stops = @import("gradient_stops.zig");

const max_stops = gradient_stops.max_stops;
const ColorStop = gradient_stops.ColorStop;
const ResolvedStop = gradient_stops.ResolvedStop;
const max_gradient_input_bytes = gradient_stops.max_gradient_input_bytes;
const GradientCall = gradient_stops.GradientCall;
const isIdentChar = gradient_stops.isIdentChar;
const splitTopLevelCommas = gradient_stops.splitTopLevelCommas;
const parseColorStop = gradient_stops.parseColorStop;
const isCssSpace = gradient_stops.isCssSpace;

/// Direction of a CSS `linear-gradient(...)`.
pub const Direction = union(enum) {
    /// CSS angle in radians: `0` = to top, `pi/2` = to right, `pi` = to bottom, `3*pi/2` = to left.
    angle_rad: f32,
    /// Corner keyword (`to top right`, etc.), resolved against box aspect ratio per CSS Images 3 §3.2.1.
    to_corner: Corner,

    pub const Corner = enum {
        top_right,
        bottom_right,
        bottom_left,
        top_left,
    };

    /// Computes unit direction vector `(dx, dy)` in screen coordinates (`+x` right, `+y` down)
    /// and total gradient line length `L` across a box of size `w x h`.
    pub fn resolveAxis(self: Direction, w: f32, h: f32) struct { dx: f32, dy: f32, length: f32 } {
        var dx: f32 = 0.0;
        var dy: f32 = 1.0;
        switch (self) {
            .angle_rad => |a| {
                // Like Chrome, along the sides exactly: the sine of pi as an f32
                // is not zero, and would tilt a hard stop.
                if (wholeQuarters(a)) |quarters| {
                    dx = ([4]f32{ 0.0, 1.0, 0.0, -1.0 })[quarters];
                    dy = ([4]f32{ -1.0, 0.0, 1.0, 0.0 })[quarters];
                } else {
                    dx = @sin(a);
                    dy = -@cos(a);
                }
            },
            .to_corner => |c| {
                const hyp = @sqrt(w * w + h * h);
                if (hyp > 1e-6) {
                    const ux = h / hyp;
                    const uy = w / hyp;
                    switch (c) {
                        .top_right => {
                            dx = ux;
                            dy = -uy;
                        },
                        .bottom_right => {
                            dx = ux;
                            dy = uy;
                        },
                        .bottom_left => {
                            dx = -ux;
                            dy = uy;
                        },
                        .top_left => {
                            dx = -ux;
                            dy = -uy;
                        },
                    }
                }
            },
        }
        const length = @abs(w * dx) + @abs(h * dy);
        return .{ .dx = dx, .dy = dy, .length = length };
    }
};

/// The quarter turns, without whole turns, when `a` is the nearest f32 to them.
/// Beyond 1024 turns an f32 is too coarse for that to mean something, but the
/// parser takes whole turns off other units than radians before.
fn wholeQuarters(a: f32) ?u2 {
    if (!(@abs(a) <= radians(1024, 1))) return null;
    const quarters: i32 = @intFromFloat(@round(@as(f64, a) / (std.math.pi / 2.0)));
    return if (a == radians(@floatFromInt(quarters), 4)) @intCast(@mod(quarters, 4)) else null;
}

/// `v` as an angle of which `turn` make a turn.
fn radians(v: f32, turn: f64) f32 {
    return @floatCast(@as(f64, v) / turn * (2.0 * std.math.pi));
}

/// Parsed, bounded CSS `linear-gradient(...)` or `repeating-linear-gradient(...)`.
pub const LinearGradient = struct {
    direction: Direction = .{ .angle_rad = std.math.pi },
    repeating: bool = false,
    stops: [max_stops]ColorStop = undefined,
    stop_count: u8 = 0,

    /// Resolves stop positions against the gradient line length `line_len`.
    pub fn resolveStops(self: *const LinearGradient, line_len: f32, out: *[max_stops]ResolvedStop) usize {
        return gradient_stops.resolve(self.stops[0..@min(self.stop_count, max_stops)], line_len, out);
    }
};

/// Extracts and parses the first valid `linear-gradient(...)` or `repeating-linear-gradient(...)`
/// expression from a CSS `background-image` (or `background`) property value.
pub fn parseLinearGradient(
    raw: []const u8,
    current_color: layout_mod.Color,
    len_ctx: css_mod.LengthContext,
) ?LinearGradient {
    return parseLinearGradientWithScheme(raw, current_color, len_ctx, .light);
}

pub fn parseLinearGradientWithScheme(
    raw: []const u8,
    current_color: layout_mod.Color,
    len_ctx: css_mod.LengthContext,
    scheme: css_mod.ColorScheme,
) ?LinearGradient {
    if (raw.len == 0 or raw.len > max_gradient_input_bytes) return null;
    const found = findGradientCall(raw) orelse return null;
    return parseGradientArgs(found.inner, found.repeating, current_color, len_ctx, scheme);
}

fn findGradientCall(raw: []const u8) ?GradientCall {
    var i: usize = 0;
    while (i < raw.len) : (i += 1) {
        const rest = raw[i..];
        var repeating = false;
        var prefix_len: usize = 0;
        if (std.ascii.startsWithIgnoreCase(rest, "repeating-linear-gradient(")) {
            repeating = true;
            prefix_len = "repeating-linear-gradient(".len;
        } else if (std.ascii.startsWithIgnoreCase(rest, "linear-gradient(")) {
            // Ensure not preceded by an identifier char (e.g. `foo-linear-gradient(`).
            if (i > 0 and isIdentChar(raw[i - 1])) continue;
            repeating = false;
            prefix_len = "linear-gradient(".len;
        } else {
            continue;
        }

        // Find matching closing ')'.
        var depth: usize = 1;
        var j = i + prefix_len;
        while (j < raw.len) : (j += 1) {
            if (raw[j] == '(') {
                depth += 1;
            } else if (raw[j] == ')') {
                depth -= 1;
                if (depth == 0) {
                    return .{
                        .repeating = repeating,
                        .inner = raw[i + prefix_len .. j],
                    };
                }
            }
        }
        return null;
    }
    return null;
}

pub fn parseGradientArgs(
    inner: []const u8,
    repeating: bool,
    current_color: layout_mod.Color,
    len_ctx: css_mod.LengthContext,
    scheme: css_mod.ColorScheme,
) ?LinearGradient {
    var parts: [max_stops + 2][]const u8 = undefined;
    const part_count = splitTopLevelCommas(inner, &parts) orelse return null;
    if (part_count < 2) return null;

    var grad: LinearGradient = .{
        .direction = .{ .angle_rad = std.math.pi }, // CSS default: `to bottom` (180deg)
        .repeating = repeating,
    };

    var stop_start: usize = 0;
    if (parseDirection(parts[0])) |dir| {
        grad.direction = dir;
        stop_start = 1;
    }

    if (part_count - stop_start < 2) return null;

    var i = stop_start;
    while (i < part_count) : (i += 1) {
        const parsed = parseColorStop(parts[i], current_color, len_ctx, scheme) orelse return null;
        if (grad.stop_count >= max_stops) return null;
        grad.stops[grad.stop_count] = .{ .color = parsed.color, .pos = parsed.pos1 };
        grad.stop_count += 1;
        if (parsed.pos2) |p2| {
            if (grad.stop_count >= max_stops) return null;
            grad.stops[grad.stop_count] = .{ .color = parsed.color, .pos = p2 };
            grad.stop_count += 1;
        }
    }

    if (grad.stop_count < 2) return null;
    return grad;
}

fn parseDirection(raw: []const u8) ?Direction {
    const s = css_mod.parser.trimCss(raw);
    if (s.len == 0) return null;

    // `to <side-or-corner>`
    if (std.ascii.startsWithIgnoreCase(s, "to")) {
        if (s.len > 2 and isCssSpace(s[2])) {
            const rest = css_mod.parser.trimCss(s[2..]);
            var it = std.mem.tokenizeAny(u8, rest, " \t\n\r\x0c");
            const k1 = it.next() orelse return null;
            const k2 = it.next();
            if (it.next() != null) return null;

            var horiz: i8 = 0; // -1 left, +1 right
            var vert: i8 = 0; // -1 top, +1 bottom

            if (!applySideKeyword(k1, &horiz, &vert)) return null;
            if (k2) |kw2| {
                if (!applySideKeyword(kw2, &horiz, &vert)) return null;
            }

            if (horiz == 0 and vert == -1) return .{ .angle_rad = 0.0 };
            if (horiz == 1 and vert == 0) return .{ .angle_rad = std.math.pi * 0.5 };
            if (horiz == 0 and vert == 1) return .{ .angle_rad = std.math.pi };
            if (horiz == -1 and vert == 0) return .{ .angle_rad = std.math.pi * 1.5 };
            if (horiz == 1 and vert == -1) return .{ .to_corner = .top_right };
            if (horiz == 1 and vert == 1) return .{ .to_corner = .bottom_right };
            if (horiz == -1 and vert == 1) return .{ .to_corner = .bottom_left };
            if (horiz == -1 and vert == -1) return .{ .to_corner = .top_left };
            return null;
        }
    }

    // Angle (`deg`, `rad`, `grad`, `turn`, or bare `0`).
    if (parseAngleRad(s)) |rad| {
        return .{ .angle_rad = rad };
    }
    return null;
}

fn applySideKeyword(kw: []const u8, horiz: *i8, vert: *i8) bool {
    if (std.ascii.eqlIgnoreCase(kw, "top")) {
        if (vert.* != 0) return false;
        vert.* = -1;
        return true;
    }
    if (std.ascii.eqlIgnoreCase(kw, "bottom")) {
        if (vert.* != 0) return false;
        vert.* = 1;
        return true;
    }
    if (std.ascii.eqlIgnoreCase(kw, "left")) {
        if (horiz.* != 0) return false;
        horiz.* = -1;
        return true;
    }
    if (std.ascii.eqlIgnoreCase(kw, "right")) {
        if (horiz.* != 0) return false;
        horiz.* = 1;
        return true;
    }
    return false;
}

fn parseAngleRad(s: []const u8) ?f32 {
    if (std.mem.eql(u8, s, "0")) return 0.0;
    if (s.len > 3 and std.ascii.endsWithIgnoreCase(s, "deg")) {
        const v = std.fmt.parseFloat(f32, s[0 .. s.len - 3]) catch return null;
        return withinTurn(v, 360);
    }
    if (s.len > 4 and std.ascii.endsWithIgnoreCase(s, "grad")) {
        const v = std.fmt.parseFloat(f32, s[0 .. s.len - 4]) catch return null;
        return withinTurn(v, 400);
    }
    if (s.len > 4 and std.ascii.endsWithIgnoreCase(s, "turn")) {
        const v = std.fmt.parseFloat(f32, s[0 .. s.len - 4]) catch return null;
        return withinTurn(v, 1);
    }
    if (s.len > 3 and std.ascii.endsWithIgnoreCase(s, "rad")) {
        const v = std.fmt.parseFloat(f32, s[0 .. s.len - 3]) catch return null;
        return if (std.math.isFinite(v)) v else null;
    }
    return null;
}

/// Radians, without whole turns. The remainder is exact.
fn withinTurn(v: f32, turn: f32) ?f32 {
    return if (std.math.isFinite(v)) radians(@rem(v, turn), turn) else null;
}
