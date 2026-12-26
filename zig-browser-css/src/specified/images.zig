//! URLs, gradients and other images, and the `linear()` easing, which has stops like them.

const std = @import("std");
const calc = @import("calc.zig");
const color_text = @import("color_text.zig");
const component = @import("component.zig");
const positions = @import("positions.zig");
const syntax = @import("syntax.zig");
const types = @import("types.zig");

const Allocator = std.mem.Allocator;
const Error = Allocator.Error;
const Component = component.Component;
const eql = std.mem.eql;

pub fn url(a: Allocator, c: Component) Error![]const u8 {
    return std.fmt.allocPrint(a, "url({s})", .{try types.quoted(a, c.text)});
}

/// Null when `c` is no image.
pub fn image(a: Allocator, c: Component) Error!?[]const u8 {
    if (c.kind == .url) return try url(a, c);
    if (c.kind != .function) return null;
    const name = if (std.mem.startsWith(u8, c.text, "repeating-")) c.text["repeating-".len..] else c.text;
    if (eql(u8, name, "linear-gradient")) return gradient(a, c, linearShape, lengths);
    if (eql(u8, name, "radial-gradient")) return gradient(a, c, radialShape, lengths);
    if (eql(u8, name, "conic-gradient")) return gradient(a, c, conicShape, angles);
    if (eql(u8, c.text, "image-set") or eql(u8, c.text, "-webkit-image-set")) return imageSet(a, c);
    // The older gradients stay as authored: nothing else says the same.
    if (eql(u8, name, "-webkit-linear-gradient") or eql(u8, name, "-webkit-radial-gradient") or eql(u8, name, "-webkit-gradient") or eql(u8, name, "paint")) {
        return if (c.children.len > 0) try plain(a, c) else null;
    }
    return null;
}

/// A function with single spaces, colours as specified and names as they are.
fn plain(a: Allocator, c: Component) Error![]const u8 {
    var out: std.ArrayList(u8) = .empty;
    try out.print(a, "{s}(", .{c.text});
    for (c.children, 0..) |item, i| {
        if (i > 0 and item.kind != .comma) try out.append(a, ' ');
        if (item.kind == .function and !calc.isMath(item) and try color_text.text(a, item) == null) {
            try out.appendSlice(a, try plain(a, item));
        } else try out.appendSlice(a, try color_text.text(a, item) orelse item.source);
    }
    try out.append(a, ')');
    return out.items;
}

const lengths = syntax.parse("<length-percentage>");
const angles = syntax.parse("<angle-percentage>");

/// The part before the stops, which `shape` writes without what it says by default. It returns null
/// when there is none and takes the whole of `items` otherwise.
fn gradient(a: Allocator, c: Component, comptime shape: fn (Allocator, []const Component) Error!?[]const u8, place: *const syntax.Node) Error!?[]const u8 {
    var parts: std.ArrayList([]const u8) = .empty;
    var rest = c.children;
    var first = true;
    var after_hint = true;
    while (true) : (first = false) {
        const comma = commaIn(rest);
        const items = rest[0..comma];
        if (items.len == 0) return null;
        if (try color_text.text(a, items[0]) != null or try color_text.text(a, items[items.len - 1]) != null) {
            const color_first = try color_text.text(a, items[0]) != null;
            const color = (try color_text.text(a, items[if (color_first) 0 else items.len - 1])).?;
            const places = if (color_first) items[1..] else items[0 .. items.len - 1];
            if (places.len > 2) return null;
            if (places.len == 0) try parts.append(a, color);
            // A stop with two places is two stops.
            for (0..places.len) |i| {
                const text = try syntax.match(a, place, places[i .. i + 1]) orelse return null;
                try parts.append(a, try std.mem.join(a, " ", &.{ color, text }));
            }
            after_hint = false;
        } else if (first) {
            const text = try shape(a, items) orelse return null;
            if (text.len > 0) try parts.append(a, text);
        } else {
            // A hint stands between two stops.
            if (after_hint or comma == rest.len) return null;
            try parts.append(a, try syntax.match(a, place, items) orelse return null);
            after_hint = true;
        }
        if (comma == rest.len) break;
        rest = rest[comma + 1 ..];
    }
    if (after_hint) return null;
    return try std.fmt.allocPrint(a, "{s}({s})", .{ c.text, try std.mem.join(a, ", ", parts.items) });
}

