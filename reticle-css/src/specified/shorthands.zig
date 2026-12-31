//! Shorthands of specified values: which longhands they set and how they are written from them.

const std = @import("std");
const component = @import("component.zig");
const grammar = @import("../properties/grammar.zig");
const grammars = @import("grammars.zig");
const grid = @import("grid.zig");
const property_table = @import("../property_table.zig");
const source_text = @import("../source_text.zig");
const syntax = @import("syntax.zig");

const Allocator = std.mem.Allocator;
const Error = Allocator.Error;
const Component = component.Component;
const eql = std.mem.eql;

pub const Part = struct {
    name: []const u8,
    value: []const u8,
    /// The initial value, because the shorthand did not say another one.
    implicit: bool = false,
};

const Form = enum {
    /// Up to four values for top, right, bottom and left.
    sides,
    /// One or two values.
    pair,
    place,
    radii,
    /// Width, style and colour of every side.
    border,
    /// Colour, style and width of a side, and the same of the opposite one.
    two_lines,
    line,
    border_image,
    outline,
    decoration,
    list_style,
    background,
    flex,
    flex_flow,
    font,
    transition,
    animation,
    container,
    grid,
    grid_template,
    /// Grid lines with slashes in between.
    grid_lines,
    /// Only a keyword that every property has.
    all,
};

pub const Shorthand = struct {
    name: []const u8,
    form: Form,
    longhands: []const []const u8,
};

fn sides(comptime before: []const u8, comptime after: []const u8) [4][]const u8 {
    return .{ before ++ "top" ++ after, before ++ "right" ++ after, before ++ "bottom" ++ after, before ++ "left" ++ after };
}

const image_border = [_][]const u8{ "border-image-source", "border-image-slice", "border-image-width", "border-image-outset", "border-image-repeat" };
const rows = [_][]const u8{ "grid-template-rows", "grid-template-columns", "grid-template-areas" };

fn ends(comptime before: []const u8, comptime after: []const u8) [2][]const u8 {
    return .{ before ++ "-start" ++ after, before ++ "-end" ++ after };
}

/// `border-block` or `border-inline` and the shorthands for parts of them.
fn borderAxis(comptime axis: []const u8) [6]Shorthand {
    const widths = ends(axis, "-width");
    const styles = ends(axis, "-style");
    const colors = ends(axis, "-color");
    return .{
        .{ .name = axis, .form = .two_lines, .longhands = &.{ colors[0], styles[0], widths[0], colors[1], styles[1], widths[1] } },
        .{ .name = axis ++ "-width", .form = .pair, .longhands = &widths },
        .{ .name = axis ++ "-style", .form = .pair, .longhands = &styles },
        .{ .name = axis ++ "-color", .form = .pair, .longhands = &colors },
        .{ .name = axis ++ "-start", .form = .outline, .longhands = &.{ widths[0], styles[0], colors[0] } },
        .{ .name = axis ++ "-end", .form = .outline, .longhands = &.{ widths[1], styles[1], colors[1] } },
    };
}

