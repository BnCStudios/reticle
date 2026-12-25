const std = @import("std");
const grammar = @import("grammar.zig");
const source_text = @import("../source_text.zig");

const Property = grammar.Property;
const PropertyDecl = grammar.PropertyDecl;

const columns = [2][]const u8{ "grid-column-start", "grid-column-end" };
const rows = [2][]const u8{ "grid-row-start", "grid-row-end" };
const area = [4][]const u8{ "grid-row-start", "grid-column-start", "grid-row-end", "grid-column-end" };
const templates = [3][]const u8{ "grid-template-rows", "grid-template-columns", "grid-template-areas" };
const automatic = [3][]const u8{ "grid-auto-flow", "grid-auto-rows", "grid-auto-columns" };
const whole = templates ++ automatic;

pub const properties = [_]Property{
    .{ .name = "grid", .supports = grammar.anyValue, .expand = expandGrid, .longhands = &whole },
    .{ .name = "grid-template", .supports = grammar.anyValue, .expand = expandTemplate, .longhands = &templates },
    .{ .name = "grid-template-areas", .supports = grammar.anyValue, .initial = "none" },
    .{ .name = "grid-template-columns", .supports = grammar.anyValue, .initial = "none" },
    .{ .name = "grid-template-rows", .supports = grammar.anyValue, .initial = "none" },
    .{ .name = "grid-column", .supports = grammar.anyValue, .expand = expandLines(&columns), .longhands = &columns, .join = .lines },
    .{ .name = "grid-row", .supports = grammar.anyValue, .expand = expandLines(&rows), .longhands = &rows, .join = .lines },
    .{ .name = "grid-area", .supports = grammar.anyValue, .expand = expandLines(&area), .longhands = &area, .join = .lines },
    .{ .name = "grid-column-start", .supports = grammar.anyValue, .initial = "auto" },
    .{ .name = "grid-column-end", .supports = grammar.anyValue, .initial = "auto" },
    .{ .name = "grid-row-start", .supports = grammar.anyValue, .initial = "auto" },
    .{ .name = "grid-row-end", .supports = grammar.anyValue, .initial = "auto" },
    .{ .name = "grid-auto-flow", .supports = grammar.anyValue, .kind = .keyword, .initial = "row" },
    .{ .name = "grid-auto-columns", .supports = grammar.anyValue, .initial = "auto" },
    .{ .name = "grid-auto-rows", .supports = grammar.anyValue, .initial = "auto" },
};

/// Values between slashes. A missing one is the name of the line it mirrors, or `auto`.
fn expandLines(comptime longhands: []const []const u8) *const fn (std.mem.Allocator, []const u8) std.mem.Allocator.Error!?[]PropertyDecl {
    return &struct {
        fn expand(allocator: std.mem.Allocator, value: []const u8) std.mem.Allocator.Error!?[]PropertyDecl {
            var values: [longhands.len][]const u8 = undefined;
            var count: usize = 0;
            var parts = std.mem.splitScalar(u8, value, '/');
            while (parts.next()) |part| : (count += 1) {
                if (count == longhands.len) return null;
                values[count] = source_text.trimCss(part);
                if (values[count].len == 0 or std.ascii.eqlIgnoreCase(values[count], "span")) return null;
            }
            for (values[count..], count..) |*v, i| {
                const mirrored = values[if (i >= 2) i - 2 else 0];
                v.* = if (isLineName(mirrored)) mirrored else "auto";
            }
            return grammar.assign(allocator, longhands, &values);
        }
    }.expand;
}

/// Whether a grid line is only a name, which also names the opposite edge.
pub fn isLineName(value: []const u8) bool {
    if (value.len == 0 or source_text.matchesAnyIgnoreCase(value, &.{ "auto", "span" })) return false;
    for (value) |c| {
        if (!(std.ascii.isAlphanumeric(c) or c == '-' or c == '_' or c >= 0x80)) return false;
    }
    return !std.ascii.isDigit(value[0]) and !(value[0] == '-' and value.len > 1 and std.ascii.isDigit(value[1]));
}

const Error = std.mem.Allocator.Error;

fn expandTemplate(a: std.mem.Allocator, value: []const u8) Error!?[]PropertyDecl {
    const values = try templateValues(a, value) orelse return null;
    return grammar.assign(a, &templates, &values);
}

