//! Colours as specified: the older notations as `rgb()`, the others with their numbers.

const std = @import("std");
const calc = @import("calc.zig");
const color_mod = @import("../color.zig");
const color_space = @import("../color_space.zig");
const component = @import("component.zig");
const named_colors = @import("../named_colors.zig");
const serialize = @import("../serialize.zig");

const Allocator = std.mem.Allocator;
const Error = Allocator.Error;
const Component = component.Component;
const eql = std.mem.eql;

const system_colors = std.StaticStringMapWithEql(void, std.static_string_map.eqlAsciiIgnoreCase).initComptime(.{
    .{"accentcolor"},     .{"accentcolortext"},   .{"activetext"},       .{"activeborder"},        .{"activecaption"},
    .{"appworkspace"},    .{"background"},        .{"buttonborder"},     .{"buttonface"},          .{"buttonhighlight"},
    .{"buttonshadow"},    .{"buttontext"},        .{"canvas"},           .{"canvastext"},          .{"captiontext"},
    .{"field"},           .{"fieldtext"},         .{"graytext"},         .{"highlight"},           .{"highlighttext"},
    .{"inactiveborder"},  .{"inactivecaption"},   .{"infobackground"},   .{"inactivecaptiontext"}, .{"infotext"},
    .{"linktext"},        .{"mark"},              .{"marktext"},         .{"menu"},                .{"menutext"},
    .{"scrollbar"},       .{"selecteditem"},      .{"selecteditemtext"}, .{"threeddarkshadow"},    .{"threedface"},
    .{"threedhighlight"}, .{"threedlightshadow"}, .{"threedshadow"},     .{"visitedtext"},         .{"window"},
    .{"windowframe"},     .{"windowtext"},        .{"-webkit-link"},     .{"-webkit-activelink"},  .{"-webkit-focus-ring-color"},
});

/// Null when `c` is no colour.
pub fn text(a: Allocator, c: Component) Error!?[]const u8 {
    switch (c.kind) {
        .ident => {
            const known = c.is("transparent") or c.is("currentcolor") or
                named_colors.lookupNamedColor(c.text) != null or system_colors.has(c.text);
            return if (known) try std.ascii.allocLowerString(a, c.text) else null;
        },
        .hash => {
            const value = color_mod.parseColor(try std.mem.concat(a, u8, &.{ "#", c.text })) orelse return null;
            return try serialize.colorText(a, value.rgba);
        },
        .function => {
            if (c.children.len > 0 and c.children[0].is("from")) return relativeText(a, c);
            if (isOneOf(c.text, &.{ "rgb", "rgba", "hsl", "hsla", "hwb" })) return olderText(a, c);
            if (scales.get(c.text)) |scale| return labText(a, c, scale);
            if (eql(u8, c.text, "color")) return spaceText(a, c);
            if (eql(u8, c.text, "color-mix")) return mixText(a, c);
            if (eql(u8, c.text, "light-dark") or eql(u8, c.text, "contrast-color")) {
                const args = c.children;
                const count: usize = if (c.text[0] == 'l') 2 else 1;
                if (args.len != count * 2 - 1 or (count == 2 and args[1].kind != .comma)) return null;
                const first = try text(a, args[0]) orelse return null;
                if (count == 1) return try std.fmt.allocPrint(a, "{s}({s})", .{ c.text, first });
                const second = try text(a, args[2]) orelse return null;
                return try std.fmt.allocPrint(a, "{s}({s}, {s})", .{ c.text, first, second });
            }
            return null;
        },
        else => return null,
    }
}

fn isOneOf(name: []const u8, names: []const []const u8) bool {
    for (names) |other| if (eql(u8, name, other)) return true;
    return false;
}

const Channel = struct {
    kind: enum { none, number, percentage, angle },
    value: f64 = 0,
};

fn channelOf(a: Allocator, c: Component) Error!?Channel {
    switch (c.kind) {
        .number => return .{ .kind = .number, .value = c.number },
        .percentage => return .{ .kind = .percentage, .value = c.number },
        .ident => return if (c.is("none")) .{ .kind = .none } else null,
        .dimension, .function => {
            const angle: calc.Type = .{ .angle = 1 };
            const math = if (c.kind == .function) c else Component{ .kind = .function, .text = "calc", .children = &.{c}, .source = "" };
            if (!calc.isMath(math)) return null;
            const result = try calc.parse(a, math, false) orelse return null;
            const number = result.number orelse return null;
            const value = if (std.math.isNan(number)) 0 else number;
            if (std.meta.eql(result.type, angle)) return if (result.has_percentage) null else .{ .kind = .angle, .value = value };
            if (c.kind == .dimension) return null;
            if (std.meta.eql(result.type, calc.Type.number)) return .{ .kind = .number, .value = value };
            if (std.meta.eql(result.type, calc.Type{ .percent = 1 })) return .{ .kind = .percentage, .value = value };
            return null;
        },
        else => return null,
    }
}

