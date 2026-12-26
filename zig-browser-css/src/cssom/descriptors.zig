//! What `@font-face`, `@counter-style` and other rules declare that is not a property.

const std = @import("std");
const block = @import("../specified/block.zig");
const component = @import("../specified/component.zig");
const conditions = @import("conditions.zig");
const grammars = @import("../specified/grammars.zig");
const images = @import("../specified/images.zig");
const rules = @import("rules.zig");
const serialize = @import("../serialize.zig");
const specified = @import("../specified/specified.zig");
const syntax = @import("../specified/syntax.zig");

const Allocator = std.mem.Allocator;
const Error = Allocator.Error;
const Component = component.Component;
const eql = std.mem.eql;

const Reading = union(enum) {
    syntax: *const syntax.Node,
    /// Like the property of this name.
    property: []const u8,
    font_sources,
    unicode_range,
    /// As authored.
    raw,
    integers,
};

const Entry = struct { []const u8, Reading };

fn like(comptime text: []const u8) Reading {
    return .{ .syntax = syntax.parse(text) };
}

const symbol = "[ <string> | <image> | <custom-ident> ]";
const metric = like("normal | <percentage [0,]>");

const font_face = [_]Entry{
    .{ "font-family", like("<family>") },
    .{ "src", .font_sources },
    .{ "unicode-range", .unicode_range },
    .{ "font-weight", like("auto | [ normal | bold | <number [1,1000]> ]{1,2}") },
    .{ "font-style", like("auto | normal | italic | [ oblique <angle>{0,2} ]") },
    .{ "font-stretch", like("auto | [ normal | ultra-condensed | extra-condensed | condensed | semi-condensed | semi-expanded | expanded | extra-expanded | ultra-expanded | <percentage [0,]> ]{1,2}") },
    .{ "font-display", like("auto | block | swap | fallback | optional") },
    .{ "ascent-override", metric },
    .{ "descent-override", metric },
    .{ "line-gap-override", metric },
    .{ "size-adjust", like("<percentage [0,]>") },
    .{ "font-feature-settings", .{ .property = "font-feature-settings" } },
    .{ "font-variation-settings", .{ .property = "font-variation-settings" } },
};

const font_palette_values = [_]Entry{
    .{ "font-family", like("<family>#") },
    .{ "base-palette", like("light | dark | <integer [0,]>") },
    .{ "override-colors", like("[ <integer [0,]> <color> ]#") },
};

const property = [_]Entry{
    .{ "syntax", like("<string>") },
    .{ "inherits", like("true | false") },
    .{ "initial-value", .raw },
};

const counter_style = [_]Entry{
    .{ "system", like("cyclic | numeric | alphabetic | symbolic | additive | [ fixed <integer>? ] | [ extends <custom-ident> ]") },
    .{ "symbols", like(symbol ++ "+") },
    .{ "additive-symbols", like("[ <integer [0,]> && " ++ symbol ++ " ]#") },
    .{ "negative", like(symbol ++ "{1,2}") },
    .{ "prefix", like(symbol) },
    .{ "suffix", like(symbol) },
    .{ "range", like("auto | [ [ <integer> | infinite ]{2} ]#") },
    .{ "pad", like("<integer [0,]> && " ++ symbol) },
    .{ "speak-as", like("auto | bullets | numbers | words | spell-out | <custom-ident>") },
    .{ "fallback", like("<custom-ident>") },
};

const view_transition = [_]Entry{
    .{ "navigation", like("auto | none") },
    .{ "types", like("none | <custom-ident>+") },
};

const page = [_]Entry{
    .{ "size", like("auto | <length [0,]>{1,2} | [ [ a5 | a4 | a3 | b5 | b4 | jis-b5 | jis-b4 | letter | legal | ledger ] || [ portrait | landscape ] ]") },
    .{ "page-orientation", like("upright | rotate-left | rotate-right") },
};

