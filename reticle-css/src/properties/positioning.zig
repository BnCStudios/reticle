const std = @import("std");
const lengths = @import("../length_value.zig");

pub fn clipRect(raw: []const u8) ?[4]?lengths.Length {
    const ws = " \t\n\r\x0c";
    const s = std.mem.trim(u8, raw, ws);
    if (s.len < 6 or !std.ascii.eqlIgnoreCase(s[0..5], "rect(") or s[s.len - 1] != ')') return null;
    const body = s[5 .. s.len - 1];
    const source = @import("../source_text.zig");
    const comma = source.findTopLevelComma(body) != null;
    var parts: source.ListItems = .{ .text = body };
    var rest = std.mem.trim(u8, body, ws);
    var result: [4]?lengths.Length = @splat(null);
    for (&result) |*edge| {
        const part = if (comma) parts.next() orelse return null else blk: {
            var end: usize = 0;
            while (end < rest.len and !std.ascii.isWhitespace(rest[end])) : (end += 1) {
                if (rest[end] == '(') end = source.findBalancedParen(rest, end) orelse return null;
            }
            const token = rest[0..end];
            rest = std.mem.trimStart(u8, rest[end..], ws);
            break :blk token;
        };
        if (std.ascii.eqlIgnoreCase(part, "auto")) continue;
        const length = lengths.parseLength(part) orelse return null;
        if (length.dependsOnPercentage()) return null;
        edge.* = length;
    }
    if (if (comma) parts.next() != null else rest.len != 0) return null;
    return result;
}

fn supportsClip(value: []const u8) bool {
    return grammar.keywords(&.{"auto"})(value) or clipRect(value) != null;
}

const grammar = @import("grammar.zig");

const Property = grammar.Property;

const overflow = grammar.keywords(&.{ "visible", "hidden", "scroll", "auto", "clip" });
const insets = [4][]const u8{ "top", "right", "bottom", "left" };
const overflows = [2][]const u8{ "overflow-x", "overflow-y" };

pub const properties = [_]Property{
    .{ .name = "display", .supports = grammar.keywords(&.{
        "block",              "inline",             "inline-block",  "flex",         "inline-flex",
        "grid",               "inline-grid",        "none",          "table",        "table-row",
        "table-cell",         "list-item",          "contents",      "flow-root",    "inline-table",
        "table-header-group", "table-footer-group", "table-caption", "table-column", "table-column-group",
        "table-row-group",
    }), .kind = .keyword, .initial = "inline" },
    .{ .name = "clip", .supports = supportsClip, .kind = .keyword, .initial = "auto" },
    .{ .name = "position", .supports = grammar.keywords(&.{ "static", "relative", "absolute", "fixed", "sticky" }), .kind = .keyword, .initial = "static" },
    .{ .name = "inset", .supports = grammar.lengthsValue, .expand = grammar.expandSides(insets), .longhands = &insets, .join = .box },
    .{ .name = "top", .supports = grammar.lengthValue, .kind = .length, .initial = "auto" },
    .{ .name = "right", .supports = grammar.lengthValue, .kind = .length, .initial = "auto" },
    .{ .name = "bottom", .supports = grammar.lengthValue, .kind = .length, .initial = "auto" },
    .{ .name = "left", .supports = grammar.lengthValue, .kind = .length, .initial = "auto" },
    .{ .name = "z-index", .supports = grammar.numberValue, .kind = .integer, .initial = "auto" },
    .{ .name = "float", .supports = grammar.anyValue, .kind = .keyword, .initial = "none" },
    .{ .name = "clear", .supports = grammar.anyValue, .kind = .keyword, .initial = "none" },
    .{ .name = "overflow", .supports = overflow, .expand = grammar.expandPair(overflows), .longhands = &overflows, .join = .pair },
    .{ .name = "overflow-x", .supports = overflow, .kind = .keyword, .initial = "visible" },
    .{ .name = "overflow-y", .supports = overflow, .kind = .keyword, .initial = "visible" },
    .{ .name = "visibility", .supports = grammar.keywords(&.{ "visible", "hidden", "collapse" }), .kind = .keyword, .inherited = true, .initial = "visible" },
};

test "clip accepts CSS-wide keywords and splits only outside functions" {
    try std.testing.expect(supportsClip("inherit"));
    try std.testing.expect(supportsClip("rect(calc(1px + 2px) 15px 15px 0)"));
    try std.testing.expect(supportsClip("rect(min(1px, 2px),15px,15px,0)"));
}