pub const all = [_]Shorthand{
    .{ .name = "margin", .form = .sides, .longhands = &sides("margin-", "") },
    .{ .name = "padding", .form = .sides, .longhands = &sides("padding-", "") },
    .{ .name = "inset", .form = .sides, .longhands = &sides("", "") },
    .{ .name = "border", .form = .border, .longhands = &(sides("border-", "-width") ++ sides("border-", "-style") ++ sides("border-", "-color") ++ image_border) },
    .{ .name = "border-width", .form = .sides, .longhands = &sides("border-", "-width") },
    .{ .name = "border-style", .form = .sides, .longhands = &sides("border-", "-style") },
    .{ .name = "border-color", .form = .sides, .longhands = &sides("border-", "-color") },
    .{ .name = "border-top", .form = .line, .longhands = &.{ "border-top-width", "border-top-style", "border-top-color" } },
    .{ .name = "border-right", .form = .line, .longhands = &.{ "border-right-width", "border-right-style", "border-right-color" } },
    .{ .name = "border-bottom", .form = .line, .longhands = &.{ "border-bottom-width", "border-bottom-style", "border-bottom-color" } },
    .{ .name = "border-left", .form = .line, .longhands = &.{ "border-left-width", "border-left-style", "border-left-color" } },
    .{ .name = "border-image", .form = .border_image, .longhands = &image_border },
    .{ .name = "border-radius", .form = .radii, .longhands = &.{ "border-top-left-radius", "border-top-right-radius", "border-bottom-right-radius", "border-bottom-left-radius" } },
    .{ .name = "outline", .form = .outline, .longhands = &.{ "outline-color", "outline-style", "outline-width" } },
    .{ .name = "text-decoration", .form = .decoration, .longhands = &.{ "text-decoration-line", "text-decoration-thickness", "text-decoration-style", "text-decoration-color" } },
    .{ .name = "list-style", .form = .list_style, .longhands = &.{ "list-style-position", "list-style-image", "list-style-type" } },
    .{ .name = "background", .form = .background, .longhands = &.{
        "background-image", "background-position", "background-size", "background-repeat", "background-attachment", "background-origin", "background-clip", "background-color",
    } },
    .{ .name = "flex", .form = .flex, .longhands = &.{ "flex-grow", "flex-shrink", "flex-basis" } },
    .{ .name = "flex-flow", .form = .flex_flow, .longhands = &.{ "flex-direction", "flex-wrap" } },
    .{ .name = "gap", .form = .pair, .longhands = &.{ "row-gap", "column-gap" } },
    .{ .name = "overflow", .form = .pair, .longhands = &.{ "overflow-x", "overflow-y" } },
    .{ .name = "place-content", .form = .place, .longhands = &.{ "align-content", "justify-content" } },
    .{ .name = "place-items", .form = .place, .longhands = &.{ "align-items", "justify-items" } },
    .{ .name = "place-self", .form = .place, .longhands = &.{ "align-self", "justify-self" } },
    .{ .name = "font", .form = .font, .longhands = &.{
        "font-style",              "font-variant-caps",     "font-weight",            "font-stretch",            "font-size",
        "line-height",             "font-family",           "font-variant-ligatures", "font-variant-numeric",    "font-variant-east-asian",
        "font-variant-alternates", "font-variant-position", "font-variant-emoji",     "font-size-adjust",        "font-language-override",
        "font-kerning",            "font-optical-sizing",   "font-feature-settings",  "font-variation-settings",
    } },
    .{ .name = "transition", .form = .transition, .longhands = &.{ "transition-behavior", "transition-duration", "transition-timing-function", "transition-delay", "transition-property" } },
    .{ .name = "animation", .form = .animation, .longhands = &.{
        "animation-duration",  "animation-timing-function", "animation-delay",      "animation-iteration-count",
        "animation-direction", "animation-fill-mode",       "animation-play-state", "animation-name",
    } },
    .{ .name = "container", .form = .container, .longhands = &.{ "container-name", "container-type" } },
    .{ .name = "grid", .form = .grid, .longhands = &(rows ++ [_][]const u8{ "grid-auto-flow", "grid-auto-columns", "grid-auto-rows" }) },
    .{ .name = "grid-template", .form = .grid_template, .longhands = &rows },
    .{ .name = "grid-area", .form = .grid_lines, .longhands = &.{ "grid-row-start", "grid-column-start", "grid-row-end", "grid-column-end" } },
    .{ .name = "grid-row", .form = .grid_lines, .longhands = &.{ "grid-row-start", "grid-row-end" } },
    .{ .name = "grid-column", .form = .grid_lines, .longhands = &.{ "grid-column-start", "grid-column-end" } },
    .{ .name = "margin-block", .form = .pair, .longhands = &ends("margin-block", "") },
    .{ .name = "margin-inline", .form = .pair, .longhands = &ends("margin-inline", "") },
    .{ .name = "padding-block", .form = .pair, .longhands = &ends("padding-block", "") },
    .{ .name = "padding-inline", .form = .pair, .longhands = &ends("padding-inline", "") },
    .{ .name = "inset-block", .form = .pair, .longhands = &ends("inset-block", "") },
    .{ .name = "inset-inline", .form = .pair, .longhands = &ends("inset-inline", "") },
} ++ borderAxis("border-block") ++ borderAxis("border-inline") ++ [_]Shorthand{whole};

/// `all`, which is written before the others are looked at.
pub const whole: Shorthand = .{ .name = "all", .form = .all, .longhands = &property_table.all_longhands };