fn tableOf(kind: rules.Kind) []const Entry {
    return switch (kind) {
        .font_face => &font_face,
        .font_palette_values => &font_palette_values,
        .property => &property,
        .counter_style => &counter_style,
        .view_transition => &view_transition,
        .page => &page,
        else => &.{},
    };
}

/// The value of a descriptor of such a rule, or null when it is not valid.
pub fn parse(a: Allocator, kind: rules.Kind, name: []const u8, raw: []const u8) Error!?block.Item {
    if (kind == .feature_names) {
        const items = try component.parse(a, raw) orelse return null;
        var own_name: std.ArrayList(u8) = .empty;
        try component.appendIdent(a, &own_name, name);
        return .{ .name = own_name.items, .value = try integers(a, items) orelse return null };
    }
    const own, const reading = for (tableOf(kind)) |entry| {
        if (std.ascii.eqlIgnoreCase(entry[0], name)) break entry;
    } else return null;
    if (reading == .unicode_range) return .{ .name = own, .value = try unicodeRanges(a, raw) orelse return null };
    if (reading == .raw) return .{ .name = own, .value = try specified.customText(a, raw) orelse return null };
    const items = try component.parse(a, raw) orelse return null;
    if (items.len == 0) return null;
    const value = switch (reading) {
        .syntax => |node| try syntax.match(a, node, items),
        .property => |property_name| try syntax.match(a, grammars.of(property_name), items),
        .font_sources => try fontSources(a, items),
        else => unreachable,
    };
    return .{ .name = own, .value = value orelse return null };
}

/// The name of the descriptor if such a rule has one that is called so.
fn known(kind: rules.Kind, name: []const u8) ?[]const u8 {
    for (tableOf(kind)) |entry| if (std.ascii.eqlIgnoreCase(entry[0], name)) return entry[0];
    return null;
}

/// `block.set` for a rule of `kind`.
pub fn set(a: Allocator, kind: rules.Kind, items: []const block.Item, name: []const u8, value: []const u8, important: bool) Error!?[]const block.Item {
    if (known(kind, name) == null) return if (kind.hasDescriptors()) null else block.set(a, items, name, value, important and kind != .keyframe);
    const new = try parse(a, kind, name, value) orelse return null;
    for (items, 0..) |item, i| if (eql(u8, item.name, new.name)) {
        const out = try a.dupe(block.Item, items);
        out[i] = new;
        return out;
    };
    return try std.mem.concat(a, block.Item, &.{ items, &.{new} });
}

/// `block.remove` for a rule of `kind`.
pub fn remove(a: Allocator, kind: rules.Kind, items: []const block.Item, name: []const u8) Error!?[]const block.Item {
    const own = known(kind, name) orelse return if (kind.hasDescriptors()) null else block.remove(a, items, name);
    for (items, 0..) |item, i| {
        if (eql(u8, item.name, own)) return try std.mem.concat(a, block.Item, &.{ items[0..i], items[i + 1 ..] });
    }
    return null;
}

/// `block.get` for a rule of `kind`.
pub fn get(a: Allocator, kind: rules.Kind, items: []const block.Item, name: []const u8) Error![]const u8 {
    const own = known(kind, name) orelse return if (kind.hasDescriptors()) "" else block.get(a, items, name);
    for (items) |item| if (eql(u8, item.name, own)) return item.value;
    return "";
}

fn integers(a: Allocator, items: []const Component) Error!?[]const u8 {
    if (items.len == 0) return null;
    var out: std.ArrayList(u8) = .empty;
    for (items, 0..) |item, i| {
        if (item.kind != .number or !item.is_integer or item.number < 0) return null;
        if (i > 0) try out.append(a, ' ');
        try out.appendSlice(a, try serialize.numberWith(a, @floatCast(item.number), ""));
    }
    return out.items;
}

