const std = @import("std");
const css_mod = @import("css");
const layout_mod = @import("layout");
const linear_gradient = @import("linear_gradient.zig");
const radial_gradient = @import("radial_gradient.zig");
const gradient_stops = @import("gradient_stops.zig");

const LinearGradient = linear_gradient.LinearGradient;
const RadialGradient = radial_gradient.RadialGradient;
const max_gradient_input_bytes = gradient_stops.max_gradient_input_bytes;
const parseGradientArgs = linear_gradient.parseGradientArgs;
const parseRadialGradientArgs = radial_gradient.parseRadialGradientArgs;
const isIdentChar = gradient_stops.isIdentChar;

/// Unified CSS background gradient (`linear-gradient` or `radial-gradient`).
pub const BackgroundGradient = union(enum) {
    linear: LinearGradient,
    radial: RadialGradient,
};

/// Extracts and parses the first valid `linear-gradient(...)`, `repeating-linear-gradient(...)`,
/// `radial-gradient(...)`, or `repeating-radial-gradient(...)` expression.
pub fn parseBackgroundGradient(
    raw: []const u8,
    current_color: layout_mod.Color,
    len_ctx: css_mod.LengthContext,
) ?BackgroundGradient {
    return parseBackgroundGradientWithScheme(raw, current_color, len_ctx, .light);
}

pub fn parseBackgroundGradientWithScheme(
    raw: []const u8,
    current_color: layout_mod.Color,
    len_ctx: css_mod.LengthContext,
    scheme: css_mod.ColorScheme,
) ?BackgroundGradient {
    if (raw.len == 0 or raw.len > max_gradient_input_bytes) return null;
    const found = findAnyGradientCall(raw) orelse return null;
    return switch (found.kind) {
        .linear => if (parseGradientArgs(found.inner, found.repeating, current_color, len_ctx, scheme)) |lg|
            .{ .linear = lg }
        else
            null,
        .radial => if (parseRadialGradientArgs(found.inner, found.repeating, current_color, len_ctx, scheme)) |rg|
            .{ .radial = rg }
        else
            null,
    };
}

const AnyGradientCall = struct {
    kind: enum { linear, radial },
    repeating: bool,
    inner: []const u8,
};

fn findAnyGradientCall(raw: []const u8) ?AnyGradientCall {
    var i: usize = 0;
    while (i < raw.len) : (i += 1) {
        const rest = raw[i..];
        var kind: @FieldType(AnyGradientCall, "kind") = .linear;
        var repeating = false;
        var prefix_len: usize = 0;

        if (std.ascii.startsWithIgnoreCase(rest, "repeating-linear-gradient(")) {
            if (i > 0 and isIdentChar(raw[i - 1])) continue;
            kind = .linear;
            repeating = true;
            prefix_len = "repeating-linear-gradient(".len;
        } else if (std.ascii.startsWithIgnoreCase(rest, "linear-gradient(")) {
            if (i > 0 and isIdentChar(raw[i - 1])) continue;
            kind = .linear;
            repeating = false;
            prefix_len = "linear-gradient(".len;
        } else if (std.ascii.startsWithIgnoreCase(rest, "repeating-radial-gradient(")) {
            if (i > 0 and isIdentChar(raw[i - 1])) continue;
            kind = .radial;
            repeating = true;
            prefix_len = "repeating-radial-gradient(".len;
        } else if (std.ascii.startsWithIgnoreCase(rest, "radial-gradient(")) {
            if (i > 0 and isIdentChar(raw[i - 1])) continue;
            kind = .radial;
            repeating = false;
            prefix_len = "radial-gradient(".len;
        } else {
            continue;
        }

        var depth: usize = 1;
        var j = i + prefix_len;
        while (j < raw.len) : (j += 1) {
            if (raw[j] == '(') {
                depth += 1;
            } else if (raw[j] == ')') {
                depth -= 1;
                if (depth == 0) {
                    return .{
                        .kind = kind,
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
