//! Relative colours, `rgb(from red r g b / 50%)`, as the absolute ones that they stand for.

const std = @import("std");
const calc = @import("specified/calc.zig");
const color_space = @import("color_space.zig");
const component = @import("specified/component.zig");

const Allocator = std.mem.Allocator;
const Component = component.Component;

/// A channel by the name that calculations have for it.
const Channel = struct { name: []const u8, value: f64 };

/// The same function without `from`, or null when it is not valid.
pub fn absolute(a: Allocator, function: Component, origin: color_space.RgbaF) Allocator.Error!?[]const u8 {
    var rest = function.children[2..];
    var out: std.ArrayList(u8) = .empty;
    try out.print(a, "{s}(", .{function.text});
    var space: []const u8 = function.text;
    if (std.mem.eql(u8, space, "color")) {
        if (rest.len == 0 or rest[0].kind != .ident) return null;
        space = try std.ascii.allocLowerString(a, rest[0].text);
        try out.print(a, "{s} ", .{space});
        rest = rest[1..];
    }
    const known = channelsOf(space, origin) orelse return null;
    const channels = known ++ .{Channel{ .name = "alpha", .value = origin.a }};
    if (rest.len != 3 and (rest.len != 5 or rest[3].kind != .slash)) return null;
    for (rest[0..3]) |item| {
        try write(a, &out, item, &channels) orelse return null;
        try out.append(a, ' ');
    }
    try out.append(a, '/');
    if (rest.len == 5) {
        try write(a, &out, rest[4], &channels) orelse return null;
    } else try out.print(a, "{d}", .{origin.a});
    try out.append(a, ')');
    return out.items;
}

fn write(a: Allocator, out: *std.ArrayList(u8), item: Component, channels: []const Channel) Allocator.Error!?void {
    const value = try withNumbers(a, item, channels);
    if (!calc.isMath(value)) return switch (value.kind) {
        .number, .percentage, .dimension => try out.print(a, "{d}{s}", .{ value.number, if (value.kind == .percentage) "%" else value.text }),
        .ident => if (value.is("none")) try out.appendSlice(a, "none") else null,
        else => null,
    };
    const result = try calc.compute(a, value, false, .{}) orelse return null;
    return switch (result) {
        .value => |v| try out.print(a, "{d}{s}", .{ if (std.math.isNan(v.number)) 0 else std.math.clamp(v.number, -1e9, 1e9), v.unit }),
        .text => null,
    };
}

fn withNumbers(a: Allocator, item: Component, channels: []const Channel) Allocator.Error!Component {
    if (item.kind == .ident) for (channels) |channel| {
        if (item.is(channel.name)) return .{ .kind = .number, .number = channel.value, .space_before = item.space_before, .space_after = item.space_after, .source = item.source };
    };
    if (item.children.len == 0) return item;
    const children = try a.alloc(Component, item.children.len);
    for (children, item.children) |*to, from| to.* = try withNumbers(a, from, channels);
    var out = item;
    out.children = children;
    return out;
}

/// The channels of a colour in the space of a function or of `color()`.
fn channelsOf(space: []const u8, c: color_space.RgbaF) ?[3]Channel {
    const eql = std.mem.eql;
    if (eql(u8, space, "rgb") or eql(u8, space, "rgba")) return named("rgb", .{ c.r * 255, c.g * 255, c.b * 255 });
    if (eql(u8, space, "hsl") or eql(u8, space, "hsla")) {
        const hsl = color_space.srgbToHsl(c.r, c.g, c.b);
        return named("hsl", .{ hsl[0], hsl[1] * 100, hsl[2] * 100 });
    }
    if (eql(u8, space, "hwb")) {
        const hwb = color_space.srgbToHwb(c.r, c.g, c.b);
        return named("hwb", .{ hwb[0], hwb[1] * 100, hwb[2] * 100 });
    }
    if (eql(u8, space, "lab")) return named("lab", color_space.srgbToLab(c.r, c.g, c.b));
    if (eql(u8, space, "oklab")) return named("lab", color_space.srgbToOklab(c.r, c.g, c.b));
    if (eql(u8, space, "lch")) return named("lch", polar(color_space.srgbToLab(c.r, c.g, c.b)));
    if (eql(u8, space, "oklch")) return named("lch", polar(color_space.srgbToOklab(c.r, c.g, c.b)));
    const names = if (std.mem.startsWith(u8, space, "xyz")) "xyz" else "rgb";
    return named(names, color_space.fromSrgb(space, .{ c.r, c.g, c.b }) orelse return null);
}

fn named(names: *const [3]u8, values: [3]f64) [3]Channel {
    var out: [3]Channel = undefined;
    for (&out, 0..) |*channel, i| channel.* = .{ .name = names[i .. i + 1], .value = values[i] };
    return out;
}

fn polar(lab: [3]f64) [3]f64 {
    const chroma = std.math.hypot(lab[1], lab[2]);
    // Greys have no hue but for what rounding leaves.
    const hue = if (chroma < 0.0001) 0 else std.math.radiansToDegrees(std.math.atan2(lab[2], lab[1]));
    return .{ lab[0], chroma, color_space.normHue(hue) };
}
