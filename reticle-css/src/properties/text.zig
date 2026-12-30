const std = @import("std");
const grammar = @import("grammar.zig");
const color_mod = @import("../color.zig");
const length_value = @import("../length_value.zig");
const source_text = @import("../source_text.zig");

const Property = grammar.Property;
const PropertyDecl = grammar.PropertyDecl;
const matchesAnyIgnoreCase = source_text.matchesAnyIgnoreCase;

const decorations = [_][]const u8{ "text-decoration-line", "text-decoration-style", "text-decoration-color", "text-decoration-thickness" };
const list_styles = [_][]const u8{ "list-style-position", "list-style-image", "list-style-type" };

pub const properties = [_]Property{
    .{ .name = "color", .supports = grammar.colorValue, .kind = .color, .inherited = true, .initial = "black" },
    .{ .name = "caret-color", .supports = grammar.keywordOr(&.{"auto"}, grammar.colorValue), .kind = .color, .inherited = true, .initial = "currentcolor" },
    .{ .name = "color-scheme", .supports = grammar.anyValue, .kind = .keyword, .inherited = true, .initial = "normal" },
    .{ .name = "text-align", .supports = grammar.keywords(&.{ "left", "right", "center", "justify", "start", "end" }), .kind = .keyword, .inherited = true, .initial = "start" },
    .{ .name = "text-indent", .supports = grammar.lengthValue, .kind = .length, .inherited = true, .initial = "0px" },
    .{ .name = "letter-spacing", .supports = grammar.lengthValue, .kind = .length, .inherited = true, .initial = "normal" },
    .{ .name = "word-spacing", .supports = grammar.lengthValue, .kind = .length, .inherited = true, .initial = "0px" },
    .{ .name = "tab-size", .supports = grammar.numberValue, .kind = .length, .inherited = true, .initial = "8" },
    .{ .name = "line-height", .supports = grammar.numberValue, .kind = .line_height, .inherited = true, .initial = "normal" },
    .{ .name = "text-decoration", .supports = grammar.anyValue, .expand = expandTextDecoration, .longhands = &decorations, .join = .decoration },
    .{ .name = "text-decoration-line", .supports = supportsDecorationLine, .kind = .decoration_line, .initial = "none" },
    .{ .name = "text-decoration-style", .supports = grammar.keywords(&.{ "solid", "double", "dotted", "dashed", "wavy" }), .kind = .keyword, .initial = "solid" },
    .{ .name = "text-decoration-color", .supports = grammar.colorValue, .kind = .color, .initial = "currentcolor" },
    .{ .name = "text-decoration-thickness", .supports = grammar.lengthValue, .kind = .length, .initial = "auto" },
    .{ .name = "text-overflow", .supports = grammar.anyValue, .kind = .keyword, .initial = "clip" },
    .{ .name = "text-shadow", .supports = grammar.anyValue, .kind = .shadow, .initial = "none" },
    .{ .name = "text-transform", .supports = grammar.anyValue, .kind = .keyword, .inherited = true, .initial = "none" },
    .{ .name = "white-space", .supports = grammar.anyValue, .kind = .keyword, .inherited = true, .initial = "normal" },
    .{ .name = "word-break", .supports = grammar.anyValue, .kind = .keyword, .inherited = true, .initial = "normal" },
    .{ .name = "overflow-wrap", .supports = grammar.anyValue, .kind = .keyword, .inherited = true, .initial = "normal" },
    .{ .name = "vertical-align", .supports = grammar.anyValue, .kind = .length, .initial = "baseline" },
    .{ .name = "content", .supports = grammar.anyValue, .initial = "normal" },
    .{ .name = "counter-increment", .supports = grammar.anyValue, .initial = "none" },
    .{ .name = "counter-reset", .supports = grammar.anyValue, .initial = "none" },
    .{ .name = "counter-set", .supports = grammar.anyValue, .initial = "none" },
    .{ .name = "quotes", .supports = grammar.anyValue, .inherited = true, .initial = "auto" },
    .{ .name = "list-style", .supports = grammar.anyValue, .expand = expandListStyle, .longhands = &list_styles, .join = .list },
    .{ .name = "list-style-image", .supports = grammar.anyValue, .kind = .image, .inherited = true, .initial = "none" },
    .{ .name = "list-style-position", .supports = grammar.keywords(&.{ "inside", "outside" }), .kind = .keyword, .inherited = true, .initial = "outside" },
    .{ .name = "list-style-type", .supports = grammar.anyValue, .inherited = true, .initial = "disc" },
    .{ .name = "border-collapse", .supports = grammar.keywords(&.{ "separate", "collapse" }), .kind = .keyword, .inherited = true, .initial = "separate" },
    .{ .name = "border-spacing", .supports = grammar.lengthsValue, .kind = .length_pair, .inherited = true, .initial = "0px" },
    .{ .name = "caption-side", .supports = grammar.keywords(&.{ "top", "bottom" }), .kind = .keyword, .inherited = true, .initial = "top" },
    .{ .name = "empty-cells", .supports = grammar.keywords(&.{ "show", "hide" }), .kind = .keyword, .inherited = true, .initial = "show" },
    .{ .name = "table-layout", .supports = grammar.keywords(&.{ "auto", "fixed" }), .kind = .keyword, .initial = "auto" },
};

