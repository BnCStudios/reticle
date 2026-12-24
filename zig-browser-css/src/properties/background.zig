const std = @import("std");
const grammar = @import("grammar.zig");
const color_mod = @import("../color.zig");
const length_value = @import("../length_value.zig");
const source_text = @import("../source_text.zig");

const Property = grammar.Property;
const PropertyDecl = grammar.PropertyDecl;
const splitValueTokens = grammar.splitValueTokens;
const matchesAnyIgnoreCase = source_text.matchesAnyIgnoreCase;

const longhands = [_][]const u8{ "background-color", "background-image", "background-position", "background-size", "background-repeat", "background-attachment", "background-origin", "background-clip" };

pub const properties = [_]Property{
    .{ .name = "background", .supports = grammar.anyValue, .expand = expandBackground, .longhands = &longhands, .join = .background },
    .{ .name = "background-color", .supports = grammar.colorValue, .kind = .color, .initial = "transparent" },
    .{ .name = "background-image", .supports = grammar.anyValue, .initial = "none" },
    .{ .name = "background-size", .supports = grammar.anyValue, .kind = .background_size, .initial = "auto" },
    .{ .name = "background-position", .supports = grammar.anyValue, .kind = .background_position, .initial = "0% 0%" },
    .{ .name = "background-repeat", .supports = grammar.anyValue, .kind = .background_repeat, .initial = "repeat" },
    .{ .name = "background-attachment", .supports = grammar.keywords(&attachments), .kind = .keyword, .initial = "scroll" },
    .{ .name = "background-origin", .supports = grammar.keywords(&boxes), .kind = .keyword, .initial = "padding-box" },
    .{ .name = "background-clip", .supports = grammar.keywordOr(&.{"text"}, grammar.keywords(&boxes)), .kind = .keyword, .initial = "border-box" },
};

const attachments = [_][]const u8{ "scroll", "fixed", "local" };
const boxes = [_][]const u8{ "border-box", "padding-box", "content-box" };

/// Of several layers only the first gives an image, and the last one gives the colour.
fn expandBackground(allocator: std.mem.Allocator, value: []const u8) std.mem.Allocator.Error!?[]PropertyDecl {
    var values = [_][]const u8{ "transparent", "none", "0% 0%", "auto", "repeat", "scroll", "padding-box", "border-box" };
    var rest = value;
    var first = true;
    while (true) : (first = false) {
        const comma = source_text.findTopLevelComma(rest);
        const layer = source_text.trimCss(if (comma) |c| rest[0..c] else rest);
        const toks = try splitValueTokens(allocator, layer);
        defer allocator.free(toks);
        if (toks.len == 0) return null;
        var box: ?[]const u8 = null;
        var repeat_at: ?usize = null;
        for (toks, 0..) |t, i| {
            if (matchesAnyIgnoreCase(t, &attachments)) {
                if (first) values[5] = t;
            } else if (matchesAnyIgnoreCase(t, &boxes)) {
                // One box is for both, and of two the first is the origin.
                if (first) {
                    if (box == null) values[6] = t;
                    values[7] = t;
                }
                box = t;
            } else if (std.ascii.eqlIgnoreCase(t, "text")) {
                if (first) values[7] = t;
            } else if (matchesAnyIgnoreCase(t, &.{ "repeat", "no-repeat", "repeat-x", "repeat-y", "space", "round" })) {
                const from = repeat_at orelse i;
                if (from + 1 < i) return null;
                const start = @intFromPtr(toks[from].ptr) - @intFromPtr(value.ptr);
                if (first) values[4] = value[start .. @intFromPtr(t.ptr) + t.len - @intFromPtr(value.ptr)];
                repeat_at = from;
            } else if (std.ascii.eqlIgnoreCase(t, "none") or isImage(t)) {
                if (first) values[1] = t;
            } else if (color_mod.parseColor(t) != null) {
                if (comma == null) values[0] = t;
            }
        }
        if (first) {
            const slash = topLevelSlash(layer) orelse layer.len;
            if (positionIn(layer[0..slash], false)) |p| values[2] = p;
            if (slash < layer.len) {
                if (positionIn(layer[slash + 1 ..], true)) |s| values[3] = s;
            }
        }
        rest = rest[(comma orelse break) + 1 ..];
    }
    return grammar.assign(allocator, &longhands, &values);
}

fn isImage(t: []const u8) bool {
    return std.ascii.startsWithIgnoreCase(t, "url(") or
        (t[t.len - 1] == ')' and std.ascii.findIgnoreCase(t, "gradient(") != null);
}

/// The place of a `/` outside parentheses and quotes, which URLs may contain.
fn topLevelSlash(layer: []const u8) ?usize {
    var depth: usize = 0;
    var quote: u8 = 0;
    for (layer, 0..) |c, i| {
        if (quote != 0) {
            if (c == quote) quote = 0;
        } else switch (c) {
            '"', '\'' => quote = c,
            '(' => depth += 1,
            ')' => depth -|= 1,
            '/' => if (depth == 0) return i,
            else => {},
        }
    }
    return null;
}

/// The one or two adjacent positions in `text`, or the sizes that it starts with.
fn positionIn(text: []const u8, leading: bool) ?[]const u8 {
    const words: []const []const u8 = if (leading)
        &.{ "auto", "cover", "contain" }
    else
        &.{ "left", "right", "top", "bottom", "center" };
    var start: ?usize = null;
    var end: usize = 0;
    var i: usize = 0;
    while (i < text.len) {
        if (std.ascii.isWhitespace(text[i])) {
            i += 1;
            continue;
        }
        const from = i;
        var depth: usize = 0;
        while (i < text.len and (depth > 0 or !std.ascii.isWhitespace(text[i]))) : (i += 1) {
            if (text[i] == '(') depth += 1;
            if (text[i] == ')') depth -|= 1;
        }
        const t = text[from..i];
        if (matchesAnyIgnoreCase(t, words) or length_value.parseLength(t) != null) {
            if (start == null) start = from;
            end = i;
        } else if (start != null or leading) break;
    }
    return text[start orelse return null .. end];
}
