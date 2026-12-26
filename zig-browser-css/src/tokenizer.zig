const std = @import("std");
const stylesheet = @import("stylesheet.zig");

const Limits = stylesheet.Limits;
const ParseError = stylesheet.ParseError;

pub const TokenKind = enum {
    ident,
    at_keyword,
    hash,
    string,
    url,
    number,
    percentage,
    dimension,
    function,
    whitespace,
    comment,
    delim,
    colon,
    semicolon,
    comma,
    lbrace,
    rbrace,
    lparen,
    rparen,
    lbracket,
    rbracket,
    eof,
};

pub const Token = struct {
    kind: TokenKind,
    text: []const u8,
    start: usize,
    end: usize,
};

pub const Tokenizer = struct {
    input: []const u8,
    pos: usize = 0,
    tokens_emitted: usize = 0,
    max_tokens: usize = 32_768,

    pub fn init(input: []const u8, limits: Limits) ParseError!Tokenizer {
        if (input.len > limits.max_input_bytes) return error.InputTooLarge;
        return .{
            .input = input,
            .pos = 0,
            .tokens_emitted = 0,
            .max_tokens = limits.max_tokens,
        };
    }

    pub fn next(self: *Tokenizer) ParseError!Token {
        if (self.pos >= self.input.len) {
            return .{ .kind = .eof, .text = "", .start = self.pos, .end = self.pos };
        }
        if (self.tokens_emitted >= self.max_tokens) return error.TokenLimitExceeded;
        self.tokens_emitted += 1;

        const start = self.pos;
        const c = self.input[self.pos];

        if (isWhitespace(c)) {
            while (self.pos < self.input.len and isWhitespace(self.input[self.pos])) : (self.pos += 1) {}
            return .{ .kind = .whitespace, .text = self.input[start..self.pos], .start = start, .end = self.pos };
        }

        if (c == '/' and self.pos + 1 < self.input.len and self.input[self.pos + 1] == '*') {
            self.pos += 2;
            while (self.pos + 1 < self.input.len) {
                if (self.input[self.pos] == '*' and self.input[self.pos + 1] == '/') {
                    self.pos += 2;
                    return .{ .kind = .comment, .text = self.input[start..self.pos], .start = start, .end = self.pos };
                }
                self.pos += 1;
            }
            self.pos = self.input.len;
            return .{ .kind = .comment, .text = self.input[start..self.pos], .start = start, .end = self.pos };
        }

        if (c == '"' or c == '\'') {
            return self.readString(c);
        }

        if (c == '#') {
            self.pos += 1;
            while (self.pos < self.input.len and (isIdentChar(self.input[self.pos]) or self.input[self.pos] == '\\')) {
                if (self.input[self.pos] == '\\' and self.pos + 1 < self.input.len) {
                    self.pos += 2;
                } else {
                    self.pos += 1;
                }
            }
            return .{ .kind = .hash, .text = self.input[start..self.pos], .start = start, .end = self.pos };
        }

        if (c == '@') {
            self.pos += 1;
            self.consumeIdentChars();
            if (self.pos > start + 1) {
                return .{ .kind = .at_keyword, .text = self.input[start..self.pos], .start = start, .end = self.pos };
            }
            return .{ .kind = .delim, .text = self.input[start..self.pos], .start = start, .end = self.pos };
        }

        if (isNumberStart(self.input, self.pos)) {
            return self.readNumeric();
        }

        if (isIdentStart(self.input, self.pos)) {
            self.consumeIdentChars();
            const word = self.input[start..self.pos];
            if (self.pos < self.input.len and self.input[self.pos] == '(') {
                if (std.ascii.eqlIgnoreCase(word, "url")) {
                    return self.readUrl(start);
                }
                self.pos += 1;
                return .{ .kind = .function, .text = self.input[start..self.pos], .start = start, .end = self.pos };
            }
            return .{ .kind = .ident, .text = word, .start = start, .end = self.pos };
        }

        self.pos += 1;
        const kind: TokenKind = switch (c) {
            ':' => .colon,
            ';' => .semicolon,
            ',' => .comma,
            '{' => .lbrace,
            '}' => .rbrace,
            '(' => .lparen,
            ')' => .rparen,
            '[' => .lbracket,
            ']' => .rbracket,
            else => .delim,
        };
        return .{ .kind = kind, .text = self.input[start..self.pos], .start = start, .end = self.pos };
    }

    fn readString(self: *Tokenizer, quote: u8) Token {
        const start = self.pos;
        self.pos += 1;
        while (self.pos < self.input.len) {
            const ch = self.input[self.pos];
            if (ch == '\\') {
                self.pos += 1;
                if (self.pos < self.input.len) self.pos += 1;
                continue;
            }
            if (ch == quote) {
                self.pos += 1;
                break;
            }
            if (ch == '\n' or ch == '\r') {
                break;
            }
            self.pos += 1;
        }
        return .{ .kind = .string, .text = self.input[start..self.pos], .start = start, .end = self.pos };
    }

    fn readUrl(self: *Tokenizer, start: usize) Token {
        self.pos += 1;
        while (self.pos < self.input.len and isWhitespace(self.input[self.pos])) : (self.pos += 1) {}
        if (self.pos < self.input.len and (self.input[self.pos] == '"' or self.input[self.pos] == '\'')) {
            const q = self.input[self.pos];
            _ = self.readString(q);
            while (self.pos < self.input.len and self.input[self.pos] != ')') {
                if (self.input[self.pos] == '\\' and self.pos + 1 < self.input.len) {
                    self.pos += 2;
                } else {
                    self.pos += 1;
                }
            }
            if (self.pos < self.input.len and self.input[self.pos] == ')') self.pos += 1;
        } else {
            while (self.pos < self.input.len and self.input[self.pos] != ')') {
                if (self.input[self.pos] == '\\' and self.pos + 1 < self.input.len) {
                    self.pos += 2;
                } else {
                    self.pos += 1;
                }
            }
            if (self.pos < self.input.len and self.input[self.pos] == ')') self.pos += 1;
        }
        return .{ .kind = .url, .text = self.input[start..self.pos], .start = start, .end = self.pos };
    }

    fn readNumeric(self: *Tokenizer) Token {
        const start = self.pos;
        if (self.pos < self.input.len and (self.input[self.pos] == '+' or self.input[self.pos] == '-')) {
            self.pos += 1;
        }
        while (self.pos < self.input.len and std.ascii.isDigit(self.input[self.pos])) : (self.pos += 1) {}
        if (self.pos + 1 < self.input.len and self.input[self.pos] == '.' and std.ascii.isDigit(self.input[self.pos + 1])) {
            self.pos += 1;
            while (self.pos < self.input.len and std.ascii.isDigit(self.input[self.pos])) : (self.pos += 1) {}
        }
        if (self.pos < self.input.len and (self.input[self.pos] == 'e' or self.input[self.pos] == 'E')) {
            var look = self.pos + 1;
            if (look < self.input.len and (self.input[look] == '+' or self.input[look] == '-')) look += 1;
            if (look < self.input.len and std.ascii.isDigit(self.input[look])) {
                self.pos = look;
                while (self.pos < self.input.len and std.ascii.isDigit(self.input[self.pos])) : (self.pos += 1) {}
            }
        }
        if (self.pos < self.input.len and self.input[self.pos] == '%') {
            self.pos += 1;
            return .{ .kind = .percentage, .text = self.input[start..self.pos], .start = start, .end = self.pos };
        }
        if (isIdentStart(self.input, self.pos)) {
            self.consumeIdentChars();
            return .{ .kind = .dimension, .text = self.input[start..self.pos], .start = start, .end = self.pos };
        }
        return .{ .kind = .number, .text = self.input[start..self.pos], .start = start, .end = self.pos };
    }

    fn consumeIdentChars(self: *Tokenizer) void {
        while (self.pos < self.input.len) {
            const ch = self.input[self.pos];
            if (ch == '\\' and self.pos + 1 < self.input.len) {
                const start = self.pos + 1;
                self.pos += 2;
                if (!std.ascii.isHex(self.input[start])) continue;
                // Up to six digits, and the space that ends them.
                while (self.pos < self.input.len and self.pos < start + 6 and std.ascii.isHex(self.input[self.pos])) self.pos += 1;
                if (self.pos < self.input.len and isWhitespace(self.input[self.pos])) self.pos += 1;
                continue;
            }
            if (isIdentChar(ch)) {
                self.pos += 1;
                continue;
            }
            break;
        }
    }
};

