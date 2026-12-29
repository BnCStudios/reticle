//! The data types of value definitions, such as `<length>` and `<color>`.

const std = @import("std");
const calc = @import("calc.zig");
const color_text = @import("color_text.zig");
const component = @import("component.zig");
const images = @import("images.zig");
const individual_transforms = @import("individual_transforms.zig");
const names = @import("names.zig");
const positions = @import("positions.zig");
const serialize = @import("../serialize.zig");

const Allocator = std.mem.Allocator;
const Error = Allocator.Error;
const Component = component.Component;

/// Which numbers are allowed. Math functions are clamped later instead.
const Numeric = struct {
    number: bool = false,
    integer: bool = false,
    percent: bool = false,
    /// A percentage is written as the number that it stands for.
    percent_as_number: bool = false,
    /// More than all of something is all of it.
    at_most_all: bool = false,
    length: bool = false,
    angle: bool = false,
    time: bool = false,
    flex: bool = false,
    /// The unit that a bare 0 gets.
    zero_unit: []const u8 = "",
    min: f64 = -std.math.inf(f64),
    max: f64 = std.math.inf(f64),
};

const Other = enum {
    color,
    image,
    url,
    string,
    custom_ident,
    dashed_ident,
    property_name,
    line_name,
    container_name,
    counter_name,
    family,
    position,
    shifted_position,
    transform_origin,
    scale,
    rotation,
    translation,
    background_size,
    repeat_style,
    ratio,
    content_part,
    grid_areas,
    linear_easing,
    steps,
    dashes,
    row_dense,
    scheme_name,
    animation_name,
    first_baseline,
    cursor_image,
    display_pair,
};

pub const Type = union(enum) {
    numeric: Numeric,
    other: Other,
};

const length: Numeric = .{ .length = true, .zero_unit = "px" };

const numeric_types = std.StaticStringMap(Numeric).initComptime(.{
    .{ "length", length },
    .{ "length-percentage", Numeric{ .length = true, .percent = true, .zero_unit = "px" } },
    .{ "percentage", Numeric{ .percent = true } },
    .{ "number", Numeric{ .number = true } },
    .{ "integer", Numeric{ .integer = true } },
    .{ "number-percentage", Numeric{ .number = true, .percent = true } },
    .{ "fraction", Numeric{ .number = true, .percent = true, .at_most_all = true } },
    .{ "share", Numeric{ .number = true, .percent = true, .percent_as_number = true } },
    .{ "angle", Numeric{ .angle = true } },
    .{ "zero-angle", Numeric{ .angle = true, .zero_unit = "deg" } },
    .{ "angle-percentage", Numeric{ .angle = true, .percent = true, .zero_unit = "deg" } },
    .{ "time", Numeric{ .time = true } },
    .{ "flex", Numeric{ .flex = true } },
});

/// The type called `text`, which may have a range as in `length [0,]`.
pub fn byName(comptime text: []const u8) Type {
    comptime {
        const space = std.mem.findScalar(u8, text, ' ');
        const name = text[0 .. space orelse text.len];
        if (numeric_types.get(name)) |known| {
            var numeric = known;
            if (space) |at| {
                const range = std.mem.trim(u8, text[at + 1 ..], "[]");
                const comma = std.mem.findScalar(u8, range, ',').?;
                if (comma > 0) numeric.min = std.fmt.parseFloat(f64, range[0..comma]) catch unreachable;
                if (comma + 1 < range.len) numeric.max = std.fmt.parseFloat(f64, range[comma + 1 ..]) catch unreachable;
            }
            return .{ .numeric = numeric };
        }
        var tag: [name.len]u8 = undefined;
        for (&tag, name) |*to, c| to.* = if (c == '-') '_' else c;
        return .{ .other = std.meta.stringToEnum(Other, &tag) orelse @compileError("no type called " ++ name) };
    }
}

