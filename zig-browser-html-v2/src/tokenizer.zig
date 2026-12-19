//! Bounded streaming HTML5 tokenizer.
//!
//! Covers data, tag open/name/end, self-closing, double/single/unquoted
//! attributes (ASCII-lowercased names, first-wins duplicate rejection),
//! standard & bogus comments, `<!DOCTYPE ...>`, CDATA sections,
//! RAWTEXT (`<script>`, `<style>`, `<noscript>`, `<xmp>`), and
//! RCDATA (`<textarea>`, `<title>`).

const std = @import("std");
const entities = @import("entities.zig");

pub const Limits = struct {
    max_input_bytes: usize = 16 * 1024 * 1024,
    max_tokens: usize = 500_000,
    max_attrs_per_tag: usize = 128,
    max_tag_name_bytes: usize = 128,
    max_attr_name_bytes: usize = 256,
    max_attr_value_bytes: usize = 65_536,
    max_comment_bytes: usize = 65_536,
};

pub const Error = error{
    OutOfMemory,
    InputTooLarge,
    TooManyTokens,
    TooManyAttributes,
    OutputTooLarge,
};

pub const Attribute = struct {
    name: []const u8,
    value: []const u8,
};

pub const Token = union(enum) {
    doctype: []const u8,
    start_tag: StartTag,
    end_tag: []const u8,
    comment: []const u8,
    text: []const u8,
    eof,
};

pub const StartTag = struct {
    name: []const u8,
    attrs: []Attribute,
    self_closing: bool,
};

pub const ContentMode = enum {
    data,
    rawtext,
    rcdata,
};

pub fn isRawtextTag(tag: []const u8) bool {
    return std.mem.eql(u8, tag, "script") or
        std.mem.eql(u8, tag, "style") or
        std.mem.eql(u8, tag, "noscript") or
        std.mem.eql(u8, tag, "xmp");
}

pub fn isRcdataTag(tag: []const u8) bool {
    return std.mem.eql(u8, tag, "textarea") or
        std.mem.eql(u8, tag, "title");
}

fn isWhitespace(c: u8) bool {
    return c == ' ' or c == '\t' or c == '\n' or c == '\r' or c == '\x0c';
}

fn isAsciiAlpha(c: u8) bool {
    return (c >= 'a' and c <= 'z') or (c >= 'A' and c <= 'Z');
}

fn toLowerAscii(c: u8) u8 {
    return if (c >= 'A' and c <= 'Z') c + 32 else c;
}

fn eqlIgnoreCaseAscii(a: []const u8, b: []const u8) bool {
    if (a.len != b.len) return false;
    for (a, b) |ca, cb| {
        if (toLowerAscii(ca) != toLowerAscii(cb)) return false;
    }
    return true;
}

fn isEndTagDelimiter(c: u8) bool {
    return isWhitespace(c) or c == '/' or c == '>';
}

