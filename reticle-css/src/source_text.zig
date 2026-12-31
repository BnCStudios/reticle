const std = @import("std");
const tokenizer = @import("tokenizer.zig");

const isWhitespace = tokenizer.isWhitespace;

pub fn startsWithAtKeyword(s: []const u8, kw: []const u8) bool {
    if (s.len < kw.len) return false;
    if (!std.ascii.eqlIgnoreCase(s[0..kw.len], kw)) return false;
    if (s.len == kw.len) return true;
    const next = s[kw.len];
    return isWhitespace(next) or next == '(' or next == '{' or next == ';';
}

pub fn findBalancedBrace(s: []const u8, open_idx: usize) ?usize {
    if (open_idx >= s.len or s[open_idx] != '{') return null;
    var depth: usize = 0;
    var quote: u8 = 0;
    var i = open_idx;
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
        if (c == '/' and i + 1 < s.len and s[i + 1] == '*') {
            i += 2;
            while (i + 1 < s.len and !(s[i] == '*' and s[i + 1] == '/')) : (i += 1) {}
            if (i + 1 < s.len) i += 1;
            continue;
        }
        if (c == '"' or c == '\'') {
            quote = c;
        } else if (c == '{') {
            depth += 1;
        } else if (c == '}') {
            depth -= 1;
            if (depth == 0) return i;
        }
    }
    return null;
}

/// The parts between the commas that are in no bracket, string or comment, without the spaces around them.
pub const ListItems = struct {
    text: []const u8,
    /// Past the end when all are read. The last one can be empty.
    at: usize = 0,

    pub fn next(self: *ListItems) ?[]const u8 {
        const raw = self.text;
        if (self.at > raw.len) return null;
        const start = self.at;
        var paren_depth: usize = 0;
        var bracket_depth: usize = 0;
        var quote: u8 = 0;
        var i = start;
        while (i < raw.len) : (i += 1) {
            const c = raw[i];
            if (c == '\\') {
                i += 1;
            } else if (quote != 0) {
                if (c == quote) quote = 0;
            } else if (c == '/' and i + 1 < raw.len and raw[i + 1] == '*') {
                i = if (std.mem.findPos(u8, raw, i + 2, "*/")) |end| end + 1 else raw.len;
            } else switch (c) {
                '"', '\'' => quote = c,
                '(' => paren_depth += 1,
                ')' => paren_depth -|= 1,
                '[' => bracket_depth += 1,
                ']' => bracket_depth -|= 1,
                ',' => if (paren_depth == 0 and bracket_depth == 0) break,
                else => {},
            }
        }
        const end = @min(i, raw.len);
        self.at = end + 1;
        return trimCss(raw[start..end]);
    }
};

/// `text` with `between` for each comment in it.
pub fn withoutComments(a: std.mem.Allocator, text: []const u8, between: []const u8) error{OutOfMemory}![]const u8 {
    if (std.mem.findScalar(u8, text, '/') == null or std.mem.find(u8, text, "/*") == null) return text;
    var tokens = tokenizer.Tokenizer.init(text, .{}) catch return text;
    var out: std.ArrayList(u8) = .empty;
    while (true) {
        const token = tokens.next() catch return text;
        if (token.kind == .eof) return out.toOwnedSlice(a);
        try out.appendSlice(a, if (token.kind == .comment) between else token.text);
    }
}

/// The text of selectors without its comments. One stays where the names around it would become another one, so
/// that `.a/**/b` stays as wrong as it is.
pub fn selectorWithoutComments(a: std.mem.Allocator, text: []const u8) error{OutOfMemory}![]const u8 {
    if (std.mem.findScalar(u8, text, '/') == null or std.mem.find(u8, text, "/*") == null) return text;
    var tokens = tokenizer.Tokenizer.init(text, .{}) catch return text;
    var out: std.ArrayList(u8) = .empty;
    var last: usize = 0;
    var brackets: usize = 0;
    var has_comment = false;
    while (true) {
        const token = tokens.next() catch return text;
        if (token.kind == .comment) {
            has_comment = true;
            continue;
        }
        if (token.kind == .eof) return out.items;
        const start = out.items.len;
        try out.appendSlice(a, token.text);
        if (has_comment and start > 0) {
            var both: tokenizer.Tokenizer = .{ .input = out.items[last..], .max_tokens = 1 };
            const first = both.next() catch return text;
            // In an attribute, and before a space that would be part of an escape, a space is the same.
            const between: []const u8 = if (first.end == start - last) "" else if (brackets > 0 or token.kind == .whitespace) " " else "/**/";
            try out.insertSlice(a, start, between);
            last = start + between.len;
        } else last = start;
        has_comment = false;
        switch (token.kind) {
            .lbracket => brackets += 1,
            .rbracket => brackets -|= 1,
            else => {},
        }
    }
}