const Channels = struct {
    values: [3]Channel,
    alpha: ?Channel,
    /// With commas in between.
    legacy: bool,

    fn hasNone(self: Channels) bool {
        for (self.values) |v| if (v.kind == .none) return true;
        return if (self.alpha) |alpha| alpha.kind == .none else false;
    }

    fn alphaValue(self: Channels) f64 {
        const alpha = self.alpha orelse return 1;
        return std.math.clamp(if (alpha.kind == .percentage) alpha.value / 100 else alpha.value, 0, 1);
    }
};

fn channelsOf(a: Allocator, items: []const Component, may_be_legacy: bool) Error!?Channels {
    const legacy = items.len > 1 and items[1].kind == .comma;
    if (legacy and !may_be_legacy) return null;
    var out: Channels = .{ .values = undefined, .alpha = null, .legacy = legacy };
    if (legacy) {
        if (items.len != 5 and items.len != 7) return null;
        for (items, 0..) |item, i| {
            if (i % 2 == 1) {
                if (item.kind != .comma) return null;
                continue;
            }
            const channel = try channelOf(a, item) orelse return null;
            if (channel.kind == .none) return null;
            if (i < 6) out.values[i / 2] = channel else out.alpha = channel;
        }
    } else {
        if (items.len != 3 and items.len != 5) return null;
        for (items[0..3], &out.values) |item, *value| value.* = try channelOf(a, item) orelse return null;
        if (items.len == 5) {
            if (items[3].kind != .slash) return null;
            out.alpha = try channelOf(a, items[4]) orelse return null;
        }
    }
    if (out.alpha) |alpha| if (alpha.kind == .angle) return null;
    return out;
}

/// `rgb()`, `hsl()` and `hwb()`.
fn olderText(a: Allocator, c: Component) Error!?[]const u8 {
    const channels = try channelsOf(a, c.children, !eql(u8, c.text, "hwb")) orelse return null;
    const v = channels.values;
    var rgb: [3]f64 = undefined;
    if (c.text[0] == 'r') {
        for (v, &rgb) |channel, *to| {
            if (channel.kind == .angle or (channels.legacy and channel.kind != v[0].kind)) return null;
            to.* = std.math.clamp(if (channel.kind == .percentage) channel.value / 100 else channel.value / 255, 0, 1);
        }
        if (channels.hasNone()) {
            var out: std.ArrayList(u8) = .empty;
            try out.appendSlice(a, "color(srgb");
            for (v, rgb) |channel, value| try appendChannel(a, &out, " ", if (channel.kind == .none) null else value);
            if (channels.alpha) |alpha| try appendChannel(a, &out, " / ", if (alpha.kind == .none) null else channels.alphaValue());
            try out.append(a, ')');
            return out.items;
        }
    } else {
        if (v[0].kind == .percentage) return null;
        for (v[1..]) |channel| if (channel.kind == .angle or (channels.legacy and channel.kind != .percentage)) return null;
        if (channels.hasNone()) {
            var out: std.ArrayList(u8) = .empty;
            try out.appendSlice(a, if (c.text[1] == 's') "hsl(" else "hwb(");
            for (v, 0..) |channel, i| {
                if (i > 0) try out.append(a, ' ');
                try out.appendSlice(a, if (channel.kind == .none) "none" else try serialize.numberWith(a, calc.asF32(channel.value), if (i > 0) "%" else ""));
            }
            if (channels.alpha) |alpha| try appendChannel(a, &out, " / ", if (alpha.kind == .none) null else channels.alphaValue());
            try out.append(a, ')');
            return out.items;
        }
        const shares = [2]f64{ std.math.clamp(v[1].value / 100, 0, 1), std.math.clamp(v[2].value / 100, 0, 1) };
        const hue = if (std.math.isFinite(v[0].value)) v[0].value else 0;
        rgb = if (c.text[1] == 's') color_space.hslToSrgb(hue, shares[0], shares[1]) else color_space.hwbToSrgb(hue, shares[0], shares[1]);
    }
    return try serialize.colorText(a, .{ .r = byte(rgb[0]), .g = byte(rgb[1]), .b = byte(rgb[2]), .a = byte(channels.alphaValue()) });
}

fn byte(share: f64) u8 {
    return @intFromFloat(@round(std.math.clamp(share, 0, 1) * 255));
}