/// The lines of a decoration, in the order in which they are written.
pub const DecorationLines = packed struct(u4) {
    underline: bool = false,
    overline: bool = false,
    @"line-through": bool = false,
    blink: bool = false,
};

const other_decoration_lines = [_][]const u8{ "none", "spelling-error", "grammar-error" };

fn isDecorationLine(word: []const u8) bool {
    return matchesAnyIgnoreCase(word, std.meta.fieldNames(DecorationLines)) or matchesAnyIgnoreCase(word, &other_decoration_lines);
}

/// Null unless every line is named once.
pub fn decorationLines(value: []const u8) ?DecorationLines {
    var lines: DecorationLines = .{};
    var words = std.mem.tokenizeAny(u8, value, " \t\r\n\x0c");
    next: while (words.next()) |word| {
        inline for (comptime std.meta.fieldNames(DecorationLines)) |name| {
            if (std.ascii.eqlIgnoreCase(word, name)) {
                if (@field(lines, name)) return null;
                @field(lines, name) = true;
                continue :next;
            }
        }
        return null;
    }
    return if (@as(u4, @bitCast(lines)) == 0) null else lines;
}

fn supportsDecorationLine(value: []const u8) bool {
    return grammar.isCssWideKeyword(value) or grammar.isVarRef(value) or
        matchesAnyIgnoreCase(value, &other_decoration_lines) or decorationLines(value) != null;
}

fn expandTextDecoration(allocator: std.mem.Allocator, value: []const u8) std.mem.Allocator.Error!?[]PropertyDecl {
    const toks = try grammar.splitValueTokens(allocator, value);
    defer allocator.free(toks);
    if (toks.len == 0) return null;

    var values = [_]?[]const u8{ null, null, null, null };
    for (toks) |t| {
        const part: usize = if (isDecorationLine(t))
            0
        else if (matchesAnyIgnoreCase(t, &.{ "solid", "double", "dotted", "dashed", "wavy" }))
            1
        else if (color_mod.parseColor(t) != null)
            2
        else if (matchesAnyIgnoreCase(t, &.{ "auto", "from-font" }) or length_value.parseLength(t) != null)
            3
        else
            return null;
        if (values[part]) |known| {
            if (part != 0) return null;
            // Up to the last line, with whatever stands in between.
            const start = @intFromPtr(known.ptr) - @intFromPtr(value.ptr);
            values[0] = value[start .. @intFromPtr(t.ptr) + t.len - @intFromPtr(value.ptr)];
        } else values[part] = t;
    }
    if (values[0]) |line| if (!supportsDecorationLine(line)) return null;
    return grammar.assign(allocator, &decorations, &.{
        values[0] orelse "none", values[1] orelse "solid", values[2] orelse "currentcolor", values[3] orelse "auto",
    });
}

fn expandListStyle(allocator: std.mem.Allocator, value: []const u8) std.mem.Allocator.Error!?[]PropertyDecl {
    const toks = try grammar.splitValueTokens(allocator, value);
    defer allocator.free(toks);
    if (toks.len == 0 or toks.len > 3) return null;

    var values = [_][]const u8{ "outside", "none", "disc" };
    for (toks) |t| {
        if (matchesAnyIgnoreCase(t, &.{ "inside", "outside" })) {
            values[0] = t;
        } else if (std.ascii.startsWithIgnoreCase(t, "url(") or std.mem.find(u8, t, "gradient(") != null) {
            values[1] = t;
        } else {
            values[2] = t;
        }
    }
    return grammar.assign(allocator, &list_styles, &values);
}
