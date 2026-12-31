const std = @import("std");
const tokenizer = @import("tokenizer.zig");
const stylesheet = @import("stylesheet.zig");

const isWhitespace = tokenizer.isWhitespace;
const ParseError = stylesheet.ParseError;
const max_nested_bytes = 4 << 20;

/// Whether an escape at the end would take the next space or digit to itself.
fn endsInOpenEscape(s: []const u8) bool {
    var i = s.len;
    while (i > 0 and s.len - i < 6 and std.ascii.isHex(s[i - 1])) i -= 1;
    return i < s.len and i > 0 and s[i - 1] == '\\';
}

fn isSingleCompoundSelector(s: []const u8) bool {
    var pdepth: usize = 0;
    var bdepth: usize = 0;
    var quote: u8 = 0;
    var i: usize = 0;
    while (i < s.len) : (i += 1) {
        const c = s[i];
        if (c == '\\' and i + 1 < s.len) {
            i += 1;
            continue;
        }
        if (quote != 0) {
            if (c == quote) quote = 0;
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
    /// How long all that nesting made is together. Each level multiplies.
    bytes: *usize,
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
        (if (endsInOpenEscape(parent_selectors[0])) try std.fmt.allocPrint(aa, "{s} ", .{parent_selectors[0]}) else parent_selectors[0])
    else
        parent_is_wrapped;

    const parent_starts_with_tag = parent_direct.len > 0 and
        (parent_direct[0] == '*' or parent_direct[0] == '|' or tokenizer.isIdentStart(parent_direct, 0));

    var out: std.ArrayList([]const u8) = .empty;
    for (child_selectors) |child| {
        if (out.items.len >= max_sels) break;
        const first_new = out.items.len;
        defer for (out.items[first_new..]) |text| {
            bytes.* +|= text.len;
        };
        if (bytes.* > max_nested_bytes) return error.RuleLimitExceeded;
        if (containsNestingAmpersand(child)) {
            var buf: std.ArrayList(u8) = .empty;
            var quote: u8 = 0;
            var i: usize = 0;
            while (i < child.len) : (i += 1) {
                const c = child[i];
                if (c == '\\' and i + 1 < child.len) {
                    i += 1;
                    try buf.appendSlice(aa, &.{ c, child[i] });
                    continue;
                }
                if (quote != 0) {
                    try buf.append(aa, c);
                    if (c == quote) quote = 0;
                    continue;
                }
                if (c == '"' or c == '\'') {
                    quote = c;
                    try buf.append(aa, c);
                    continue;
                }
                if (c == '&') {
                    if (bytes.* +| buf.items.len > max_nested_bytes) return error.RuleLimitExceeded;
                    const prev_attached = i > 0 and !isWhitespace(child[i - 1]) and
                        child[i - 1] != '>' and child[i - 1] != '+' and child[i - 1] != '~' and
                        child[i - 1] != '(' and child[i - 1] != ',';
                    if (tokenizer.isIdentStart(child, i + 1)) {
                        // A type has to come first, so `&div` is wrong and must not name another class.
                        try buf.append(aa, c);
                    } else if (prev_attached and parent_starts_with_tag) {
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

pub fn containsNestingAmpersand(s: []const u8) bool {
    if (std.mem.findScalar(u8, s, '&') == null) return false;
    var quote: u8 = 0;
    var i: usize = 0;
    while (i < s.len) : (i += 1) {
        const c = s[i];
        if (c == '\\' and i + 1 < s.len) {
            i += 1;
            continue;
        }
        if (quote != 0) {
            if (c == quote) quote = 0;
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