fn appendChannel(a: Allocator, out: *std.ArrayList(u8), before: []const u8, value: ?f64) Error!void {
    try out.appendSlice(a, before);
    try out.appendSlice(a, if (value) |v| try serialize.numberWith(a, calc.asF32(v), "") else "none");
}

const Scale = struct {
    lightness: f64,
    /// What 100% of the second value is. The third one's too, unless it is a hue.
    chroma: f64,
    polar: bool,
};

const scales = std.StaticStringMap(Scale).initComptime(.{
    .{ "lab", Scale{ .lightness = 100, .chroma = 125, .polar = false } },
    .{ "lch", Scale{ .lightness = 100, .chroma = 150, .polar = true } },
    .{ "oklab", Scale{ .lightness = 1, .chroma = 0.4, .polar = false } },
    .{ "oklch", Scale{ .lightness = 1, .chroma = 0.4, .polar = true } },
});

fn labText(a: Allocator, c: Component, scale: Scale) Error!?[]const u8 {
    const channels = try channelsOf(a, c.children, false) orelse return null;
    var out: std.ArrayList(u8) = .empty;
    try out.print(a, "{s}(", .{c.text});
    for (channels.values, 0..) |channel, i| {
        const hue = scale.polar and i == 2;
        if (if (hue) channel.kind == .percentage else channel.kind == .angle) return null;
        const full = if (i == 0) scale.lightness else scale.chroma;
        var value = if (channel.kind == .percentage) channel.value / 100 * full else channel.value;
        if (i == 0) value = std.math.clamp(value, 0, full);
        if (scale.polar and i == 1) value = @max(0, value);
        if (hue) value = if (std.math.isFinite(value)) @mod(value, 360) else 0;
        try appendChannel(a, &out, if (i > 0) " " else "", if (channel.kind == .none) null else value);
    }
    try appendAlpha(a, &out, channels);
    try out.append(a, ')');
    return out.items;
}

fn appendAlpha(a: Allocator, out: *std.ArrayList(u8), channels: Channels) Error!void {
    const alpha = channels.alpha orelse return;
    if (alpha.kind == .none) return appendChannel(a, out, " / ", null);
    if (channels.alphaValue() != 1) try appendChannel(a, out, " / ", channels.alphaValue());
}

const spaces = [_][]const u8{ "srgb", "srgb-linear", "display-p3", "display-p3-linear", "a98-rgb", "prophoto-rgb", "rec2020", "xyz", "xyz-d50", "xyz-d65" };

fn spaceText(a: Allocator, c: Component) Error!?[]const u8 {
    if (c.children.len == 0 or !c.children[0].isAny(&spaces)) return null;
    const name = try std.ascii.allocLowerString(a, c.children[0].text);
    const channels = try channelsOf(a, c.children[1..], false) orelse return null;
    var out: std.ArrayList(u8) = .empty;
    try out.print(a, "color({s}", .{if (eql(u8, name, "xyz")) "xyz-d65" else name});
    for (channels.values) |channel| {
        if (channel.kind == .angle) return null;
        const value = if (channel.kind == .percentage) channel.value / 100 else channel.value;
        try appendChannel(a, &out, " ", if (channel.kind == .none) null else value);
    }
    try appendAlpha(a, &out, channels);
    try out.append(a, ')');
    return out.items;
}

const polar_spaces = [_][]const u8{ "hsl", "hwb", "lch", "oklch" };
const other_spaces = spaces ++ [_][]const u8{ "lab", "oklab" };

/// `in <space> [<method> hue]` at the start of `items`, without what it says by default.
pub fn interpolation(a: Allocator, items: []const Component, default: []const u8, used: *usize) Error!?[]const u8 {
    if (items.len < 2 or !items[0].is("in")) return null;
    const polar = items[1].isAny(&polar_spaces);
    if (!polar and !items[1].isAny(&other_spaces)) return null;
    used.* = 2;
    const name = try std.ascii.allocLowerString(a, items[1].text);
    const space = if (eql(u8, name, "xyz")) "xyz-d65" else name;
    if (polar and items.len > 3 and items[3].is("hue") and items[2].isAny(&.{ "shorter", "longer", "increasing", "decreasing" })) {
        used.* = 4;
        if (!items[2].is("shorter")) return try std.fmt.allocPrint(a, "in {s} {s} hue", .{ space, try std.ascii.allocLowerString(a, items[2].text) });
    }
    return if (eql(u8, space, default)) "" else try std.fmt.allocPrint(a, "in {s}", .{space});
}

