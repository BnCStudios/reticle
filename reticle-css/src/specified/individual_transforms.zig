//! The values of `translate`, `rotate` and `scale`, without what goes without saying.

const std = @import("std");
const calc = @import("calc.zig");
const component = @import("component.zig");
const computed_math = @import("../computed_math.zig");
const grammars = @import("grammars.zig");
const length_value = @import("../length_value.zig");
const syntax = @import("syntax.zig");

const Allocator = std.mem.Allocator;
const Error = Allocator.Error;
const Component = component.Component;
const eql = std.mem.eql;

const factor = syntax.parse("<share>");

pub fn scale(a: Allocator, items: []const Component, used: *usize) Error!?[]const u8 {
    var factors: [3][]const u8 = undefined;
    var count: usize = 0;
    while (count < @min(items.len, 3)) : (count += 1) factors[count] = try syntax.match(a, factor, items[count..][0..1]) orelse break;
    if (count == 0) return null;
    used.* = count;
    if (count == 3 and eql(u8, factors[2], "1")) count = 2;
    if (count == 2 and eql(u8, factors[0], factors[1])) count = 1;
    return try std.mem.join(a, " ", factors[0..count]);
}

const angle = syntax.parse("<angle>");
const axis = syntax.parse("x | y | z | <number>{3}");

pub fn rotation(a: Allocator, items: []const Component, used: *usize) Error!?[]const u8 {
    var axis_text: syntax.Text = .empty;
    const before = try syntax.matchPrefix(a, axis, items, 0, &axis_text);
    const at = before orelse 0;
    if (at == items.len) return null;
    const turn = try syntax.match(a, angle, items[at..][0..1]) orelse return null;
    used.* = at + 1;
    if (before == null) used.* = try syntax.matchPrefix(a, axis, items, 1, &axis_text) orelse {
        used.* = 1;
        return turn;
    };
    const text = axis_text.items;
    if (eql(u8, text, "z") or eql(u8, text, "0 0 1")) return turn;
    const short = if (eql(u8, text, "1 0 0")) "x" else if (eql(u8, text, "0 1 0")) "y" else text;
    return try std.mem.join(a, " ", &.{ short, turn });
}

const share = syntax.parse("<length-percentage>");
const depth = syntax.parse("<length>");

pub fn translation(a: Allocator, items: []const Component, used: *usize) Error!?[]const u8 {
    var parts: [3][]const u8 = undefined;
    var count: usize = 0;
    while (count < @min(items.len, 3)) : (count += 1) parts[count] = try syntax.match(a, if (count < 2) share else depth, items[count..][0..1]) orelse break;
    if (count == 0) return null;
    used.* = count;
    while (count > 1 and eql(u8, parts[count - 1], "0px")) count -= 1;
    return try std.mem.join(a, " ", parts[0..count]);
}

/// The computed value of `property`, or null when `raw` is not valid for it.
pub fn computed(a: Allocator, property: []const u8, raw: []const u8, ctx: length_value.LengthContext) Error!?[]const u8 {
    const items = try component.parse(a, raw) orelse return null;
    const in_pixels = try a.dupe(Component, items);
    for (in_pixels) |*item| if (item.kind == .dimension) {
        if (computed_math.pixelsPer(item.text, ctx)) |px| {
            item.number *= px;
            item.text = "px";
        } else if (length_value.parseLength(item.source)) |known| {
            item.number = known.toPx(ctx);
            item.text = "px";
        } else if (calc.degrees(item.number, item.text)) |known| {
            item.number = known;
            item.text = "deg";
        }
    };
    return syntax.match(a, grammars.of(property), in_pixels);
}