/// As many as a shorthand has at most.
pub const max_longhands = whole.longhands.len;

const by_name = std.StaticStringMap(*const Shorthand).initComptime(blk: {
    var out: [all.len]struct { []const u8, *const Shorthand } = undefined;
    for (&out, &all) |*to, *shorthand| to.* = .{ shorthand.name, shorthand };
    break :blk out;
});

pub fn find(name: []const u8) ?*const Shorthand {
    return by_name.get(name);
}

/// The shorthands that set `longhand` but for `all`, the ones with the most longhands first.
pub fn of(longhand: []const u8) []const *const Shorthand {
    return by_longhand.get(longhand) orelse &.{};
}

const by_longhand = std.StaticStringMap([]const *const Shorthand).initComptime(blk: {
    @setEvalBranchQuota(1_000_000);
    var out: []const struct { []const u8, []const *const Shorthand } = &.{};
    for (property_table.longhands) |name| {
        var found: []const *const Shorthand = &.{};
        for (all[0 .. all.len - 1]) |*shorthand| for (shorthand.longhands) |longhand| if (eql(u8, longhand, name)) {
            var at: usize = 0;
            while (at < found.len and found[at].longhands.len >= shorthand.longhands.len) at += 1;
            found = found[0..at] ++ &[_]*const Shorthand{shorthand} ++ found[at..];
        };
        if (found.len > 0) out = out ++ &[_]struct { []const u8, []const *const Shorthand }{.{ name, found }};
    }
    break :blk out[0..out.len].*;
});

fn initial(name: []const u8) []const u8 {
    if (eql(u8, name, "animation-duration")) return "auto";
    return property_table.initialValue(name).?;
}

/// None but `all` has more.
const Values = [19]?[]const u8;

/// The longhands that `items` sets, or null when they are no value of the shorthand.
pub fn expand(a: Allocator, shorthand: *const Shorthand, items: []const Component) Error!?[]const Part {
    if (shorthand.form == .all) return null;
    var values: Values = @splat(null);
    const names = shorthand.longhands;
    const implicit = switch (shorthand.form) {
        .outline, .decoration, .list_style, .background => true,
        else => false,
    };
    const valid = switch (shorthand.form) {
        .sides => try takeSides(a, names[0], items, values[0..4]),
        .pair => blk: {
            if (items.len == 0 or items.len > 2) break :blk false;
            for (values[0..2], [2]usize{ 0, items.len - 1 }) |*value, i| {
                value.* = try syntax.match(a, grammars.of(names[0]), items[i .. i + 1]) orelse break :blk false;
            }
            break :blk true;
        },
        .place => try takePlace(a, names, items, values[0..2]),
        .radii => try takeRadii(a, names[0], items, values[0..4]),
        .border => blk: {
            var line: [3]?[]const u8 = @splat(null);
            if (!try takeAnyOrder(a, all_line, items, &line)) break :blk false;
            for (line, 0..) |value, i| for (values[i * 4 ..][0..4], names[i * 4 ..][0..4]) |*to, name| {
                to.* = value orelse initial(name);
            };
            break :blk true;
        },
        .two_lines => blk: {
            var line: [3]?[]const u8 = @splat(null);
            if (!try takeAnyOrder(a, names[0..3], items, &line)) break :blk false;
            for (values[0..6], names, 0..) |*to, name, i| to.* = line[i % 3] orelse initial(name);
            break :blk true;
        },
        .line, .outline, .flex_flow => try takeAnyOrder(a, names, items, values[0..names.len]),
        .decoration => try takeAnyOrder(a, names, items, values[0..names.len]),
        .border_image => try takeBorderImage(a, items, values[0..5]),
        .list_style => try takeListStyle(a, names, items, values[0..3]),
        .flex => try takeFlex(a, items, values[0..3]),
        .font => try takeFont(a, names, items, values[0..7]),
        .background => try takeLayers(a, shorthand, items, values[0..8]),
        .transition, .animation => try takeLayers(a, shorthand, items, values[0..names.len]),
        .container => blk: {
            const slash = slashIn(items);
            values[0] = try syntax.match(a, grammars.of(names[0]), items[0..slash]) orelse break :blk false;
            if (slash < items.len) values[1] = try syntax.match(a, grammars.of(names[1]), items[slash + 1 ..]) orelse break :blk false;
            break :blk true;
        },
        .grid => try grid.takeGrid(a, items, values[0..6]),
        .grid_template => try grid.takeTemplate(a, items, values[0..3]),
        .grid_lines => try grid.takeLines(a, items, values[0..names.len]),
        .all => unreachable,
    };
    if (!valid) return null;
    const out = try a.alloc(Part, names.len);
    for (out, names, values[0..names.len]) |*part, name, value| {
        part.* = .{ .name = name, .value = value orelse if (implicit) "initial" else initial(name), .implicit = value == null and implicit };
    }
    return out;
}

