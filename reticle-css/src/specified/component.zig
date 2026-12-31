//! A property value as a tree of component values, without comments and escapes.

const std = @import("std");
const tokenizer = @import("../tokenizer.zig");

const Allocator = std.mem.Allocator;
const Error = Allocator.Error;

pub const max_depth = 32;

pub const Kind = enum {
    ident,
    hash,
    string,
    url,
    number,
    percentage,
    dimension,
    function,
    parens,
    brackets,
    braces,
    comma,
    slash,
    delim,
};

pub const Component = struct {
    kind: Kind,
    /// The name of an identifier or a hash, the text of a string or a URL. The unit of a dimension
    /// and the name of a function are in lower case.
    text: []const u8 = "",
    number: f64 = 0,
    is_integer: bool = false,
    children: []const Component = &.{},
    space_before: bool = false,
    space_after: bool = false,
    /// As authored.
    source: []const u8,

    pub fn is(self: Component, keyword: []const u8) bool {
        return self.kind == .ident and std.ascii.eqlIgnoreCase(self.text, keyword);
    }

    pub fn isAny(self: Component, keywords: []const []const u8) bool {
        for (keywords) |keyword| if (self.is(keyword)) return true;
        return false;
    }

    pub fn isFunction(self: Component, name: []const u8) bool {
        return self.kind == .function and std.mem.eql(u8, self.text, name);
    }

    pub fn isDelim(self: Component, c: u8) bool {
        return self.kind == .delim and self.source.len == 1 and self.source[0] == c;
    }
};

/// Null when `text` cannot be a value: with a stray bracket, `!` or `;`, or a broken string or URL.
/// Everything that is open at the end is closed there.
pub fn parse(a: Allocator, text: []const u8) Error!?[]const Component {
    var tokens = tokenizer.Tokenizer.init(text, .{}) catch return null;
    return parseUntil(a, &tokens, null, 0);
}

fn parseUntil(a: Allocator, tokens: *tokenizer.Tokenizer, closer: ?tokenizer.TokenKind, depth: usize) Error!?[]const Component {
    if (depth > max_depth) return null;
    var out: std.ArrayList(Component) = .empty;
    var space = false;
    while (true) {
        const token = tokens.next() catch return null;
        if (token.kind == .eof) return try out.toOwnedSlice(a);
        if (closer != null and token.kind == closer.?) return try out.toOwnedSlice(a);
        var c: Component = .{ .kind = .delim, .space_before = space, .source = token.text };
        switch (token.kind) {
            .whitespace, .comment => {
                if (token.kind == .whitespace) {
                    space = true;
                    if (out.items.len > 0) out.items[out.items.len - 1].space_after = true;
                }
                continue;
            },
            .ident => {
                c.kind = .ident;
                c.text = try unescape(a, token.text);
            },
            .hash => {
                if (token.text.len < 2) return null;
                c.kind = .hash;
                c.text = try unescape(a, token.text[1..]);
            },
            .string => {
                c.kind = .string;
                c.text = try unescape(a, stringInner(text_of: {
                    // A line break ends a string that is not closed.
                    if (!isClosed(token.text) and token.end < tokens.input.len) return null;
                    break :text_of token.text;
                }));
            },
            .url => {
                c.kind = .url;
                c.text = try urlText(a, token.text) orelse return null;
            },
            .number, .percentage, .dimension => {
                const digits = numberEnd(token.text);
                const value = std.fmt.parseFloat(f64, token.text[0..digits]) catch return null;
                c.number = std.math.clamp(value, -std.math.floatMax(f32), std.math.floatMax(f32));
                c.is_integer = std.mem.findAny(u8, token.text[0..digits], ".eE") == null;
                c.kind = switch (token.kind) {
                    .number => .number,
                    .percentage => .percentage,
                    else => .dimension,
                };
                if (c.kind == .dimension) c.text = try std.ascii.allocLowerString(a, try unescape(a, token.text[digits..]));
            },
            .function => {
                c.kind = .function;
                c.text = try std.ascii.allocLowerString(a, try unescape(a, token.text[0 .. token.text.len - 1]));
                c.children = try parseUntil(a, tokens, .rparen, depth + 1) orelse return null;
                c.source = tokens.input[token.start..tokens.pos];
            },
            .lparen, .lbracket, .lbrace => {
                c.kind, const end: tokenizer.TokenKind = switch (token.kind) {
                    .lparen => .{ .parens, .rparen },
                    .lbracket => .{ .brackets, .rbracket },
                    else => .{ .braces, .rbrace },
                };
                c.children = try parseUntil(a, tokens, end, depth + 1) orelse return null;
                c.source = tokens.input[token.start..tokens.pos];
            },
            .rparen, .rbracket, .rbrace, .semicolon => return null,
            .comma => c.kind = .comma,
            .delim => {
                if (token.text[0] == '!') return null;
                if (token.text[0] == '/') c.kind = .slash;
            },
            .colon, .at_keyword => {},
            .eof => unreachable,
        }
        space = false;
        try out.append(a, c);
    }
}