fn commaIn(items: []const Component) usize {
    for (items, 0..) |item, i| if (item.kind == .comma) return i;
    return items.len;
}

/// Takes `in <space>` out of `items`, wherever it stands, and returns the text of it.
fn takeInterpolation(a: Allocator, items: *[]const Component) Error!?[]const u8 {
    const at = for (items.*, 0..) |item, i| {
        if (item.is("in")) break i;
    } else return "";
    var used: usize = 0;
    const text = try color_text.interpolation(a, items.*[at..], "", &used) orelse return null;
    if (at > 0 and at + used < items.len) return null;
    items.* = if (at > 0) items.*[0..at] else items.*[used..];
    return text;
}

const direction = syntax.parse("<zero-angle> | to [ [ left | right ] || [ top | bottom ] ]");

fn linearShape(a: Allocator, all: []const Component) Error!?[]const u8 {
    var items = all;
    const space = try takeInterpolation(a, &items) orelse return null;
    var way: []const u8 = "";
    if (items.len > 0) {
        way = try syntax.match(a, direction, items) orelse return null;
        if (eql(u8, way, "180deg") or eql(u8, way, "to bottom")) way = "";
    }
    return joined(a, &.{ way, space });
}

const extent = "closest-side | closest-corner | farthest-side | farthest-corner";
const circle = syntax.parse("circle || [ " ++ extent ++ " | <length [0,]> ]");
const ellipse = syntax.parse("ellipse || [ " ++ extent ++ " | <length-percentage [0,]>{2} ]");

fn radialShape(a: Allocator, all: []const Component) Error!?[]const u8 {
    var items = all;
    const space = try takeInterpolation(a, &items) orelse return null;
    const at = for (items, 0..) |item, i| {
        if (item.is("at")) break i;
    } else items.len;
    var shape: []const u8 = "";
    if (at > 0) {
        const round = try syntax.match(a, circle, items[0..at]);
        shape = round orelse try syntax.match(a, ellipse, items[0..at]) orelse return null;
        // An ellipse to the farthest corner is the default, and one length can only be a circle's.
        if (std.mem.startsWith(u8, shape, "ellipse")) shape = std.mem.trimStart(u8, shape["ellipse".len..], " ");
        if (std.mem.endsWith(u8, shape, "farthest-corner")) shape = std.mem.trimEnd(u8, shape[0 .. shape.len - "farthest-corner".len], " ");
        if (round != null and shape.len > "circle ".len and
            (std.ascii.isDigit(shape["circle ".len]) or std.mem.endsWith(u8, shape, ")"))) shape = shape["circle ".len..];
    }
    return joined(a, &.{ shape, try atPosition(a, items[at..]) orelse return null, space });
}

/// `at <position>`, or nothing for the centre.
fn atPosition(a: Allocator, items: []const Component) Error!?[]const u8 {
    if (items.len == 0) return "";
    if (items.len == 1) return null;
    var used: usize = 0;
    const text = try positions.position(a, items[1..], &used, false) orelse return null;
    if (used != items.len - 1) return null;
    if (eql(u8, text, "center center") or eql(u8, text, "50% 50%")) return "";
    return try std.fmt.allocPrint(a, "at {s}", .{text});
}

const start = syntax.parse("from <zero-angle>");

fn conicShape(a: Allocator, all: []const Component) Error!?[]const u8 {
    var items = all;
    const space = try takeInterpolation(a, &items) orelse return null;
    var from: []const u8 = "";
    if (items.len > 0 and items[0].is("from")) {
        if (items.len < 2) return null;
        from = try syntax.match(a, start, items[0..2]) orelse return null;
        if (eql(u8, from, "from 0deg")) from = "";
        items = items[2..];
    }
    if (items.len > 0 and !items[0].is("at")) return null;
    return joined(a, &.{ from, try atPosition(a, items) orelse return null, space });
}