fn takeSides(a: Allocator, name: []const u8, items: []const Component, values: *[4]?[]const u8) Error!bool {
    if (items.len == 0 or items.len > 4) return false;
    for (items, 0..) |_, i| values[i] = try syntax.match(a, grammars.of(name), items[i .. i + 1]) orelse return false;
    if (items.len < 2) values[1] = values[0];
    if (items.len < 3) values[2] = values[0];
    if (items.len < 4) values[3] = values[1];
    return true;
}

fn takePlace(a: Allocator, names: []const []const u8, items: []const Component, values: *[2]?[]const u8) Error!bool {
    var first: syntax.Text = .empty;
    const end = try syntax.matchPrefix(a, grammars.of(names[0]), items, 0, &first) orelse return false;
    values[0] = first.items;
    if (end < items.len) {
        values[1] = try syntax.match(a, grammars.of(names[1]), items[end..]) orelse return false;
    } else if (eql(u8, names[1], "justify-content") and eql(u8, first.items, "baseline")) {
        values[1] = "start";
    } else values[1] = try syntax.match(a, grammars.of(names[1]), items) orelse return false;
    return true;
}

const radius = syntax.parse("<length-percentage [0,]>");

fn takeRadii(a: Allocator, _: []const u8, items: []const Component, values: *[4]?[]const u8) Error!bool {
    const slash = slashIn(items);
    if (slash == items.len - 1) return false;
    var axes: [2][4][]const u8 = undefined;
    const lists = [2][]const Component{ items[0..slash], if (slash < items.len) items[slash + 1 ..] else items[0..slash] };
    for (lists, &axes) |list, *axis| {
        if (list.len == 0 or list.len > 4) return false;
        for (list, 0..) |_, i| axis[i] = try syntax.match(a, radius, list[i .. i + 1]) orelse return false;
        if (list.len < 2) axis[1] = axis[0];
        if (list.len < 3) axis[2] = axis[0];
        if (list.len < 4) axis[3] = axis[1];
    }
    for (values, axes[0], axes[1]) |*value, x, y| value.* = if (eql(u8, x, y)) x else try std.mem.join(a, " ", &.{ x, y });
    return true;
}

const all_line: []const []const u8 = &.{ "border-top-width", "border-top-style", "border-top-color" };

/// Each of `names` at most once, in any order.
fn takeAnyOrder(a: Allocator, names: []const []const u8, items: []const Component, values: []?[]const u8) Error!bool {
    if (items.len == 0) return false;
    var nodes: [8]syntax.Node = undefined;
    for (nodes[0..names.len], names) |*node, name| node.* = grammars.of(name).*;
    return try syntax.matchAnyOrder(a, nodes[0..names.len], items, 0, values) == items.len;
}

fn takeBorderImage(a: Allocator, items: []const Component, values: *[5]?[]const u8) Error!bool {
    var at: usize = 0;
    next: while (at < items.len) {
        for ([_]usize{ 0, 1, 4 }) |i| {
            if (values[i] != null) continue;
            var text: syntax.Text = .empty;
            const end = try syntax.matchPrefix(a, grammars.of(image_border[i]), items, at, &text) orelse continue;
            values[i] = text.items;
            at = end;
            if (i == 1) for (2..4) |j| {
                if (at == items.len or items[at].kind != .slash) break;
                at += 1;
                var part: syntax.Text = .empty;
                if (try syntax.matchPrefix(a, grammars.of(image_border[j]), items, at, &part)) |after| {
                    values[j] = part.items;
                    at = after;
                } else if (j == 3 or at == items.len or items[at].kind != .slash) return false;
            };
            continue :next;
        }
        return false;
    }
    return items.len > 0;
}