fn expandGrid(a: std.mem.Allocator, value: []const u8) Error!?[]PropertyDecl {
    const initial = [_][]const u8{ "none", "none", "none", "row", "auto", "auto" };
    if (std.ascii.findIgnoreCase(value, "auto-flow") == null) {
        const values = try templateValues(a, value) orelse return null;
        return grammar.assign(a, &whole, &(values ++ initial[3..].*));
    }
    const slash = findSlash(value) orelse return null;
    const parts = [2][]const u8{ source_text.trimCss(value[0..slash]), source_text.trimCss(value[slash + 1 ..]) };
    var out = initial;
    const by_column = std.ascii.findIgnoreCase(parts[1], "auto-flow") != null;
    // The side with `auto-flow` gives the implicit tracks and the other one the explicit ones.
    var sizes: []const u8 = parts[@intFromBool(by_column)];
    var dense = false;
    var flows = false;
    while (true) {
        const word = sizes[0 .. std.mem.findAny(u8, sizes, " \t\r\n\x0c") orelse sizes.len];
        if (std.ascii.eqlIgnoreCase(word, "auto-flow")) flows = true else if (std.ascii.eqlIgnoreCase(word, "dense")) dense = true else break;
        sizes = source_text.trimCss(sizes[word.len..]);
        if (sizes.len == 0) break;
    }
    if (!flows) return null;
    out[if (by_column) 0 else 1] = parts[@intFromBool(!by_column)];
    out[3] = if (by_column) (if (dense) "column dense" else "column") else if (dense) "dense" else "row";
    if (sizes.len > 0) out[if (by_column) 5 else 4] = sizes;
    return grammar.assign(a, &whole, &out);
}

/// The rows, columns and areas of a `grid-template`.
fn templateValues(a: std.mem.Allocator, value: []const u8) Error!?[3][]const u8 {
    if (std.ascii.eqlIgnoreCase(value, "none")) return .{ "none", "none", "none" };
    const slash = findSlash(value);
    const before = source_text.trimCss(value[0 .. slash orelse value.len]);
    const after = if (slash) |at| source_text.trimCss(value[at + 1 ..]) else "none";
    if (before.len == 0 or after.len == 0) return null;
    if (std.mem.findAny(u8, before, "\"'") == null) return if (slash == null) null else .{ before, after, "none" };
    if (std.ascii.findIgnoreCase(value, "repeat(") != null) return null;

    // Each string may have a size after it and line names around both.
    var sizes: std.ArrayList(u8) = .empty;
    var areas: std.ArrayList(u8) = .empty;
    var needs_size = false;
    var rest = before;
    while (rest.len > 0) : (rest = source_text.trimCss(rest)) {
        const end = switch (rest[0]) {
            '"', '\'' => (std.mem.findScalarPos(u8, rest, 1, rest[0]) orelse return null) + 1,
            '[' => (std.mem.findScalar(u8, rest, ']') orelse return null) + 1,
            else => sizeEnd(rest),
        };
        const part = rest[0..end];
        rest = rest[end..];
        if (part[0] == '"' or part[0] == '\'') {
            if (needs_size) try sizes.appendSlice(a, " auto");
            if (areas.items.len > 0) try areas.append(a, ' ');
            try areas.appendSlice(a, part);
            needs_size = true;
            continue;
        }
        if (part[0] != '[') {
            if (!needs_size) return null;
            needs_size = false;
        } else if (needs_size) {
            try sizes.appendSlice(a, " auto");
            needs_size = false;
        }
        if (sizes.items.len > 0) try sizes.append(a, ' ');
        try sizes.appendSlice(a, part);
    }
    if (needs_size) try sizes.appendSlice(a, " auto");
    return .{ source_text.trimCss(sizes.items), after, areas.items };
}

fn sizeEnd(text: []const u8) usize {
    var depth: usize = 0;
    for (text, 0..) |c, i| switch (c) {
        '(' => depth += 1,
        ')' => depth -|= 1,
        ' ', '\t', '\r', '\n', '\x0c', '"', '\'', '[' => if (depth == 0) return i,
        else => {},
    };
    return text.len;
}

/// The slash between rows and columns, which is not a division.
fn findSlash(text: []const u8) ?usize {
    var depth: usize = 0;
    var quote: u8 = 0;
    for (text, 0..) |c, i| {
        if (quote != 0) {
            if (c == quote) quote = 0;
        } else switch (c) {
            '"', '\'' => quote = c,
            '(', '[' => depth += 1,
            ')', ']' => depth -|= 1,
            '/' => if (depth == 0) return i,
            else => {},
        }
    }
    return null;
}