/// The text of the value at the start of `items` and how many of them it `used`.
pub fn match(a: Allocator, t: Type, items: []const Component, used: *usize) Error!?[]const u8 {
    if (items.len == 0) return null;
    used.* = 1;
    const c = items[0];
    const other = switch (t) {
        .numeric => |numeric| return number(a, numeric, c),
        .other => |other| other,
    };
    switch (other) {
        .color => return color_text.text(a, c),
        .image => return images.image(a, c),
        .url => return if (c.kind == .url) try images.url(a, c) else null,
        .string => return if (c.kind == .string) try quoted(a, c.text) else null,
        .custom_ident => return names.custom(a, c, &.{}),
        .dashed_ident => return if (std.mem.startsWith(u8, c.text, "--")) names.custom(a, c, &.{}) else null,
        .property_name => {
            const name = try names.custom(a, c, &.{"none"}) orelse return null;
            const known = @import("../property_table.zig").find(name) != null and name[0] != '-';
            return if (known) try std.ascii.allocLowerString(a, name) else name;
        },
        .line_name => return names.custom(a, c, &.{ "auto", "span" }),
        .container_name => return names.custom(a, c, &.{ "none", "and", "not", "or" }),
        .counter_name => return names.custom(a, c, &.{"none"}),
        .family => return names.family(a, items, used),
        .position => return positions.position(a, items, used, false),
        .shifted_position => return positions.position(a, items, used, true),
        .transform_origin => return positions.transformOrigin(a, items, used),
        .scale => return individual_transforms.scale(a, items, used),
        .rotation => return individual_transforms.rotation(a, items, used),
        .translation => return individual_transforms.translation(a, items, used),
        .background_size => return positions.backgroundSize(a, items, used),
        .repeat_style => return positions.repeatStyle(a, items, used),
        .ratio => {
            const width = try number(a, .{ .number = true, .min = 0 }, c) orelse return null;
            if (items.len < 2 or items[1].kind != .slash) return try std.fmt.allocPrint(a, "{s} / 1", .{width});
            if (items.len < 3) return null;
            const height = try number(a, .{ .number = true, .min = 0 }, items[2]) orelse return null;
            used.* = 3;
            return try std.fmt.allocPrint(a, "{s} / {s}", .{ width, height });
        },
        .content_part => return names.contentPart(a, c),
        .grid_areas => return names.gridAreas(a, items, used),
        .linear_easing => return images.linearEasing(a, c),
        .steps => return images.steps(a, c),
        .dashes => {
            // Commas are optional here, and always written.
            var parts: std.ArrayList([]const u8) = .empty;
            var at: usize = 0;
            while (at < items.len) {
                if (at > 0 and items[at].kind == .comma) at += 1;
                if (at == items.len) return null;
                const dash = try number(a, .{ .number = true, .min = 0 }, items[at]) orelse
                    try number(a, .{ .length = true, .percent = true, .min = 0 }, items[at]) orelse return null;
                try parts.append(a, dash);
                at += 1;
            }
            used.* = at;
            return try std.mem.join(a, ", ", parts.items);
        },
        .row_dense => {
            if (items.len < 2 or !((c.is("row") and items[1].is("dense")) or (c.is("dense") and items[1].is("row")))) return null;
            used.* = 2;
            return "dense";
        },
        .scheme_name => return names.custom(a, c, &.{ "normal", "only" }),
        .animation_name => {
            if (c.kind != .string) return names.custom(a, c, &.{"none"});
            if (c.text.len == 0) return null;
            const as_ident: Component = .{ .kind = .ident, .text = c.text, .source = c.source };
            return try names.custom(a, as_ident, &.{"none"}) orelse try quoted(a, c.text);
        },
        .first_baseline => {
            if (c.is("baseline")) return "baseline";
            if (items.len < 2 or !c.is("first") or !items[1].is("baseline")) return null;
            used.* = 2;
            return "baseline";
        },
        .cursor_image => return positions.cursorImage(a, items, used),
        .display_pair => return names.displayPair(items, used),
    }
}

pub fn quoted(a: Allocator, text: []const u8) Error![]const u8 {
    var out: std.ArrayList(u8) = .empty;
    try serialize.appendString(a, &out, text);
    return out.items;
}

fn number(a: Allocator, n: Numeric, c: Component) Error!?[]const u8 {
    if (n.at_most_all) {
        if (c.kind == .number and c.number > 1) return "1";
        if (c.kind == .percentage and c.number > 100) return "100%";
    }
    const unit: []const u8 = switch (c.kind) {
        .number => {
            if (n.number or (n.integer and c.is_integer)) {
                if (c.number < n.min or c.number > n.max) return null;
                if (!n.integer or n.number) return try serialize.numberWith(a, calc.asF32(c.number), "");
                const whole: i32 = @intFromFloat(std.math.clamp(c.number, std.math.minInt(i32), std.math.maxInt(i32)));
                return try std.fmt.allocPrint(a, "{d}", .{whole});
            }
            if (c.number != 0 or n.zero_unit.len == 0) return null;
            return try std.mem.concat(a, u8, &.{ "0", n.zero_unit });
        },
        .percentage => if (n.percent) "%" else return null,
        .dimension => blk: {
            const of_unit = calc.typeOfUnit(c.text) orelse return null;
            if (!allows(n, of_unit)) return null;
            break :blk c.text;
        },
        .function => {
            if (!calc.isMath(c)) return null;
            const result = try calc.parse(a, c, n.percent and n.length) orelse return null;
            // Where no percentage is allowed, there is nothing that one could be of.
            return if (allows(n, result.type) and (n.percent or !result.has_percentage)) result.text else null;
        },
        else => return null,
    };
    if (c.number < n.min or c.number > n.max) return null;
    if (c.kind == .percentage and n.percent_as_number) return try serialize.numberWith(a, calc.asF32(c.number / 100), "");
    return try serialize.numberWith(a, calc.asF32(c.number), unit);
}

fn allows(n: Numeric, t: calc.Type) bool {
    const eql = std.meta.eql;
    return ((n.number or n.integer) and eql(t, calc.Type.number)) or
        (n.length and eql(t, calc.Type{ .length = 1 })) or
        (n.percent and !n.length and eql(t, calc.Type{ .percent = 1 })) or
        (n.angle and eql(t, calc.Type{ .angle = 1 })) or
        (n.time and eql(t, calc.Type{ .time = 1 })) or
        (n.flex and eql(t, calc.Type{ .flex = 1 }));
}