fn takeListStyle(a: Allocator, names: []const []const u8, items: []const Component, values: *[3]?[]const u8) Error!bool {
    var nones: usize = 0;
    next: for (items, 0..) |item, at| {
        if (item.is("none")) {
            nones += 1;
            continue;
        }
        for (names, values) |name, *value| {
            if (value.* != null) continue;
            value.* = try syntax.match(a, grammars.of(name), items[at .. at + 1]) orelse continue;
            continue :next;
        }
        return false;
    }
    // One `none` is for the type if that is still open.
    for ([_]usize{ 2, 1 }) |i| {
        if (nones == 0 or values[i] != null) continue;
        values[i] = "none";
        nones -= 1;
    }
    return nones == 0 and items.len > 0;
}

const number = syntax.parse("<number [0,]>");

fn takeFlex(a: Allocator, items: []const Component, values: *[3]?[]const u8) Error!bool {
    if (items.len == 1 and items[0].is("none")) {
        values.* = .{ "0", "0", "auto" };
        return true;
    }
    if (items.len == 0) return false;
    var after_grow = false;
    for (items, 0..) |_, i| {
        const one = items[i .. i + 1];
        if (values[0] == null or (after_grow and values[1] == null)) {
            if (try syntax.match(a, number, one)) |text| {
                values[if (after_grow) 1 else 0] = text;
                after_grow = values[1] == null;
                continue;
            }
        }
        after_grow = false;
        if (values[2] != null) return false;
        values[2] = try syntax.match(a, grammars.of("flex-basis"), one) orelse return false;
    }
    for (values, [_][]const u8{ "1", "1", "0%" }) |*value, default| value.* = value.* orelse default;
    return true;
}

const small_caps = syntax.parse("small-caps");
const stretches = syntax.parse("ultra-condensed | extra-condensed | condensed | semi-condensed | semi-expanded | expanded | extra-expanded | ultra-expanded");

fn takeFont(a: Allocator, names: []const []const u8, items: []const Component, values: *[7]?[]const u8) Error!bool {
    const leading = [4]*const syntax.Node{ grammars.of(names[0]), small_caps, grammars.of(names[2]), stretches };
    var at: usize = 0;
    var count: usize = 0;
    next: while (at < items.len) {
        if (items[at].is("normal")) {
            count += 1;
            at += 1;
            continue;
        }
        for (leading, values[0..4]) |node, *value| {
            if (value.* != null) continue;
            var text: syntax.Text = .empty;
            const end = try syntax.matchPrefix(a, node, items, at, &text) orelse continue;
            value.* = text.items;
            at = end;
            count += 1;
            continue :next;
        }
        break;
    }
    if (count > 4 or at == items.len) return false;
    values[4] = try syntax.match(a, grammars.of("font-size"), items[at .. at + 1]) orelse return false;
    at += 1;
    if (at < items.len and items[at].kind == .slash) {
        if (at + 1 == items.len) return false;
        values[5] = try syntax.match(a, grammars.of("line-height"), items[at + 1 .. at + 2]) orelse return false;
        at += 2;
    }
    values[6] = try syntax.match(a, grammars.of("font-family"), items[at..]) orelse return false;
    return items.len > at;
}

/// One value of each longhand for every layer.
fn takeLayers(a: Allocator, shorthand: *const Shorthand, items: []const Component, values: []?[]const u8) Error!bool {
    const names = shorthand.longhands;
    var lists: [8]std.ArrayList([]const u8) = @splat(.empty);
    var said: [8]bool = @splat(false);
    var rest = items;
    while (true) {
        const comma = for (rest, 0..) |item, i| {
            if (item.kind == .comma) break i;
        } else rest.len;
        const layer = rest[0..comma];
        var texts: [8]?[]const u8 = @splat(null);
        if (shorthand.form == .background) {
            if (!try takeBackground(a, names, layer, texts[0..8])) return false;
            if (comma < rest.len and texts[7] != null) return false;
        } else if (!try takeAnyOrder(a, names, layer, texts[0..names.len])) return false;
        if (shorthand.form == .transition and comma < items.len and texts[4] != null and eql(u8, texts[4].?, "none")) return false;
        for (lists[0..names.len], names, texts[0..names.len], said[0..names.len]) |*list, name, text, *known| {
            known.* = known.* or text != null;
            try list.append(a, text orelse if (shorthand.form == .background) "initial" else initial(name));
        }
        if (comma == rest.len) break;
        rest = rest[comma + 1 ..];
    }
    const has_color = shorthand.form == .background;
    for (values, lists[0..names.len], said[0..names.len], 0..) |*value, list, known, i| {
        if (has_color and i == 7) {
            value.* = if (known) list.items[list.items.len - 1] else null;
        } else if (known or !has_color or list.items.len > 1) value.* = try std.mem.join(a, ", ", list.items);
    }
    return true;
}