fn numberEnd(text: []const u8) usize {
    var i: usize = 0;
    if (text[0] == '+' or text[0] == '-') i = 1;
    while (i < text.len and std.ascii.isDigit(text[i])) i += 1;
    if (i + 1 < text.len and text[i] == '.' and std.ascii.isDigit(text[i + 1])) {
        i += 1;
        while (i < text.len and std.ascii.isDigit(text[i])) i += 1;
    }
    if (i < text.len and (text[i] == 'e' or text[i] == 'E')) {
        var look = i + 1;
        if (look < text.len and (text[look] == '+' or text[look] == '-')) look += 1;
        if (look < text.len and std.ascii.isDigit(text[look])) {
            i = look;
            while (i < text.len and std.ascii.isDigit(text[i])) i += 1;
        }
    }
    return i;
}

fn isClosed(string: []const u8) bool {
    if (string.len < 2 or string[string.len - 1] != string[0]) return false;
    var slashes: usize = 0;
    while (string.len - 2 > slashes and string[string.len - 2 - slashes] == '\\') slashes += 1;
    return slashes % 2 == 0;
}

fn stringInner(string: []const u8) []const u8 {
    return if (isClosed(string)) string[1 .. string.len - 1] else string[1..];
}

/// The address in `url(...)`. Null for one with a quote, a bracket or a space inside.
fn urlText(a: Allocator, token: []const u8) Error!?[]const u8 {
    const open = std.mem.findScalar(u8, token, '(').?;
    var inner = token[open + 1 ..];
    if (inner.len > 0 and inner[inner.len - 1] == ')') {
        var slashes: usize = 0;
        while (inner.len - 1 > slashes and inner[inner.len - 2 - slashes] == '\\') slashes += 1;
        if (slashes % 2 == 0) inner = inner[0 .. inner.len - 1];
    }
    inner = std.mem.trim(u8, inner, " \t\r\n\x0c");
    if (inner.len > 0 and (inner[0] == '"' or inner[0] == '\'')) {
        const end = for (inner[1..], 1..) |c, i| {
            if (c == '\n') return null;
            if (c == inner[0] and isClosed(inner[0 .. i + 1])) break i + 1;
        } else return try unescape(a, inner[1..]);
        if (end != inner.len) return null;
        return try unescape(a, inner[1 .. end - 1]);
    }
    var i: usize = 0;
    while (i < inner.len) : (i += 1) switch (inner[i]) {
        '\\' => i += 1,
        '"', '\'', '(', ')', 0...' ', 0x7f => return null,
        else => {},
    };
    return try unescape(a, inner);
}

/// The text that an identifier or the inside of a string stands for.
pub fn unescape(a: Allocator, raw: []const u8) Error![]const u8 {
    for (raw) |c| {
        if (c == '\\' or c == 0) break;
    } else return raw;
    var out: std.ArrayList(u8) = .empty;
    var i: usize = 0;
    while (i < raw.len) {
        const c = raw[i];
        i += 1;
        if (c == 0) {
            try out.appendSlice(a, "\u{fffd}");
            continue;
        }
        if (c != '\\') {
            try out.append(a, c);
            continue;
        }
        if (i == raw.len) break;
        if (std.ascii.isHex(raw[i])) {
            var code: u32 = 0;
            var digits: usize = 0;
            while (i < raw.len and digits < 6 and std.ascii.isHex(raw[i])) : (digits += 1) {
                code = code * 16 + (std.fmt.charToDigit(raw[i], 16) catch unreachable);
                i += 1;
            }
            if (i < raw.len and tokenizer.isWhitespace(raw[i])) i += 1;
            const valid = code != 0 and code <= 0x10ffff and !(code >= 0xd800 and code <= 0xdfff);
            var buf: [4]u8 = undefined;
            const len = std.unicode.utf8Encode(if (valid) @intCast(code) else 0xfffd, &buf) catch unreachable;
            try out.appendSlice(a, buf[0..len]);
        } else {
            if (raw[i] != '\n') try out.append(a, raw[i]);
            i += 1;
        }
    }
    return out.items;
}

/// `name` as an identifier, with escapes where it needs them.
pub fn appendIdent(a: Allocator, out: *std.ArrayList(u8), name: []const u8) Error!void {
    for (name, 0..) |c, i| {
        const leading = i == 0 or (i == 1 and name[0] == '-');
        if (c == 0) {
            try out.appendSlice(a, "\u{fffd}");
        } else if (c < 0x20 or c == 0x7f or (std.ascii.isDigit(c) and leading)) {
            try out.print(a, "\\{x} ", .{c});
        } else if (tokenizer.isIdentChar(c) and !(name.len == 1 and c == '-')) {
            try out.append(a, c);
        } else try out.appendSlice(a, &.{ '\\', c });
    }
}