fn mixText(a: Allocator, c: Component) Error!?[]const u8 {
    var parts: [3][]const Component = undefined;
    var count: usize = 0;
    var start: usize = 0;
    for (c.children, 0..) |item, i| if (item.kind == .comma) {
        if (count == 2) return null;
        parts[count] = c.children[start..i];
        count += 1;
        start = i + 1;
    };
    parts[count] = c.children[start..];
    count += 1;
    var method: []const u8 = "";
    if (count == 3) {
        var used: usize = 0;
        method = try interpolation(a, parts[0], "oklab", &used) orelse return null;
        if (used != parts[0].len) return null;
    } else if (count != 2) return null;

    var colors: [2][]const u8 = undefined;
    var shares = [2]?f64{ null, null };
    for (parts[count - 2 .. count], &colors, &shares) |part, *of_part, *share| {
        if (part.len == 0 or part.len > 2) return null;
        const first_is_color = part[0].kind != .percentage;
        of_part.* = try text(a, part[if (first_is_color) 0 else part.len - 1]) orelse return null;
        if (part.len == 2) {
            const given = part[@intFromBool(first_is_color)];
            if (given.kind != .percentage or given.number < 0 or given.number > 100) return null;
            share.* = given.number;
        }
    }
    if (shares[0] == null and shares[1] != null) shares[0] = 100 - shares[1].?;
    if (shares[0] != null and shares[1] == null) shares[1] = 100 - shares[0].?;
    if (shares[0] != null and shares[0].? + shares[1].? == 0) return null;
    if (shares[0] == 50 and shares[1] == 50) shares = .{ null, null };

    var out: std.ArrayList(u8) = .empty;
    try out.appendSlice(a, "color-mix(");
    if (method.len > 0) try out.print(a, "{s}, ", .{method});
    for (colors, shares, 0..) |color, share, i| {
        if (i > 0) try out.appendSlice(a, ", ");
        try out.appendSlice(a, color);
        if (share) |s| try out.print(a, " {s}", .{try serialize.numberWith(a, calc.asF32(s), "%")});
    }
    try out.append(a, ')');
    return out.items;
}

/// A colour made from the channels of another one, which stay as names.
fn relativeText(a: Allocator, c: Component) Error!?[]const u8 {
    const in_space = eql(u8, c.text, "color");
    if (!in_space and !scales.has(c.text) and !isOneOf(c.text, &.{ "rgb", "rgba", "hsl", "hsla", "hwb" })) return null;
    if (c.children.len < 2) return null;
    const origin = try text(a, c.children[1]) orelse return null;
    var out: std.ArrayList(u8) = .empty;
    const name = if (eql(u8, c.text, "rgba")) "rgb" else if (eql(u8, c.text, "hsla")) "hsl" else c.text;
    try out.print(a, "{s}(from {s}", .{ name, origin });
    var rest = c.children[2..];
    if (in_space) {
        if (rest.len == 0 or !rest[0].isAny(&spaces)) return null;
        const space = try std.ascii.allocLowerString(a, rest[0].text);
        try out.print(a, " {s}", .{if (eql(u8, space, "xyz")) "xyz-d65" else space});
        rest = rest[1..];
    }
    if (rest.len != 3 and !(rest.len == 5 and rest[3].kind == .slash)) return null;
    const letters = if (in_space) "rgbxyz" else if (eql(u8, name, "rgb") or eql(u8, name, "hsl") or eql(u8, name, "hwb") or eql(u8, name, "lab") or eql(u8, name, "lch")) name else name[2..];
    for (rest, 0..) |item, i| {
        if (i == 3) continue;
        try out.appendSlice(a, if (i == 4) " / " else " ");
        switch (item.kind) {
            .number => try out.appendSlice(a, try serialize.numberWith(a, calc.asF32(item.number), "")),
            .percentage => try out.appendSlice(a, try serialize.numberWith(a, calc.asF32(item.number), "%")),
            .dimension => {
                if (!std.meta.eql(calc.typeOfUnit(item.text), calc.Type{ .angle = 1 })) return null;
                try out.appendSlice(a, try serialize.numberWith(a, calc.asF32(item.number), item.text));
            },
            .ident => {
                const letter = item.text.len == 1 and std.mem.findScalar(u8, letters, std.ascii.toLower(item.text[0])) != null;
                if (!letter and !item.is("alpha") and !item.is("none")) return null;
                try out.appendSlice(a, try std.ascii.allocLowerString(a, item.text));
            },
            .function => {
                if (!calc.isMath(item)) return null;
                try out.appendSlice(a, item.source);
            },
            else => return null,
        }
    }
    try out.append(a, ')');
    return out.items;
}
