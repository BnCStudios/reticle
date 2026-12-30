//! Names that authors choose, font families, generated content, grid areas and `display`.

const std = @import("std");
const component = @import("component.zig");
const grammar = @import("../properties/grammar.zig");
const images = @import("images.zig");
const serialize = @import("../serialize.zig");
const types = @import("types.zig");

const Allocator = std.mem.Allocator;
const Error = Allocator.Error;
const Component = component.Component;

/// An identifier that is none of `reserved`, nor a keyword of every property.
pub fn custom(a: Allocator, c: Component, reserved: []const []const u8) Error!?[]const u8 {
    if (c.kind != .ident or c.isAny(reserved) or grammar.isCssWideKeyword(c.text) or c.is("default")) return null;
    var out: std.ArrayList(u8) = .empty;
    try component.appendIdent(a, &out, c.text);
    return out.items;
}

/// A string, or identifiers with spaces in between.
pub fn family(a: Allocator, items: []const Component, used: *usize) Error!?[]const u8 {
    if (items[0].kind == .string) return try serialize.familyName(a, items[0].text, true);
    var words: std.ArrayList([]const u8) = .empty;
    for (items) |item| {
        if (item.kind != .ident) break;
        try words.append(a, item.text);
    }
    if (words.items.len == 0) return null;
    if (words.items.len == 1 and (grammar.isCssWideKeyword(words.items[0]) or items[0].is("default"))) return null;
    used.* = words.items.len;
    return try serialize.familyName(a, try std.mem.join(a, " ", words.items), false);
}

/// One item of `content`.
pub fn contentPart(a: Allocator, c: Component) Error!?[]const u8 {
    if (c.kind == .string) return try types.quoted(a, c.text);
    if (c.isAny(&.{ "open-quote", "close-quote", "no-open-quote", "no-close-quote" })) return try std.ascii.allocLowerString(a, c.text);
    if (c.isFunction("attr")) {
        if (c.children.len == 0 or c.children[0].kind != .ident) return null;
        var out: std.ArrayList(u8) = .empty;
        try out.appendSlice(a, "attr(");
        try component.appendIdent(a, &out, c.children[0].text);
        if (c.children.len > 1) {
            if (c.children.len != 3 or c.children[1].kind != .comma or c.children[2].kind != .string) return null;
            try out.print(a, ", {s}", .{try types.quoted(a, c.children[2].text)});
        }
        try out.append(a, ')');
        return out.items;
    }
    const counters = c.isFunction("counters");
    if (!counters and !c.isFunction("counter")) return images.image(a, c);
    var parts: std.ArrayList([]const u8) = .empty;
    for (c.children, 0..) |item, i| {
        if (i % 2 == 1) {
            if (item.kind != .comma) return null;
            continue;
        }
        if (counters and i == 2) {
            if (item.kind != .string) return null;
            try parts.append(a, try types.quoted(a, item.text));
        } else try parts.append(a, try custom(a, item, &.{"none"}) orelse return null);
    }
    const names = @as(usize, 1) + @intFromBool(counters);
    if (c.children.len % 2 == 0 or parts.items.len < names or parts.items.len > names + 1) return null;
    if (parts.items.len > names and std.ascii.eqlIgnoreCase(parts.items[names], "decimal")) _ = parts.pop();
    return try std.fmt.allocPrint(a, "{s}({s})", .{ c.text, try std.mem.join(a, ", ", parts.items) });
}

/// Strings with as many names each, where every name fills a rectangle.
pub fn gridAreas(a: Allocator, items: []const Component, used: *usize) Error!?[]const u8 {
    const Area = struct { top: usize, bottom: usize, left: usize, right: usize, cells: usize };
    var areas: std.StringHashMapUnmanaged(Area) = .empty;
    var out: std.ArrayList(u8) = .empty;
    var width: usize = 0;
    var row: usize = 0;
    while (row < items.len and items[row].kind == .string) : (row += 1) {
        var names: std.ArrayList([]const u8) = .empty;
        var words = std.mem.tokenizeAny(u8, items[row].text, " \t\r\n\x0c");
        while (words.next()) |word| {
            const empty = std.mem.trimStart(u8, word, ".").len == 0;
            const at = names.items.len;
            try names.append(a, if (empty) "." else word);
            if (empty) continue;
            const parsed = try component.parse(a, word) orelse return null;
            if (parsed.len != 1 or parsed[0].kind != .ident) return null;
            const known = try areas.getOrPut(a, word);
            if (!known.found_existing) known.value_ptr.* = .{ .top = row, .bottom = row, .left = at, .right = at, .cells = 0 };
            const area = known.value_ptr;
            area.bottom = row;
            area.left = @min(area.left, at);
            area.right = @max(area.right, at);
            area.cells += 1;
        }
        if (names.items.len == 0 or (row > 0 and names.items.len != width)) return null;
        width = names.items.len;
        if (row > 0) try out.append(a, ' ');
        try serialize.appendString(a, &out, try std.mem.join(a, " ", names.items));
    }
    if (row == 0) return null;
    var known = areas.valueIterator();
    while (known.next()) |area| {
        if (area.cells != (area.bottom - area.top + 1) * (area.right - area.left + 1)) return null;
    }
    used.* = row;
    return out.items;
}

/// An outer and an inner display type and perhaps `list-item`, as the one keyword that means the
/// same where there is one.
pub fn displayPair(items: []const Component, used: *usize) ?[]const u8 {
    const inner_types = [_][3][]const u8{
        .{ "flow", "block", "inline" },
        .{ "flow-root", "flow-root", "inline-block" },
        .{ "table", "table", "inline-table" },
        .{ "flex", "flex", "inline-flex" },
        .{ "grid", "grid", "inline-grid" },
        .{ "ruby", "block ruby", "ruby" },
        .{ "math", "block math", "math" },
    };
    var outer: ?usize = null;
    var inner: ?[3][]const u8 = null;
    var is_list_item = false;
    var count: usize = 0;
    next: while (count < items.len) : (count += 1) {
        const word = items[count];
        if (word.is("block") or word.is("inline")) {
            if (outer != null) return null;
            outer = if (word.is("block")) 1 else 2;
        } else if (word.is("list-item")) {
            if (is_list_item) return null;
            is_list_item = true;
        } else {
            for (inner_types) |names| if (word.is(names[0])) {
                if (inner != null) return null;
                inner = names;
                continue :next;
            };
            break;
        }
    }
    used.* = count;
    if (count < 2 and !(count == 1 and items[0].is("flow"))) return null;
    if (!is_list_item) return (inner orelse return null)[outer orelse 1];
    const root = if (inner) |names| std.mem.eql(u8, names[0], "flow-root") else false;
    if (inner != null and !root and !std.mem.eql(u8, inner.?[0], "flow")) return null;
    if (outer == 2) return if (root) "inline flow-root list-item" else "inline list-item";
    return if (root) "flow-root list-item" else "list-item";
}
