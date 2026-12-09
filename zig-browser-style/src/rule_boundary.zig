//! Scan the balanced component-value envelope of the first ordinary CSS rule.
//! This is deliberately a boundary scanner, not a selector/declaration parser.
//! The strict stylesheet profile rejects malformed or over-deep blocks.

const std = @import("std");

pub const Boundary = struct { open: usize, close: usize };
pub const max_nesting = 32;

pub fn find(source: []const u8) error{InvalidSyntax}!Boundary {
    var open: ?usize = null;
    var expected: [max_nesting]u8 = undefined;
    var depth: usize = 0;
    var cursor: usize = 0;
    while (cursor < source.len) {
        const c = source[cursor];
        switch (c) {
            '\'', '"' => cursor = try stringEnd(source, cursor),
            '\\' => {
                if (cursor + 1 == source.len or newline(source[cursor + 1])) return error.InvalidSyntax;
                // Skipping the escaped byte protects literal ASCII delimiters.
                // The hex and continuation whitespace of a longer CSS escape
                // contain no structural delimiters.
                cursor += 2;
            },
            '/' => {
                if (cursor + 1 < source.len and source[cursor + 1] == '*') {
                    const end = std.mem.indexOfPos(u8, source, cursor + 2, "*/") orelse return error.InvalidSyntax;
                    cursor = end + 2;
                } else cursor += 1;
            },
            '{', '[', '(' => {
                if (depth == expected.len) return error.InvalidSyntax;
                if (c == '{' and depth == 0) open = cursor;
                expected[depth] = switch (c) {
                    '{' => '}',
                    '[' => ']',
                    '(' => ')',
                    else => unreachable,
                };
                depth += 1;
                cursor += 1;
            },
            '}', ']', ')' => {
                if (depth == 0 or expected[depth - 1] != c) return error.InvalidSyntax;
                depth -= 1;
                if (depth == 0 and open != null) return .{ .open = open.?, .close = cursor };
                cursor += 1;
            },
            else => cursor += 1,
        }
    }
    return error.InvalidSyntax;
}

fn newline(c: u8) bool {
    return c == '\n' or c == '\r' or c == '\x0c';
}

fn stringEnd(source: []const u8, start: usize) error{InvalidSyntax}!usize {
    var cursor = start + 1;
    while (cursor < source.len) {
        const current = source[cursor];
        if (current == source[start]) return cursor + 1;
        if (newline(current)) return error.InvalidSyntax;
        if (current == '\\') {
            if (cursor + 1 == source.len) return error.InvalidSyntax;
            cursor += 2;
            // CSS preprocessing treats CRLF as one newline.
            if (source[cursor - 1] == '\r' and cursor < source.len and source[cursor] == '\n')
                cursor += 1;
        } else cursor += 1;
    }
    return error.InvalidSyntax;
}

test "boundaries ignore strings, escaped delimiters, and comments" {
    const prelude = "a[data-name='} {']/* { */:is(.foo\\{x, b)";
    const body = "content:\"x\\\"}y\"; /* } */ --value: \\};";
    const source = prelude ++ "{" ++ body ++ "} b{color:blue}";
    const bounds = try find(source);
    try std.testing.expectEqual(prelude.len, bounds.open);
    try std.testing.expectEqualStrings(body, source[bounds.open + 1 .. bounds.close]);
}

test "component-value blocks can nest while rule scanning remains local" {
    const body = "--nested: fn([{key: inner({leaf})}]);";
    const source = "a{" ++ body ++ "} [not-a-valid-tail";
    const bounds = try find(source);
    try std.testing.expectEqual(@as(usize, 1), bounds.open);
    try std.testing.expectEqualStrings(body, source[bounds.open + 1 .. bounds.close]);
}

test "unterminated and crossing structures fail closed" {
    for ([_][]const u8{
        "a",
        "a{ /* not closed }",
        "a{ content:'not closed }",
        "a{ content:'bad\nstring';}",
        "a{ x: ([)]; }",
        "a{ x: value\\\n; }",
        "a{ x: value\\",
    }) |source| {
        try std.testing.expectError(error.InvalidSyntax, find(source));
    }
    const outer = "a{" ++ @as([max_nesting]u8, @splat('(')) ++ @as([max_nesting]u8, @splat(')')) ++ "}";
    try std.testing.expectError(error.InvalidSyntax, find(outer));
}

test "escaped newlines are admitted only inside strings" {
    const source = "a {content:'line\\\r\nnext';} trailing{";
    try std.testing.expectEqualStrings(" trailing{", source[(try find(source)).close + 1 ..]);
}
