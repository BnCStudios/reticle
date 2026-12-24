//! Escapes in patterns that stand for one character, and the names of groups.

const std = @import("std");
const regexp = @import("../regexp.zig");
const string = @import("../value/string.zig");
const syntax = @import("syntax.zig");
const unicode = @import("../unicode.zig");

const Error = regexp.CompileError;
const Parser = syntax.Parser;

/// What follows a `\`: ECMA-262 `CharacterEscape`, and `ClassEscape` where it
/// is a single character.
pub fn parseCharacter(p: *Parser, in_class: bool) Error!u21 {
    const start = p.pos;
    const c = try p.take();
    switch (c) {
        'f' => return 0x0C,
        'n' => return '\n',
        'r' => return '\r',
        't' => return '\t',
        'v' => return 0x0B,
        'b' => if (in_class) return 0x08,
        '-' => if (in_class) return '-',
        '0'...'7' => {
            const next = p.peek();
            if (c == '0' and !(next >= '0' and next <= '9')) return 0;
            if (p.unicode) return error.InvalidPattern;
            p.pos = start;
            return parseOctal(p);
        },
        'c' => {
            const next = p.peek();
            switch (next) {
                'a'...'z', 'A'...'Z' => {
                    p.pos += 1;
                    return next % 32;
                },
                '0'...'9', '_' => if (in_class and !p.unicode) {
                    p.pos += 1;
                    return next % 32;
                },
                else => {},
            }
            if (p.unicode) return error.InvalidPattern;
            // The `\` stands for itself, and the `c` too.
            p.pos = start;
            return '\\';
        },
        'x' => {
            if (parseHex(p, 2)) |code| return code;
            if (p.unicode) return error.InvalidPattern;
            return c;
        },
        'u' => {
            if (try parseUnicode(p, p.unicode)) |code| return code;
            if (p.unicode) return error.InvalidPattern;
            return c;
        },
        else => {},
    }
    if (p.unicode) return switch (c) {
        '^', '$', '\\', '.', '*', '+', '?', '(', ')', '[', ']', '{', '}', '|', '/' => c,
        else => error.InvalidPattern,
    };
    if (c == 'k' and p.has_names) return error.InvalidPattern;
    return c;
}

fn parseOctal(p: *Parser) u21 {
    var code: u21 = 0;
    for (0..3) |_| {
        const c = p.peek();
        if (c < '0' or c > '7' or code * 8 + (c - '0') > 0o377) break;
        code = code * 8 + (c - '0');
        p.pos += 1;
    }
    return code;
}

fn parseHex(p: *Parser, count: usize) ?u21 {
    const start = p.pos;
    var code: u21 = 0;
    for (0..count) |_| {
        const digit = hexDigit(p.peek()) orelse {
            p.pos = start;
            return null;
        };
        code = code * 16 + digit;
        p.pos += 1;
    }
    return code;
}

fn hexDigit(c: u21) ?u21 {
    return switch (c) {
        '0'...'9' => c - '0',
        'a'...'f' => c - 'a' + 10,
        'A'...'F' => c - 'A' + 10,
        else => null,
    };
}

/// What follows `\u`. Null, with nothing taken, when that is not well formed. With
/// `characters` it can be in braces, and two halves of a pair are one character.
fn parseUnicode(p: *Parser, characters: bool) Error!?u21 {
    const start = p.pos;
    if (characters and p.takeText("{")) {
        var code: u21 = 0;
        var count: usize = 0;
        while (hexDigit(p.peek())) |digit| : (p.pos += 1) {
            if (code > 0x10FFFF >> 4) return error.InvalidPattern;
            code = code * 16 + digit;
            count += 1;
        }
        if (count > 0 and p.takeText("}")) return code;
        p.pos = start;
        return null;
    }
    const code = parseHex(p, 4) orelse return null;
    if (characters and string.isHigh(code)) {
        const after = p.pos;
        if (p.takeText("\\u")) if (parseHex(p, 4)) |low| {
            if (string.isLow(low)) return string.joined(code, low);
        };
        p.pos = after;
    }
    return code;
}

/// A name up to its `>`, with its escapes resolved.
pub fn parseGroupName(p: *Parser) Error![]const u8 {
    var name: std.ArrayListUnmanaged(u8) = .empty;
    while (true) {
        var c = try p.take();
        if (c == '>') break;
        // Names are made of whole characters, whatever the flags.
        if (string.isHigh(c) and string.isLow(p.peek())) c = string.joined(c, try p.take());
        if (c == '\\') {
            if (!p.takeText("u")) return error.InvalidPattern;
            c = try parseUnicode(p, true) orelse return error.InvalidPattern;
        }
        if (!(if (name.items.len == 0) unicode.isIdStart(c) else unicode.isIdContinue(c))) return error.InvalidPattern;
        var buf: [4]u8 = undefined;
        const len = std.unicode.wtf8Encode(c, &buf) catch return error.InvalidPattern;
        try name.appendSlice(p.arena, buf[0..len]);
    }
    if (name.items.len == 0) return error.InvalidPattern;
    return name.items;
}

pub const Property = struct { name: []const u8, value: ?[]const u8 };

/// `{name}` or `{name=value}` after `\p`.
pub fn parseProperty(p: *Parser) Error!Property {
    if (!p.takeText("{")) return error.InvalidPattern;
    const name = try parsePropertyWord(p);
    const value = if (p.takeText("=")) try parsePropertyWord(p) else null;
    if (!p.takeText("}")) return error.InvalidPattern;
    return .{ .name = name, .value = value };
}

fn parsePropertyWord(p: *Parser) Error![]const u8 {
    var word: std.ArrayListUnmanaged(u8) = .empty;
    while (true) switch (p.peek()) {
        'a'...'z', 'A'...'Z', '0'...'9', '_' => |c| {
            try word.append(p.arena, @intCast(c));
            p.pos += 1;
        },
        else => return word.items,
    };
}
