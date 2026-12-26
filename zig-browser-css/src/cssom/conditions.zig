//! The conditions of `@media`, `@container` and `@supports` as scripts read them.

const std = @import("std");
const calc = @import("../specified/calc.zig");
const component = @import("../specified/component.zig");
const serialize = @import("../serialize.zig");
const specified = @import("../specified/specified.zig");
const tokenizer = @import("../tokenizer.zig");

const Allocator = std.mem.Allocator;
const Error = Allocator.Error;
const Component = component.Component;
const eql = std.mem.eql;

const no_media = "not all";

/// The media queries of a list. One that is not valid is `not all`.
pub fn mediaList(a: Allocator, text: []const u8) Error![]const []const u8 {
    var out: std.ArrayList([]const u8) = .empty;
    if (try isBlank(a, text)) return out.items;
    var rest = text;
    while (true) {
        const end = commaIn(rest);
        try out.append(a, try mediaQuery(a, rest[0..end]) orelse no_media);
        if (end == rest.len) return out.items;
        rest = rest[end + 1 ..];
    }
}

fn isBlank(a: Allocator, text: []const u8) Error!bool {
    const items = try component.parse(a, text) orelse return false;
    return items.len == 0;
}

/// The place of the next `,` outside brackets, strings and comments.
fn commaIn(text: []const u8) usize {
    var tokens: tokenizer.Tokenizer = .{ .input = text, .max_tokens = std.math.maxInt(usize) };
    var depth: usize = 0;
    while (true) {
        const token = tokens.next() catch unreachable;
        switch (token.kind) {
            .eof => return text.len,
            .function, .lparen, .lbracket, .lbrace => depth += 1,
            .rparen, .rbracket, .rbrace => depth -|= 1,
            .comma => if (depth == 0) return token.start,
            else => {},
        }
    }
}

fn mediaQuery(a: Allocator, text: []const u8) Error!?[]const u8 {
    const items = try component.parse(a, text) orelse return null;
    if (items.len == 0) return null;
    const reader: Reader = .{ .a = a, .kind = .media };
    const with_modifier = items.len > 1 and items[1].kind == .ident and items[0].isAny(&.{ "not", "only" });
    const at: usize = @intFromBool(with_modifier);
    if (items[at].kind != .ident or items[0].is("not") and !with_modifier) return reader.condition(items, true);
    if (items[at].isAny(&.{ "not", "only", "and", "or", "layer" })) return null;

    var out: std.ArrayList(u8) = .empty;
    if (with_modifier) try out.print(a, "{s} ", .{try std.ascii.allocLowerString(a, items[0].text)});
    try component.appendIdent(a, &out, try std.ascii.allocLowerString(a, items[at].text));
    const rest = items[at + 1 ..];
    if (rest.len == 0) return out.items;
    if (!rest[0].is("and")) return null;
    const condition = try reader.condition(rest[1..], false) orelse return null;
    if (eql(u8, out.items, "all")) return condition;
    try out.print(a, " and {s}", .{condition});
    return out.items;
}

pub const Container = struct { name: []const u8, query: []const u8 };

/// What stands between `@container` and its block.
pub fn container(a: Allocator, text: []const u8) Error!?Container {
    const items = try component.parse(a, text) orelse return null;
    if (items.len == 0) return null;
    var out: Container = .{ .name = "", .query = "" };
    var rest = items;
    if (items[0].kind == .ident and !items[0].is("not")) {
        if (items[0].isAny(&.{ "none", "and", "or" })) return null;
        var name: std.ArrayList(u8) = .empty;
        try component.appendIdent(a, &name, items[0].text);
        out.name = name.items;
        rest = items[1..];
    }
    const reader: Reader = .{ .a = a, .kind = .container };
    if (rest.len > 0) out.query = try reader.condition(rest, true) orelse return null;
    return out;
}

/// The condition of `@supports`, which stays as it is but for spaces.
pub fn supports(a: Allocator, text: []const u8) Error!?[]const u8 {
    const items = try component.parse(a, text) orelse return null;
    const reader: Reader = .{ .a = a, .kind = .supports };
    if (try reader.condition(items, true) == null) return null;
    return try specified.withClosers(a, try oneSpace(a, trimmed(text)));
}

pub fn trimmed(text: []const u8) []const u8 {
    return std.mem.trim(u8, text, " \t\r\n\x0c");
}