pub fn startsWithWordIgnoreCase(s: []const u8, word: []const u8) bool {
    if (s.len < word.len) return false;
    if (!std.ascii.eqlIgnoreCase(s[0..word.len], word)) return false;
    if (s.len == word.len) return true;
    return isWhitespace(s[word.len]) or s[word.len] == '(';
}

pub fn trimCss(s: []const u8) []const u8 {
    var start: usize = 0;
    var end: usize = s.len;
    while (start < end and isWhitespace(s[start])) : (start += 1) {}
    while (end > start and isWhitespace(s[end - 1])) : (end -= 1) {}
    return s[start..end];
}

pub fn stripCommentsInline(s: []const u8) []const u8 {
    var out = s;
    while (std.mem.startsWith(u8, out, "/*")) {
        if (std.mem.indexOf(u8, out[2..], "*/")) |idx| {
            out = trimCss(out[idx + 4 ..]);
        } else {
            return "";
        }
    }
    return out;
}

pub fn matchesAnyIgnoreCase(val: []const u8, choices: []const []const u8) bool {
    for (choices) |c| {
        if (std.ascii.eqlIgnoreCase(val, c)) return true;
    }
    return false;
}

pub fn hasBalancedDelimiters(s: []const u8) bool {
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
        } else if (c == '(') {
            pdepth += 1;
        } else if (c == ')') {
            if (pdepth == 0) return false;
            pdepth -= 1;
        } else if (c == '[') {
            bdepth += 1;
        } else if (c == ']') {
            if (bdepth == 0) return false;
            bdepth -= 1;
        }
    }
    return quote == 0 and pdepth == 0 and bdepth == 0;
}

pub fn findBalancedParen(s: []const u8, open_idx: usize) ?usize {
    if (open_idx >= s.len or s[open_idx] != '(') return null;
    var depth: usize = 0;
    var quote: u8 = 0;
    var i = open_idx;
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
        } else if (c == '(') {
            depth += 1;
        } else if (c == ')') {
            depth -= 1;
            if (depth == 0) return i;
        }
    }
    return null;
}

pub fn findTopLevelColon(s: []const u8) ?usize {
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
        } else if (c == '(') {
            pdepth += 1;
        } else if (c == ')' and pdepth > 0) {
            pdepth -= 1;
        } else if (c == '[') {
            bdepth += 1;
        } else if (c == ']' and bdepth > 0) {
            bdepth -= 1;
        } else if (c == ':' and pdepth == 0 and bdepth == 0) {
            return i;
        }
    }
    return null;
}

pub fn skipWsAndComments(s: []const u8, start: usize) usize {
    var i = start;
    while (i < s.len) {
        if (isWhitespace(s[i])) {
            i += 1;
            continue;
        }
        if (s[i] == '/' and i + 1 < s.len and s[i + 1] == '*') {
            i += 2;
            while (i + 1 < s.len and !(s[i] == '*' and s[i + 1] == '/')) : (i += 1) {}
            if (i + 1 < s.len) i += 2 else i = s.len;
            continue;
        }
        break;
    }
    return i;
}

pub fn isIdentLike(c: u8) bool {
    return std.ascii.isAlphanumeric(c) or c == '-' or c == '_';
}

pub fn findMatchingParen(s: []const u8, open_idx: usize) ?usize {
    var depth: usize = 0;
    var quote: u8 = 0;
    var i = open_idx;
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
            depth += 1;
        } else if (c == ')') {
            depth -= 1;
            if (depth == 0) return i;
        }
    }
    return null;
}

pub fn findTopLevelComma(s: []const u8) ?usize {
    var depth: usize = 0;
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
            depth += 1;
        } else if (c == ')' and depth > 0) {
            depth -= 1;
        } else if (c == ',' and depth == 0) {
            return i;
        }
    }
    return null;
}