/// Those that are not valid are left out, but one has to be there.
fn fontSources(a: Allocator, items: []const Component) Error!?[]const u8 {
    var out: std.ArrayList([]const u8) = .empty;
    var start: usize = 0;
    while (start <= items.len) {
        const end = for (items[start..], start..) |item, i| {
            if (item.kind == .comma) break i;
        } else items.len;
        if (try fontSource(a, items[start..end])) |text| try out.append(a, text);
        start = end + 1;
    }
    return if (out.items.len == 0) null else try std.mem.join(a, ", ", out.items);
}

fn fontSource(a: Allocator, items: []const Component) Error!?[]const u8 {
    if (items.len == 0) return null;
    var out: std.ArrayList(u8) = .empty;
    if (items[0].isFunction("local")) {
        var name: std.ArrayList([]const u8) = .empty;
        for (items[0].children) |word| {
            if (word.kind != .ident and (word.kind != .string or items[0].children.len > 1)) return null;
            try name.append(a, word.text);
        }
        if (items.len > 1 or name.items.len == 0) return null;
        try out.appendSlice(a, "local(");
        try serialize.appendString(a, &out, try std.mem.join(a, " ", name.items));
        try out.append(a, ')');
        return out.items;
    }
    if (items[0].kind != .url) return null;
    try out.appendSlice(a, try images.url(a, items[0]));
    var rest = items[1..];
    if (rest.len > 0 and rest[0].isFunction("format")) {
        const format = rest[0].children;
        if (format.len != 1) return null;
        try out.appendSlice(a, " format(");
        if (format[0].kind != .string and format[0].kind != .ident) return null;
        try serialize.appendString(a, &out, format[0].text);
        try out.append(a, ')');
        rest = rest[1..];
    }
    if (rest.len > 0 and rest[0].isFunction("tech")) {
        try out.appendSlice(a, " tech(");
        for (rest[0].children, 0..) |item, i| {
            if (item.kind != @as(component.Kind, if (i % 2 == 0) .ident else .comma)) return null;
            try out.appendSlice(a, if (i % 2 == 0) try std.ascii.allocLowerString(a, item.text) else ", ");
        }
        if (rest[0].children.len % 2 == 0) return null;
        try out.append(a, ')');
        rest = rest[1..];
    }
    return if (rest.len == 0) out.items else null;
}

fn unicodeRanges(a: Allocator, raw: []const u8) Error!?[]const u8 {
    var out: std.ArrayList(u8) = .empty;
    var parts = std.mem.splitScalar(u8, raw, ',');
    while (parts.next()) |part| {
        const first, const last = unicodeRange(conditions.trimmed(part)) orelse return null;
        if (out.items.len > 0) try out.appendSlice(a, ", ");
        try out.print(a, "U+{X}", .{first});
        if (last != first) try out.print(a, "-{X}", .{last});
    }
    return out.items;
}

fn unicodeRange(text: []const u8) ?struct { u32, u32 } {
    if (text.len < 3 or std.ascii.toLower(text[0]) != 'u' or text[1] != '+') return null;
    const body = text[2..];
    var first: u32 = undefined;
    var last: u32 = undefined;
    if (std.mem.findScalar(u8, body, '-')) |dash| {
        first = hex(body[0..dash]) orelse return null;
        last = hex(body[dash + 1 ..]) orelse return null;
    } else {
        const digits = std.mem.trimEnd(u8, body, "?");
        const open = body.len - digits.len;
        if (body.len > 6) return null;
        const start = if (digits.len == 0) 0 else hex(digits) orelse return null;
        const size = @as(u32, 1) << @intCast(4 * open);
        first = start *| size;
        last = first +| (size - 1);
    }
    return if (first <= last and last <= 0x10ffff) .{ first, last } else null;
}

fn hex(digits: []const u8) ?u32 {
    if (digits.len == 0 or digits.len > 6) return null;
    var out: u32 = 0;
    for (digits) |c| out = out * 16 + (std.fmt.charToDigit(c, 16) catch return null);
    return out;
}
