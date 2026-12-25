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
    .{ .name = "background-image", .supports = grammar.anyValue, .kind = .image, .initial = "none" },
    .{ .name = "background-size", .supports = grammar.anyValue, .kind = .background_size, .initial = "auto" },
    .{ .name = "background-position", .supports = grammar.anyValue, .kind = .background_position, .initial = "0% 0%" },
    .{ .name = "background-repeat", .supports = grammar.anyValue, .kind = .background_repeat, .initial = "repeat" },
    .{ .name = "background-attachment", .supports = grammar.keywords(&attachments), .kind = .background_keyword, .initial = "scroll" },
    .{ .name = "background-origin", .supports = grammar.keywords(&boxes), .kind = .background_keyword, .initial = "padding-box" },
    .{ .name = "background-clip", .supports = grammar.keywordOr(&.{"text"}, grammar.keywords(&boxes)), .kind = .background_keyword, .initial = "border-box" },
};

const attachments = [_][]const u8{ "scroll", "fixed", "local" };
const boxes = [_][]const u8{ "border-box", "padding-box", "content-box" };

const initial = [_][]const u8{ "transparent", "none", "0% 0%", "auto", "repeat", "scroll", "padding-box", "border-box" };
const repeats = [_][]const u8{ "repeat", "no-repeat", "space", "round" };
const edges = [_][]const u8{ "left", "right", "top", "bottom", "center" };

/// One list for each longhand, with as many values as there are layers. Only the last layer has a
/// colour.
fn expandBackground(allocator: std.mem.Allocator, value: []const u8) std.mem.Allocator.Error!?[]PropertyDecl {
    var lists: [initial.len]std.ArrayList(u8) = @splat(.empty);
    defer for (&lists) |*list| list.deinit(allocator);
    var values = initial;
    var rest = value;
    var first = true;
    while (true) : (first = false) {
        const comma = source_text.findTopLevelComma(rest);
        const layer = try layerValues(allocator, if (comma) |c| rest[0..c] else rest) orelse return null;
        if (first and comma == null) {
            for (&values, layer) |*to, from| to.* = from orelse to.*;
            return grammar.assign(allocator, &longhands, &values);
        }
        if (comma != null and layer[0] != null) return null;
        for (lists[1..], layer[1..], initial[1..]) |*list, part, default| {
            if (!first) try list.appendSlice(allocator, ", ");
            try list.appendSlice(allocator, part orelse default);
        }
        if (comma == null) values[0] = layer[0] orelse initial[0];
        rest = rest[(comma orelse break) + 1 ..];
    }
    for (values[1..], lists[1..]) |*to, *list| to.* = try list.toOwnedSlice(allocator);
    return grammar.assign(allocator, &longhands, &values);
}

/// The parts that a layer gives, or null when it is not valid.
fn layerValues(allocator: std.mem.Allocator, layer: []const u8) std.mem.Allocator.Error!?[initial.len]?[]const u8 {
    var parts: [initial.len]?[]const u8 = @splat(null);
    const slash = topLevelSlash(layer);
    const before = try splitValueTokens(allocator, if (slash) |at| layer[0..at] else layer);
    defer allocator.free(before);
    if (before.len == 0) return null;
    var at: usize = 0;
    while (at < before.len) if (!takePart(&parts, layer, before, &at)) return null;
    if (slash) |place| {
        const position = parts[2] orelse return null;
        const last = before[before.len - 1];
        if (position.ptr + position.len != last.ptr + last.len) return null;
        if (topLevelSlash(layer[place + 1 ..]) != null) return null;
        const after = try splitValueTokens(allocator, layer[place + 1 ..]);
        defer allocator.free(after);
        if (after.len == 0) return null;
        at = 1;
        if (!matchesAnyIgnoreCase(after[0], &.{ "cover", "contain" })) {
            if (!isSize(after[0])) return null;
            if (after.len > 1 and isSize(after[1])) at = 2;
        }
        parts[3] = span(layer, after[0..at]);
        while (at < after.len) if (!takePart(&parts, layer, after, &at)) return null;
    }
    return parts;
}

fn takePart(parts: *[initial.len]?[]const u8, layer: []const u8, toks: []const []const u8, at: *usize) bool {
    const t = toks[at.*];
    const from = at.*;
    at.* += 1;
    if (std.ascii.eqlIgnoreCase(t, "none") or isImage(t)) return set(&parts[1], t);
    if (isOffset(t)) {
        while (at.* < toks.len and at.* - from < 4 and isOffset(toks[at.*])) at.* += 1;
        return set(&parts[2], span(layer, toks[from..at.*]));
    }
    if (matchesAnyIgnoreCase(t, &.{ "repeat-x", "repeat-y" })) return set(&parts[4], t);
    if (matchesAnyIgnoreCase(t, &repeats)) {
        if (at.* < toks.len and matchesAnyIgnoreCase(toks[at.*], &repeats)) at.* += 1;
        return set(&parts[4], span(layer, toks[from..at.*]));
    }
    if (matchesAnyIgnoreCase(t, &attachments)) return set(&parts[5], t);
    // One box is for both, and of two the first is the origin.
    if (matchesAnyIgnoreCase(t, &boxes)) {
        if (parts[6] == null) {
            parts[6] = t;
            if (parts[7] == null) parts[7] = t;
            return true;
        }
        if (parts[7].?.ptr != parts[6].?.ptr) return false;
        parts[7] = t;
        return true;
    }
    if (std.ascii.eqlIgnoreCase(t, "text")) {
        if (parts[7] != null and (parts[6] == null or parts[7].?.ptr != parts[6].?.ptr)) return false;
        parts[7] = t;
        return true;
    }
    return color_mod.parseColor(t) != null and set(&parts[0], t);
}

fn set(part: *?[]const u8, value: []const u8) bool {
    if (part.* != null) return false;
    part.* = value;
    return true;
}

/// The text from the first of `toks` to the last. All of them are in `text`.
fn span(text: []const u8, toks: []const []const u8) []const u8 {
    const last = toks[toks.len - 1];
    return text[@intFromPtr(toks[0].ptr) - @intFromPtr(text.ptr) .. @intFromPtr(last.ptr) + last.len - @intFromPtr(text.ptr)];
}

fn isOffset(t: []const u8) bool {
    return matchesAnyIgnoreCase(t, &edges) or isLength(t);
}

fn isSize(t: []const u8) bool {
    return std.ascii.eqlIgnoreCase(t, "auto") or isLength(t);
}

/// Also with a unit that the engine does not know, which must not cost the rest of the background.
fn isLength(t: []const u8) bool {
    return std.ascii.isDigit(t[0]) or std.mem.findScalar(u8, "+-.", t[0]) != null or length_value.parseLength(t) != null;
}

fn isImage(t: []const u8) bool {
    if (t[t.len - 1] != ')') return false;
    const open = std.mem.findScalar(u8, t, '(') orelse return false;
    return matchesAnyIgnoreCase(t[0..open], &.{ "url", "image-set", "-webkit-image-set" }) or
        std.ascii.endsWithIgnoreCase(t[0..open], "gradient");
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