pub const Tokenizer = struct {
    allocator: std.mem.Allocator,
    input: []const u8,
    pos: usize = 0,
    limits: Limits,
    token_count: usize = 0,
    content_mode: ContentMode = .data,
    special_tag: []const u8 = "",

    pub fn init(allocator: std.mem.Allocator, input: []const u8, limits: Limits) Error!Tokenizer {
        if (input.len > limits.max_input_bytes) return error.InputTooLarge;
        return .{
            .allocator = allocator,
            .input = input,
            .limits = limits,
        };
    }

    pub fn setContentMode(self: *Tokenizer, mode: ContentMode, tag_name: []const u8) void {
        self.content_mode = mode;
        self.special_tag = tag_name;
    }

    fn countToken(self: *Tokenizer) Error!void {
        if (self.token_count >= self.limits.max_tokens) return error.TooManyTokens;
        self.token_count += 1;
    }

    fn lowerDupeBounded(self: *Tokenizer, raw: []const u8, max_bytes: usize) Error![]const u8 {
        const clamped = if (raw.len > max_bytes) raw[0..max_bytes] else raw;
        const buf = try self.allocator.alloc(u8, clamped.len);
        for (clamped, 0..) |c, i| buf[i] = toLowerAscii(c);
        return buf;
    }

    /// Free memory owned by a single token returned by `next()`.
    /// Safe no-op when the tokenizer uses an arena allocator that resets in bulk.
    pub fn freeToken(self: *Tokenizer, token: Token) void {
        switch (token) {
            .doctype => |s| self.allocator.free(s),
            .end_tag => |s| self.allocator.free(s),
            .comment => |s| self.allocator.free(s),
            .text => |s| self.allocator.free(s),
            .start_tag => |st| {
                self.allocator.free(st.name);
                for (st.attrs) |attr| {
                    self.allocator.free(attr.name);
                    self.allocator.free(attr.value);
                }
                self.allocator.free(st.attrs);
            },
            .eof => {},
        }
    }

    /// Return the next HTML5 token.
    pub fn next(self: *Tokenizer) Error!Token {
        if (self.pos >= self.input.len) return .eof;

        switch (self.content_mode) {
            .rawtext => return try self.nextSpecial(.rawtext),
            .rcdata => return try self.nextSpecial(.rcdata),
            .data => {},
        }

        if (self.input[self.pos] == '<') {
            return try self.parseMarkup();
        }
        return try self.parseDataText();
    }

    fn parseDataText(self: *Tokenizer) Error!Token {
        const start = self.pos;
        while (self.pos < self.input.len and self.input[self.pos] != '<') {
            self.pos += 1;
        }
        const raw = self.input[start..self.pos];
        const decoded = try entities.decodeAlloc(
            self.allocator,
            raw,
            false,
            self.limits.max_input_bytes,
        );
        errdefer self.allocator.free(decoded);
        try self.countToken();
        return .{ .text = decoded };
    }

    /// Scan RAWTEXT (`<script>`, `<style>`, `<noscript>`, `<xmp>`) or
    /// RCDATA (`<textarea>`, `<title>`) until the matching closing tag or EOF.
    fn nextSpecial(self: *Tokenizer, mode: ContentMode) Error!Token {
        const tag = self.special_tag;
        const start = self.pos;

        // If positioned directly at a matching end tag, emit it and exit special mode.
        if (self.matchSpecialEndTag(self.pos, tag)) |after_tag| {
            self.pos = after_tag;
            self.content_mode = .data;
            self.special_tag = "";
            const name = try self.lowerDupeBounded(tag, self.limits.max_tag_name_bytes);
            errdefer self.allocator.free(name);
            try self.countToken();
            return .{ .end_tag = name };
        }

        while (self.pos < self.input.len) {
            if (self.input[self.pos] == '<' and self.matchSpecialEndTag(self.pos, tag) != null) {
                break;
            }
            self.pos += 1;
        }

        const raw = self.input[start..self.pos];
        const out = if (mode == .rcdata)
            try entities.decodeAlloc(self.allocator, raw, false, self.limits.max_input_bytes)
        else
            try self.allocator.dupe(u8, raw);
        errdefer self.allocator.free(out);
        try self.countToken();
        return .{ .text = out };
    }

    fn matchSpecialEndTag(self: *Tokenizer, at: usize, tag: []const u8) ?usize {
        if (tag.len == 0) return null;
        if (at + 2 + tag.len >= self.input.len) return null;
        if (self.input[at] != '<' or self.input[at + 1] != '/') return null;
        if (!eqlIgnoreCaseAscii(self.input[at + 2 .. at + 2 + tag.len], tag)) return null;
        var idx = at + 2 + tag.len;
        if (!isEndTagDelimiter(self.input[idx])) return null;
        while (idx < self.input.len and self.input[idx] != '>') : (idx += 1) {}
        if (idx < self.input.len and self.input[idx] == '>') return idx + 1;
        return null;
    }

    fn parseMarkup(self: *Tokenizer) Error!Token {
        std.debug.assert(self.input[self.pos] == '<');
        const lt = self.pos;
        if (lt + 1 >= self.input.len) {
            self.pos = self.input.len;
            try self.countToken();
            return .{ .text = try self.allocator.dupe(u8, "<") };
        }

        const next_ch = self.input[lt + 1];

        // Markup declaration: <!-- comment -->, <!DOCTYPE ...>, <![CDATA[...]]>, or bogus comment.
        if (next_ch == '!') {
            return try self.parseDeclaration();
        }

        // Processing instruction / bogus comment: <?...
        if (next_ch == '?') {
            self.pos = lt + 2;
            return try self.parseBogusComment();
        }

        // End tag: </name ...>
        if (next_ch == '/') {
            if (lt + 2 >= self.input.len) {
                self.pos = self.input.len;
                try self.countToken();
                return .{ .text = try self.allocator.dupe(u8, "</") };
            }
            const after_slash = self.input[lt + 2];
            if (isAsciiAlpha(after_slash)) {
                return try self.parseEndTag();
            }
            if (after_slash == '>') {
                // Missing end tag name: ignored per HTML5, advance past '</>'.
                self.pos = lt + 3;
                return try self.next();
            }
            self.pos = lt + 2;
            return try self.parseBogusComment();
        }

        // Start tag: <name ...>
        if (isAsciiAlpha(next_ch)) {
            return try self.parseStartTag();
        }

        // Lone '<' not starting a tag: emit literal text '<'.
        self.pos = lt + 1;
        try self.countToken();
        return .{ .text = try self.allocator.dupe(u8, "<") };
    }

    fn parseDeclaration(self: *Tokenizer) Error!Token {
        const start = self.pos + 2; // after '<!'
        const rem = self.input[start..];

        // Standard comment: <!-- ... -->
        if (std.mem.startsWith(u8, rem, "--")) {
            return try self.parseComment(start + 2);
        }

        // DOCTYPE: <!DOCTYPE ...>
        if (rem.len >= 7 and eqlIgnoreCaseAscii(rem[0..7], "doctype")) {
            return try self.parseDoctype(start + 7);
        }

        // CDATA section: <![CDATA[...]]>
        if (std.mem.startsWith(u8, rem, "[CDATA[")) {
            return try self.parseCdata(start + 7);
        }

        // Fallback bogus comment: <! ... >
        self.pos = start;
        return try self.parseBogusComment();
    }

    fn parseComment(self: *Tokenizer, start: usize) Error!Token {
        var i = start;
        var data_end = start;
        // Handle abrupt comments like <!--> or <!--->
        if (i < self.input.len and self.input[i] == '>') {
            self.pos = i + 1;
            try self.countToken();
            return .{ .comment = try self.allocator.dupe(u8, "") };
        }
        if (i + 1 < self.input.len and self.input[i] == '-' and self.input[i + 1] == '>') {
            self.pos = i + 2;
            try self.countToken();
            return .{ .comment = try self.allocator.dupe(u8, "") };
        }

        while (i < self.input.len) : (i += 1) {
            if (self.input[i] == '-' and i + 2 < self.input.len and self.input[i + 1] == '-' and self.input[i + 2] == '>') {
                data_end = i;
                self.pos = i + 3;
                break;
            }
            if (self.input[i] == '-' and i + 3 < self.input.len and self.input[i + 1] == '-' and self.input[i + 2] == '!' and self.input[i + 3] == '>') {
                data_end = i;
                self.pos = i + 4;
                break;
            }
        } else {
            data_end = self.input.len;
            self.pos = self.input.len;
        }

        const raw = self.input[start..data_end];
        const clamped = if (raw.len > self.limits.max_comment_bytes)
            raw[0..self.limits.max_comment_bytes]
        else
            raw;
        try self.countToken();
        return .{ .comment = try self.allocator.dupe(u8, clamped) };
    }

    fn parseBogusComment(self: *Tokenizer) Error!Token {
        const start = self.pos;
        while (self.pos < self.input.len and self.input[self.pos] != '>') {
            self.pos += 1;
        }
        const raw = self.input[start..self.pos];
        if (self.pos < self.input.len and self.input[self.pos] == '>') {
            self.pos += 1;
        }
        const clamped = if (raw.len > self.limits.max_comment_bytes)
            raw[0..self.limits.max_comment_bytes]
        else
            raw;
        try self.countToken();
        return .{ .comment = try self.allocator.dupe(u8, clamped) };
    }

    fn parseDoctype(self: *Tokenizer, start: usize) Error!Token {
        var i = start;
        while (i < self.input.len and isWhitespace(self.input[i])) : (i += 1) {}
        const name_start = i;
        while (i < self.input.len and self.input[i] != '>') : (i += 1) {}
        const raw = std.mem.trim(u8, self.input[name_start..i], " \t\n\r\x0c");
        self.pos = if (i < self.input.len) i + 1 else self.input.len;
        const clamped = if (raw.len > self.limits.max_tag_name_bytes)
            raw[0..self.limits.max_tag_name_bytes]
        else
            raw;
        try self.countToken();
        return .{ .doctype = try self.lowerDupeBounded(clamped, self.limits.max_tag_name_bytes) };
    }

    fn parseCdata(self: *Tokenizer, start: usize) Error!Token {
        var i = start;
        var end = self.input.len;
        while (i + 2 < self.input.len) : (i += 1) {
            if (self.input[i] == ']' and self.input[i + 1] == ']' and self.input[i + 2] == '>') {
                end = i;
                self.pos = i + 3;
                break;
            }
        } else {
            self.pos = self.input.len;
        }
        try self.countToken();
        return .{ .text = try self.allocator.dupe(u8, self.input[start..end]) };
    }

    fn parseEndTag(self: *Tokenizer) Error!Token {
        const name_start = self.pos + 2; // after '</'
        var i = name_start;
        while (i < self.input.len and !isEndTagDelimiter(self.input[i])) : (i += 1) {}
        const name_raw = self.input[name_start..i];
        while (i < self.input.len and self.input[i] != '>') : (i += 1) {}
        self.pos = if (i < self.input.len) i + 1 else self.input.len;

        const name = try self.lowerDupeBounded(name_raw, self.limits.max_tag_name_bytes);
        errdefer self.allocator.free(name);
        try self.countToken();
        return .{ .end_tag = name };
    }

    fn parseStartTag(self: *Tokenizer) Error!Token {
        const name_start = self.pos + 1; // after '<'
        var i = name_start;
        while (i < self.input.len and !isEndTagDelimiter(self.input[i])) : (i += 1) {}
        const name_raw = self.input[name_start..i];
        const name = try self.lowerDupeBounded(name_raw, self.limits.max_tag_name_bytes);
        errdefer self.allocator.free(name);

        var attrs: std.ArrayListUnmanaged(Attribute) = .empty;
        errdefer {
            for (attrs.items) |attr| {
                self.allocator.free(attr.name);
                self.allocator.free(attr.value);
            }
            attrs.deinit(self.allocator);
        }

        var self_closing = false;

        while (i < self.input.len) {
            // Skip whitespace before attribute name or end of tag.
            while (i < self.input.len and isWhitespace(self.input[i])) : (i += 1) {}
            if (i >= self.input.len) break;

            if (self.input[i] == '>') {
                i += 1;
                break;
            }
            if (self.input[i] == '/') {
                i += 1;
                if (i < self.input.len and self.input[i] == '>') {
                    self_closing = true;
                    i += 1;
                    break;
                }
                continue;
            }

            // Attribute name.
            const an_start = i;
            if (self.input[i] == '=') {
                i += 1;
            }
            while (i < self.input.len) : (i += 1) {
                const c = self.input[i];
                if (isWhitespace(c) or c == '/' or c == '>' or c == '=') break;
            }
            const an_raw = self.input[an_start..i];
            if (an_raw.len == 0) {
                i += 1;
                continue;
            }

            // Skip whitespace after attribute name.
            while (i < self.input.len and isWhitespace(self.input[i])) : (i += 1) {}

            var av_raw: []const u8 = "";
            if (i < self.input.len and self.input[i] == '=') {
                i += 1; // consume '='
                while (i < self.input.len and isWhitespace(self.input[i])) : (i += 1) {}
                if (i < self.input.len) {
                    const qc = self.input[i];
                    if (qc == '"' or qc == '\'') {
                        i += 1;
                        const vs = i;
                        while (i < self.input.len and self.input[i] != qc) : (i += 1) {}
                        av_raw = self.input[vs..i];
                        if (i < self.input.len and self.input[i] == qc) i += 1;
                    } else if (qc != '>') {
                        const vs = i;
                        while (i < self.input.len) : (i += 1) {
                            const c = self.input[i];
                            if (isWhitespace(c) or c == '>') break;
                        }
                        av_raw = self.input[vs..i];
                    }
                }
            }

            const attr_name = try self.lowerDupeBounded(an_raw, self.limits.max_attr_name_bytes);
            var duplicate = false;
            for (attrs.items) |existing| {
                if (std.mem.eql(u8, existing.name, attr_name)) {
                    duplicate = true;
                    break;
                }
            }
            if (duplicate) {
                // HTML5 first-wins duplicate attribute rejection.
                self.allocator.free(attr_name);
                continue;
            }
            if (attrs.items.len >= self.limits.max_attrs_per_tag) {
                self.allocator.free(attr_name);
                return error.TooManyAttributes;
            }
            errdefer self.allocator.free(attr_name);

            const av_clamped = if (av_raw.len > self.limits.max_attr_value_bytes)
                av_raw[0..self.limits.max_attr_value_bytes]
            else
                av_raw;
            const attr_value = try entities.decodeAlloc(
                self.allocator,
                av_clamped,
                true,
                self.limits.max_attr_value_bytes,
            );
            errdefer self.allocator.free(attr_value);

            try attrs.append(self.allocator, .{
                .name = attr_name,
                .value = attr_value,
            });
        }

        self.pos = i;
        try self.countToken();

        const owned_attrs = try attrs.toOwnedSlice(self.allocator);
        return .{
            .start_tag = .{
                .name = name,
                .attrs = owned_attrs,
                .self_closing = self_closing,
            },
        };
    }
};