fn takeBackground(a: Allocator, names: []const []const u8, layer: []const Component, texts: *[8]?[]const u8) Error!bool {
    if (layer.len == 0) return false;
    var at: usize = 0;
    next: while (at < layer.len) {
        for (names, 0..) |name, i| {
            if (texts[i] != null or i == 2) continue;
            var text: syntax.Text = .empty;
            const end = try syntax.matchPrefix(a, grammars.of(name), layer, at, &text) orelse continue;
            texts[i] = text.items;
            at = end;
            if (i == 1 and at < layer.len and layer[at].kind == .slash) {
                var size: syntax.Text = .empty;
                at = try syntax.matchPrefix(a, grammars.of(names[2]), layer, at + 1, &size) orelse return false;
                texts[2] = size.items;
            }
            continue :next;
        }
        return false;
    }
    // One box is for both.
    if (texts[5] != null and texts[6] == null) texts[6] = texts[5];
    return true;
}

fn slashIn(items: []const Component) usize {
    for (items, 0..) |item, i| if (item.kind == .slash) return i;
    return items.len;
}

/// The text of the shorthand, or null when it cannot say these values. They are in the order of the
/// longhands, and none is a keyword that every property has, except for implicit ones.
pub fn join(a: Allocator, shorthand: *const Shorthand, parts: []const Part) Error!?[]const u8 {
    if (shorthand.form == .all) return null;
    var texts: [19][]const u8 = undefined;
    for (texts[0..parts.len], parts) |*text, part| text.* = part.value;
    const v = texts[0..parts.len];
    var out: std.ArrayList([]const u8) = .empty;
    switch (shorthand.form) {
        .all => unreachable,
        .sides => return try sidesText(a, v[0..4].*),
        .pair, .place => return if (eql(u8, v[0], v[1])) v[0] else try std.mem.join(a, " ", v),
        .radii => {
            var axes: [2][4][]const u8 = undefined;
            for (v, 0..) |text, i| {
                const words = try grammar.splitValueTokens(a, text);
                axes[0][i] = words[0];
                axes[1][i] = words[words.len - 1];
            }
            const x = try sidesText(a, axes[0]);
            const y = try sidesText(a, axes[1]);
            return if (eql(u8, x, y)) x else try std.mem.join(a, " / ", &.{ x, y });
        },
        .border => {
            for (0..3) |i| {
                const same = v[i * 4 ..][0..4];
                for (same[1..]) |text| if (!eql(u8, text, same[0])) return null;
                if (!eql(u8, same[0], initial(shorthand.longhands[i * 4]))) try out.append(a, same[0]);
            }
            for (v[12..], image_border) |text, name| if (!eql(u8, text, initial(name))) return null;
            if (out.items.len == 0) return null;
        },
        .two_lines => {
            for ([_]usize{ 2, 1, 0 }) |i| {
                if (!eql(u8, v[i], v[i + 3])) return null;
                if (!eql(u8, v[i], initial(shorthand.longhands[i]))) try out.append(a, v[i]);
            }
            if (out.items.len == 0) return null;
        },
        .line => {
            for (v, shorthand.longhands) |text, name| if (!eql(u8, text, initial(name))) try out.append(a, text);
            if (out.items.len == 0) return null;
        },
        .outline, .list_style => {
            for (parts) |part| if (!part.implicit) try out.append(a, part.value);
            if (out.items.len == 0) return "none";
        },
        .decoration => {
            for (parts) |part| if (!part.implicit and !eql(u8, part.value, initial(part.name))) try out.append(a, part.value);
            if (out.items.len == 0) return "none";
        },
        .border_image => {
            const same = for (v, image_border) |text, name| {
                if (!eql(u8, text, initial(name))) break false;
            } else true;
            if (same) return "none";
            return try std.fmt.allocPrint(a, "{s} {s} / {s} / {s} {s}", .{ v[0], v[1], v[2], v[3], v[4] });
        },
        .flex => return try std.mem.join(a, " ", v),
        .flex_flow => {
            if (eql(u8, v[1], "nowrap")) return v[0];
            return if (eql(u8, v[0], "row")) v[1] else try std.mem.join(a, " ", v);
        },
        .font => {
            for (v[7..], shorthand.longhands[7..]) |text, name| if (!eql(u8, text, initial(name))) return null;
            if (!eql(u8, v[1], "normal") and !eql(u8, v[1], "small-caps")) return null;
            if (std.mem.endsWith(u8, v[3], "%") or std.mem.endsWith(u8, v[3], ")")) return null;
            for (v[0..4]) |text| if (!eql(u8, text, "normal")) try out.append(a, text);
            try out.append(a, v[4]);
            if (!eql(u8, v[5], "normal")) try out.appendSlice(a, &.{ "/", v[5] });
            try out.append(a, v[6]);
        },
        .container => return if (eql(u8, v[1], "normal")) v[0] else try std.mem.join(a, " / ", v),
        .background, .transition, .animation => return layersText(a, shorthand, v),
        .grid => return grid.gridText(a, v[0..6]),
        .grid_template => return grid.templateText(a, v[0..3]),
        .grid_lines => return try grid.linesText(a, v),
    }
    return try std.mem.join(a, " ", out.items);
}