pub fn isWhitespace(c: u8) bool {
    return c == ' ' or c == '\t' or c == '\n' or c == '\r' or c == '\x0c';
}

fn isIdentStartChar(c: u8) bool {
    return std.ascii.isAlphabetic(c) or c == '_' or c >= 0x80;
}

pub fn isIdentChar(c: u8) bool {
    return isIdentStartChar(c) or std.ascii.isDigit(c) or c == '-';
}

pub fn isIdentStart(input: []const u8, pos: usize) bool {
    if (pos >= input.len) return false;
    const c = input[pos];
    if (isIdentStartChar(c)) return true;
    if (c == '\\' and pos + 1 < input.len) return input[pos + 1] != '\n';
    if (c == '-') {
        if (pos + 1 >= input.len) return false;
        const n = input[pos + 1];
        return isIdentStartChar(n) or n == '-' or (n == '\\' and pos + 2 < input.len);
    }
    return false;
}

fn isNumberStart(input: []const u8, pos: usize) bool {
    if (pos >= input.len) return false;
    const c = input[pos];
    if (std.ascii.isDigit(c)) return true;
    if (c == '.' and pos + 1 < input.len and std.ascii.isDigit(input[pos + 1])) return true;
    if ((c == '+' or c == '-') and pos + 1 < input.len) {
        const n = input[pos + 1];
        if (std.ascii.isDigit(n)) return true;
        if (n == '.' and pos + 2 < input.len and std.ascii.isDigit(input[pos + 2])) return true;
    }
    return false;
}

