const std = @import("std");
const tokenizer = @import("tokenizer.zig");
const stylesheet = @import("stylesheet.zig");

const isWhitespace = tokenizer.isWhitespace;
const ParseError = stylesheet.ParseError;

fn isSingleCompoundSelector(s: []const u8) bool {
    var pdepth: usize = 0;
    var bdepth: usize = 0;
    var quote: u8 = 0;
    var i: usize = 0;
    while (i < s.len) : (i += 1) {
        const c = s[i];
        if (quote != 0) {
            if (c == '\\' and i + 1 < s.len) {
                i += 1;
            } else if (c == quote) {
                quote = 0;
            }
            continue;
        }
        if (c == '"' or c == '\'') {
            quote = c;
            continue;
        }
        if (c == '(') {
            pdepth += 1;
            continue;
        }
        if (c == ')' and pdepth > 0) {
            pdepth -= 1;
            continue;
        }
        if (c == '[') {
            bdepth += 1;
            continue;
        }
        if (c == ']' and bdepth > 0) {
            bdepth -= 1;
            continue;
        }
        if (pdepth == 0 and bdepth == 0) {
            if (isWhitespace(c) or c == '>' or c == '+' or c == '~' or c == ',') return false;
        }
    }
    return true;
}

pub fn resolveNestedSelectors(
    aa: std.mem.Allocator,
    parent_selectors: []const []const u8,
    child_selectors: []const []const u8,
    max_sels: usize,
) ParseError![][]const u8 {
    // Build canonical `:is(...)` form for multi-selector or complex parents,
    // and direct form for single compound parents.
    const parent_is_wrapped = blk: {
        var buf: std.ArrayList(u8) = .empty;
        try buf.appendSlice(aa, ":is(");
        for (parent_selectors, 0..) |ps, idx| {
            if (idx > 0) try buf.appendSlice(aa, ", ");
            try buf.appendSlice(aa, ps);
        }
        try buf.append(aa, ')');
        break :blk try buf.toOwnedSlice(aa);
    };

    const parent_direct: []const u8 = if (parent_selectors.len == 1 and isSingleCompoundSelector(parent_selectors[0]))
        parent_selectors[0]
    else
        parent_is_wrapped;

    const parent_starts_with_tag = parent_direct.len > 0 and
        (std.ascii.isAlphabetic(parent_direct[0]) or parent_direct[0] == '_' or parent_direct[0] == '-');

    var out: std.ArrayList([]const u8) = .empty;
    for (child_selectors) |child| {
        if (out.items.len >= max_sels) break;
        if (containsNestingAmpersand(child)) {
            var buf: std.ArrayList(u8) = .empty;
            var quote: u8 = 0;
            var i: usize = 0;
            while (i < child.len) : (i += 1) {
                const c = child[i];
                if (quote != 0) {
                    try buf.append(aa, c);
                    if (c == '\\' and i + 1 < child.len) {
                        i += 1;
                        try buf.append(aa, child[i]);
                    } else if (c == quote) {
                        quote = 0;
                    }
                    continue;
                }
                if (c == '"' or c == '\'') {
                    quote = c;
                    try buf.append(aa, c);
                    continue;
                }
                if (c == '&') {
                    const prev_attached = i > 0 and !isWhitespace(child[i - 1]) and
                        child[i - 1] != '>' and child[i - 1] != '+' and child[i - 1] != '~' and
                        child[i - 1] != '(' and child[i - 1] != ',';
                    if (prev_attached and parent_starts_with_tag) {
                        try buf.appendSlice(aa, parent_is_wrapped);
                    } else {
                        try buf.appendSlice(aa, parent_direct);
                    }
                    continue;
                }
                try buf.append(aa, c);
            }
            try out.append(aa, try buf.toOwnedSlice(aa));
        } else {
            // Implicit descendant or implicit relative combinator (`> .x`, `+ p`, `~ li`, `.child`)
            const combined = try std.fmt.allocPrint(aa, "{s} {s}", .{ parent_direct, child });
            try out.append(aa, combined);
        }
    }
    return out.toOwnedSlice(aa);
}

fn containsNestingAmpersand(s: []const u8) bool {
    var quote: u8 = 0;
    var i: usize = 0;
    while (i < s.len) : (i += 1) {
        const c = s[i];
        if (quote != 0) {
            if (c == '\\' and i + 1 < s.len) {
                i += 1;
            } else if (c == quote) {
                quote = 0;
            }
            continue;
        }
        if (c == '"' or c == '\'') {
            quote = c;
            continue;
        }
        if (c == '&') return true;
    }
    return false;
}