fn joined(a: Allocator, texts: []const []const u8) Error!?[]const u8 {
    var out: syntax.Text = .empty;
    for (texts) |text| try syntax.append(a, &out, text);
    return out.items;
}

fn imageSet(a: Allocator, c: Component) Error!?[]const u8 {
    var parts: std.ArrayList([]const u8) = .empty;
    var rest = c.children;
    while (true) {
        const comma = commaIn(rest);
        const items = rest[0..comma];
        if (items.len == 0 or items.len > 3) return null;
        const picture = if (items[0].kind == .string) try url(a, items[0]) else try image(a, items[0]) orelse return null;
        var resolution: []const u8 = "1x";
        var type_of: []const u8 = "";
        for (items[1..], 1..) |item, i| {
            if (item.kind == .dimension and item.number >= 0 and std.meta.eql(calc.typeOfUnit(item.text), calc.Type{ .resolution = 1 })) {
                if (i == 2 and type_of.len == 0) return null;
                resolution = try @import("../serialize.zig").numberWith(a, calc.asF32(item.number), item.text);
            } else if (item.isFunction("type") and item.children.len == 1 and item.children[0].kind == .string and type_of.len == 0) {
                type_of = try std.fmt.allocPrint(a, "type({s})", .{try types.quoted(a, item.children[0].text)});
            } else return null;
        }
        try parts.append(a, (try joined(a, &.{ picture, resolution, type_of })).?);
        if (comma == rest.len) break;
        rest = rest[comma + 1 ..];
    }
    return try std.fmt.allocPrint(a, "image-set({s})", .{try std.mem.join(a, ", ", parts.items)});
}

const output = syntax.parse("<number>");
const input = syntax.parse("<percentage>");

const count = syntax.parse("<integer [1,]>");
const jump = syntax.parse("jump-start | jump-end | jump-none | jump-both | start | end");

/// `steps()`, without the position that it has by default.
pub fn steps(a: Allocator, c: Component) Error!?[]const u8 {
    if (!c.isFunction("steps") or c.children.len == 0) return null;
    const number = try syntax.match(a, count, c.children[0..1]) orelse return null;
    var where: []const u8 = "end";
    if (c.children.len > 1) {
        if (c.children[1].kind != .comma) return null;
        where = try syntax.match(a, jump, c.children[2..]) orelse return null;
    }
    if (eql(u8, where, "end") or eql(u8, where, "jump-end")) return try std.fmt.allocPrint(a, "steps({s})", .{number});
    if (eql(u8, where, "jump-none") and eql(u8, number, "1")) return null;
    return try std.fmt.allocPrint(a, "steps({s}, {s})", .{ number, where });
}

/// `linear()`, where the first and the last stop without a place get theirs.
pub fn linearEasing(a: Allocator, c: Component) Error!?[]const u8 {
    if (!c.isFunction("linear")) return null;
    var stops: std.ArrayList([]const u8) = .empty;
    var rest = c.children;
    var first = true;
    while (true) : (first = false) {
        const comma = commaIn(rest);
        const items = rest[0..comma];
        const last = comma == rest.len;
        if (items.len == 0 or items.len > 3 or (first and last)) return null;
        const at: usize = if (items[0].kind == .percentage) items.len - 1 else 0;
        const value = try syntax.match(a, output, items[at .. at + 1]) orelse return null;
        const places = if (at == 0) items[1..] else items[0 .. items.len - 1];
        if (places.len == 0) {
            try stops.append(a, if (first or last) try std.fmt.allocPrint(a, "{s} {s}", .{ value, if (first) "0%" else "100%" }) else value);
        }
        for (0..places.len) |i| {
            const text = try syntax.match(a, input, places[i .. i + 1]) orelse return null;
            try stops.append(a, try std.fmt.allocPrint(a, "{s} {s}", .{ value, text }));
        }
        if (last) break;
        rest = rest[comma + 1 ..];
    }
    return try std.fmt.allocPrint(a, "linear({s})", .{try std.mem.join(a, ", ", stops.items)});
}