fn oneSpace(a: Allocator, text: []const u8) Error![]const u8 {
    var tokens: tokenizer.Tokenizer = .{ .input = text, .max_tokens = std.math.maxInt(usize) };
    var out: std.ArrayList(u8) = .empty;
    while (true) {
        const token = tokens.next() catch unreachable;
        switch (token.kind) {
            .eof => return out.items,
            .comment => {},
            .whitespace => try out.append(a, ' '),
            else => try out.appendSlice(a, token.text),
        }
    }
}

const Value = enum { length, ratio, integer, number, resolution, keyword };

const features = std.StaticStringMap(Value).initComptime(blk: {
    const Entry = struct { []const u8, Value };
    const lengths = .{ "width", "height", "device-width", "device-height", "inline-size", "block-size" };
    const keywords = .{
        "orientation",          "hover",                        "any-hover",           "pointer",       "any-pointer",     "prefers-color-scheme", "prefers-reduced-motion",
        "prefers-reduced-data", "prefers-reduced-transparency", "prefers-contrast",    "forced-colors", "inverted-colors", "display-mode",         "update",
        "scan",                 "dynamic-range",                "video-dynamic-range", "color-gamut",   "overflow-block",  "overflow-inline",      "scripting",
        "device-posture",
    };
    const integers = .{ "color", "color-index", "monochrome", "grid", "horizontal-viewport-segments", "vertical-viewport-segments" };
    var out: []const Entry = &.{
        .{ "aspect-ratio", .ratio },
        .{ "device-aspect-ratio", .ratio },
        .{ "resolution", .resolution },
        .{ "-webkit-device-pixel-ratio", .number },
    };
    for (lengths) |name| out = out ++ &[_]Entry{.{ name, .length }};
    for (keywords) |name| out = out ++ &[_]Entry{.{ name, .keyword }};
    for (integers) |name| out = out ++ &[_]Entry{.{ name, .integer }};
    break :blk out;
});

const Name = struct {
    text: []const u8,
    value: Value,
    /// It begins with `min-` or `max-`.
    is_limit: bool,
};