pub fn unescapeString(allocator: std.mem.Allocator, raw: []const u8) ![]u8 {
    var inner = raw;
    if (inner.len >= 2 and (inner[0] == '"' or inner[0] == '\'')) {
        const q = inner[0];
        inner = inner[1..];
        if (inner.len > 0 and inner[inner.len - 1] == q) {
            inner = inner[0 .. inner.len - 1];
        }
    }
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(allocator);
    var i: usize = 0;
    while (i < inner.len) {
        if (inner[i] == '\\' and i + 1 < inner.len) {
            i += 1;
            const c = inner[i];
            if (c == 'n') {
                try out.append(allocator, '\n');
                i += 1;
            } else if (c == 't') {
                try out.append(allocator, '\t');
                i += 1;
            } else if (c == 'r') {
                try out.append(allocator, '\r');
                i += 1;
            } else if (std.ascii.isHex(c)) {
                var val: u21 = 0;
                var digits: usize = 0;
                while (i < inner.len and digits < 6 and std.ascii.isHex(inner[i])) : (digits += 1) {
                    const d = std.fmt.charToDigit(inner[i], 16) catch break;
                    val = val * 16 + d;
                    i += 1;
                }
                if (i < inner.len and isWhitespace(inner[i])) i += 1;
                var buf: [4]u8 = undefined;
                const cp: u21 = if (val == 0 or val > 0x10FFFF or (val >= 0xD800 and val <= 0xDFFF)) 0xFFFD else val;
                const n = std.unicode.utf8Encode(cp, &buf) catch 0;
                if (n > 0) try out.appendSlice(allocator, buf[0..n]);
            } else {
                try out.append(allocator, c);
                i += 1;
            }
        } else {
            try out.append(allocator, inner[i]);
            i += 1;
        }
    }
    return out.toOwnedSlice(allocator);
}