fn sidesText(a: Allocator, v: [4][]const u8) Error![]const u8 {
    const len: usize = if (!eql(u8, v[1], v[3])) 4 else if (!eql(u8, v[0], v[2])) 3 else if (!eql(u8, v[0], v[1])) 2 else 1;
    return std.mem.join(a, " ", v[0..len]);
}

fn layersText(a: Allocator, shorthand: *const Shorthand, values: []const []const u8) Error!?[]const u8 {
    var layers: std.ArrayList([]const u8) = .empty;
    var rests: [8]?[]const u8 = @splat(null);
    const with_color = shorthand.form == .background;
    const lists = if (with_color) values.len - 1 else values.len;
    for (rests[0..lists], values[0..lists]) |*rest, value| rest.* = value;
    while (rests[0] != null) {
        var layer: [8][]const u8 = undefined;
        for (layer[0..lists], rests[0..lists]) |*of_layer, *rest| {
            const list = rest.* orelse return null;
            const comma = source_text.findTopLevelComma(list);
            of_layer.* = source_text.trimCss(list[0 .. comma orelse list.len]);
            rest.* = if (comma) |at| list[at + 1 ..] else null;
        }
        const last = rests[0] == null;
        var out: std.ArrayList([]const u8) = .empty;
        if (with_color) {
            layer[7] = if (last) values[7] else "initial";
            for (layer, 0..) |text, i| {
                if (eql(u8, text, "initial")) {
                    if (i == 1 and !eql(u8, layer[2], "initial")) try out.append(a, "0% 0%");
                    continue;
                }
                if (i == 2) try out.append(a, "/");
                try out.append(a, text);
            }
            if (out.items.len == 0) try out.append(a, "none");
        } else {
            // The property comes first and what is only for discrete ones last.
            if (shorthand.form == .transition) std.mem.swap([]const u8, &layer[0], &layer[4]);
            for (layer[0..lists], 0..) |text, i| {
                if (shorthand.form == .transition) {
                    // The first of two times is the duration.
                    const skipped = ([_][]const u8{ "all", if (eql(u8, layer[3], "0s")) "0s" else "", "ease", "0s", "normal" })[i];
                    if (eql(u8, text, skipped)) continue;
                }
                try out.append(a, text);
            }
        }
        try layers.append(a, if (out.items.len == 0) "all" else try std.mem.join(a, " ", out.items));
    }
    for (rests[0..lists]) |rest| if (rest != null) return null;
    return try std.mem.join(a, ", ", layers.items);
}