const Reader = struct {
    a: Allocator,
    kind: enum { media, container, supports },

    /// `not X`, or things in brackets with only `and` or only `or` in between.
    fn condition(self: Reader, items: []const Component, can_be_either: bool) Error!?[]const u8 {
        if (items.len == 0) return null;
        if (items[0].is("not")) {
            if (items.len != 2) return null;
            return try std.fmt.allocPrint(self.a, "not {s}", .{try self.inBrackets(items[1]) orelse return null});
        }
        if (items.len % 2 == 0) return null;
        var out: std.ArrayList(u8) = .empty;
        const word = if (items.len > 1) items[1] else items[0];
        const is_or = word.is("or");
        if (items.len > 1 and !word.is("and") and !(is_or and can_be_either)) return null;
        for (items, 0..) |item, i| {
            if (i % 2 == 1) {
                if (!item.is(if (is_or) "or" else "and")) return null;
                try out.appendSlice(self.a, if (is_or) " or " else " and ");
            } else try out.appendSlice(self.a, try self.inBrackets(item) orelse return null);
        }
        return out.items;
    }

    fn inBrackets(self: Reader, item: Component) Error!?[]const u8 {
        if (item.kind == .function) {
            if (self.kind == .container and item.isFunction("style")) {
                const inner = try self.styleQuery(item.children) orelse return null;
                return try std.fmt.allocPrint(self.a, "style({s})", .{inner});
            }
            return item.source;
        }
        if (item.kind != .parens) return null;
        if (self.kind != .supports) if (try self.feature(item.children)) |text| {
            return try std.fmt.allocPrint(self.a, "({s})", .{text});
        };
        if (try self.condition(item.children, true)) |text| return try std.fmt.allocPrint(self.a, "({s})", .{text});
        return item.source;
    }

    fn styleQuery(self: Reader, items: []const Component) Error!?[]const u8 {
        if (items.len == 0) return null;
        if (items[0].kind != .ident or items[0].is("not")) return self.condition(items, true);
        var out: std.ArrayList(u8) = .empty;
        try component.appendIdent(self.a, &out, items[0].text);
        if (items.len == 1) return out.items;
        if (!items[1].isDelim(':')) return null;
        try out.appendSlice(self.a, ": ");
        for (items[2..], 0..) |item, i| {
            if (i > 0 and item.space_before) try out.append(self.a, ' ');
            try out.appendSlice(self.a, item.source);
        }
        return out.items;
    }

    fn feature(self: Reader, items: []const Component) Error!?[]const u8 {
        if (items.len == 0) return null;
        if (items[0].kind == .ident) if (try self.featureName(items[0])) |name| {
            if (items.len == 1) return name.text;
            if (items[1].isDelim(':')) {
                const value = try self.featureValue(name.value, items[2..]) orelse return null;
                return try std.fmt.allocPrint(self.a, "{s}: {s}", .{ name.text, value });
            }
        };
        return self.range(items);
    }

    fn featureName(self: Reader, item: Component) Error!?Name {
        const text = try std.ascii.allocLowerString(self.a, item.text);
        if (features.get(text)) |value| return .{ .text = text, .value = value, .is_limit = false };
        const vendor = "-webkit-";
        const is_vendor = std.mem.startsWith(u8, text, vendor);
        const plain = if (is_vendor) text[vendor.len..] else text;
        if (!std.mem.startsWith(u8, plain, "min-") and !std.mem.startsWith(u8, plain, "max-")) return null;
        const base = if (is_vendor) try std.mem.concat(self.a, u8, &.{ vendor, plain[4..] }) else plain[4..];
        const value = features.get(base) orelse return null;
        return if (value == .keyword or eql(u8, base, "grid")) null else .{ .text = text, .value = value, .is_limit = true };
    }

    /// `width > 1px`, `1px < width` or `1px < width <= 2px`.
    fn range(self: Reader, items: []const Component) Error!?[]const u8 {
        var parts: [3][]const Component = undefined;
        var operators: [2][]const u8 = undefined;
        var count: usize = 0;
        var start: usize = 0;
        var i: usize = 0;
        while (i < items.len) : (i += 1) {
            const item = items[i];
            if (!item.isDelim('<') and !item.isDelim('>') and !item.isDelim('=')) continue;
            if (count == operators.len) return null;
            parts[count] = items[start..i];
            const or_equal = !item.isDelim('=') and i + 1 < items.len and items[i + 1].isDelim('=') and !items[i + 1].space_before;
            operators[count] = if (!or_equal) item.source else if (item.isDelim('<')) "<=" else ">=";
            i += @intFromBool(or_equal);
            count += 1;
            start = i + 1;
        }
        if (count == 0) return null;
        parts[count] = items[start..];
        if (count == 2 and (operators[0][0] == '=' or operators[0][0] != operators[1][0])) return null;
        const at: usize = if (count == 1 and parts[0].len == 1 and parts[0][0].kind == .ident) 0 else 1;
        if (parts[at].len != 1 or parts[at][0].kind != .ident) return null;
        const name = try self.featureName(parts[at][0]) orelse return null;
        if (name.is_limit or name.value == .keyword) return null;
        var out: std.ArrayList(u8) = .empty;
        for (parts[0 .. count + 1], 0..) |part, place| {
            if (place > 0) try out.print(self.a, " {s} ", .{operators[place - 1]});
            try out.appendSlice(self.a, if (place == at) name.text else try self.featureValue(name.value, part) orelse return null);
        }
        return out.items;
    }

    fn featureValue(self: Reader, kind: Value, items: []const Component) Error!?[]const u8 {
        if (items.len == 0) return null;
        if (kind == .ratio) {
            const width = try self.numeric(.{}, items[0]) orelse return null;
            if (items.len == 1) return try std.fmt.allocPrint(self.a, "{s} / 1", .{width});
            if (items.len != 3 or items[1].kind != .slash) return null;
            return try std.fmt.allocPrint(self.a, "{s} / {s}", .{ width, try self.numeric(.{}, items[2]) orelse return null });
        }
        if (items.len != 1) return null;
        const item = items[0];
        return switch (kind) {
            .length => if (item.kind == .number and item.number != 0) null else self.numeric(.{ .length = 1 }, item),
            .resolution => if (item.kind == .number) null else self.numeric(.{ .resolution = 1 }, item),
            .number => self.numeric(.{}, item),
            .integer => if (item.kind == .number and !item.is_integer) null else self.numeric(.{}, item),
            .keyword => if (item.kind == .ident) try std.ascii.allocLowerString(self.a, item.text) else null,
            .ratio => unreachable,
        };
    }

    /// A number alone, or a value of the type.
    fn numeric(self: Reader, wanted: calc.Type, item: Component) Error!?[]const u8 {
        switch (item.kind) {
            .number => return try serialize.numberWith(self.a, calc.asF32(item.number), ""),
            .dimension => {
                const known = calc.typeOfUnit(item.text) orelse return null;
                return if (std.meta.eql(known, wanted)) try serialize.numberWith(self.a, calc.asF32(item.number), item.text) else null;
            },
            .function => {
                if (!calc.isMath(item)) return null;
                const result = try calc.parse(self.a, item, false) orelse return null;
                return if (std.meta.eql(result.type, wanted)) result.text else null;
            },
            else => return null,
        }
    }
};
