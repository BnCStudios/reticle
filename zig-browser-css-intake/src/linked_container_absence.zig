//! Negative selector certificate for fixed captures. A branch must require
//! an absent leading class (possibly through a positive :where or :is group).
//! Unknown anchoring, negative/relation wrappers and unsafe tokens refuse.
const std = @import("std");
const space = " \t\r\n\x0c";
const Contains = *const fn (*const anyopaque, []const u8) bool;

// The only escapes we certify are single printable CSS punctuation bytes.
// Never split inside lists, quoted attributes, brackets, or parentheses.
fn cut(raw: []const u8, closing: bool) ?usize {
    var stack: [24]u8 = undefined;
    var len: usize = 0;
    var quote: u8 = 0;
    var at: usize = 0;
    while (at < raw.len) : (at += 1) {
        const c = raw[at];
        if (c == 0x5c) {
            at += 1;
            if (at == raw.len) return null;
            const escaped = raw[at];
            if (escaped < 0x21 or escaped > 0x7e or std.ascii.isAlphanumeric(escaped)) return null;
            continue;
        }
        if (quote != 0) {
            if (c == quote) quote = 0;
            continue;
        }
        switch (c) {
            '\'', '"' => quote = c,
            '(', '[' => {
                if (len == stack.len) return null;
                stack[len] = if (c == '(') ')' else ']';
                len += 1;
            },
            ')', ']' => {
                if (len == 0) return if (c == ')' and closing) at else null;
                len -= 1;
                if (stack[len] != c) return null;
            },
            ',' => if (!closing and len == 0) return at,
            '{', '}', ';', '/' => return null,
            else => {},
        }
    }
    return if (!closing and quote == 0 and len == 0) raw.len else null;
}

fn branchAbsent(raw: []const u8, ctx: *const anyopaque, contains: Contains, depth: usize) bool {
    const branch = std.mem.trim(u8, raw, space);
    if (branch.len == 0) return false;
    const positive: usize = if (std.ascii.startsWithIgnoreCase(branch, ":where(")) ":where(".len else if (std.ascii.startsWithIgnoreCase(branch, ":is(")) ":is(".len else 0;
    if (positive != 0) {
        const contents = branch[positive..];
        const end = cut(contents, true) orelse return false;
        return allAbsent(contents[0..end], ctx, contains, depth + 1);
    }
    if (branch[0] != '.') return false;
    var at: usize = 1;
    var decoded: [160]u8 = undefined;
    var len: usize = 0;
    while (at < branch.len) : (at += 1) {
        var c = branch[at];
        if (std.mem.indexOfScalar(u8, space ++ ".#:[>+~", c) != null) break;
        if (c == 0x5c) {
            at += 1;
            if (at == branch.len) return false;
            c = branch[at];
            if (c < 0x21 or c > 0x7e or std.ascii.isAlphanumeric(c)) return false;
        } else if (!(std.ascii.isAlphanumeric(c) or c == '_' or c == '-')) return false;
        if (len == decoded.len) return false;
        decoded[len] = std.ascii.toLower(c);
        len += 1;
    }
    // Whatever the remaining compound or combinator chain does, an element
    // carrying this leading class is a necessary positive witness.
    return len != 0 and !contains(ctx, decoded[0..len]);
}

fn allAbsent(raw: []const u8, ctx: *const anyopaque, contains: Contains, depth: usize) bool {
    if (depth > 4 or raw.len == 0 or raw.len > 4096) return false;
    var rest = raw;
    for (0..32) |_| {
        const end = cut(rest, false) orelse return false;
        if (!branchAbsent(rest[0..end], ctx, contains, depth)) return false;
        if (end == rest.len) return true;
        rest = rest[end + 1 ..];
    }
    return false;
}

pub fn selectorsAbsent(raw: []const u8, ctx: *const anyopaque, contains: Contains) bool {
    return allAbsent(raw, ctx, contains, 0);
}

test "escaped classes, positive where, selector lists and uncertain anchors" {
    const Test = struct {
        const name = "@min:present";
        fn contains(_: *const anyopaque, value: []const u8) bool {
            return std.mem.eql(u8, name, value);
        }
    };
    const test_index: u8 = 0;
    try std.testing.expect(selectorsAbsent(".\\@max-md\\:grid-cols-1, .\\@other\\[q\\]", &test_index, Test.contains));
    try std.testing.expect(selectorsAbsent(":where(.absent>:not(:last-child)),.other:is([state='a,b'],:open)", &test_index, Test.contains));
    try std.testing.expect(!selectorsAbsent(".absent,.\\@min\\:PRESENT", &test_index, Test.contains));
    try std.testing.expect(!selectorsAbsent(":where(.absent,.\\@min\\:present) .child", &test_index, Test.contains));
    try std.testing.expect(!selectorsAbsent(":not(.absent) .target", &test_index, Test.contains));
    try std.testing.expect(!selectorsAbsent(".\\40 min", &test_index, Test.contains));
    try std.testing.expect(!selectorsAbsent(".absent,", &test_index, Test.contains));
}
