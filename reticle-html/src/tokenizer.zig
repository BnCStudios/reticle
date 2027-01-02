//! Bounded streaming HTML5 tokenizer.
//!
//! Covers data, tag open/name/end, self-closing, double/single/unquoted
//! attributes (ASCII-lowercased names, first-wins duplicate rejection),
//! standard & bogus comments, `<!DOCTYPE ...>`, CDATA sections,
//! processing instructions, script data, RAWTEXT, and
//! RCDATA (`<textarea>`, `<title>`).

const std = @import("std");
const entities = @import("entities.zig");
const preprocess = @import("input.zig");
const doctype = @import("doctype.zig");
const script_data = @import("script_data.zig");

pub const Doctype = doctype.Doctype;

pub const Limits = struct {
    max_input_bytes: usize = 16 * 1024 * 1024,
    max_tokens: usize = 500_000,
    max_attrs_per_tag: usize = 128,
    max_tag_name_bytes: usize = 128,
    max_attr_name_bytes: usize = 4096,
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
    doctype: Doctype,
    processing_instruction: struct { target: []const u8, data: []const u8 },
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
    plaintext,
    script_data,
    cdata,
};

pub fn isRawtextTag(tag: []const u8) bool {
    return std.mem.eql(u8, tag, "style") or
        std.mem.eql(u8, tag, "noscript") or
        std.mem.eql(u8, tag, "xmp") or
        std.mem.eql(u8, tag, "iframe") or
        std.mem.eql(u8, tag, "noembed") or
        std.mem.eql(u8, tag, "noframes");
}

pub fn isPlaintextTag(tag: []const u8) bool {
    return std.mem.eql(u8, tag, "plaintext");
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
    /// CDATA declarations are only recognized at a non-HTML adjusted current node.
    allow_cdata: bool = false,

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
        return preprocess.copy(self.allocator, preprocess.bounded(raw, max_bytes), true, true);
    }

    /// Fold literal CR before decoding, so a reference such as &#13; survives.
    fn textBytes(self: *Tokenizer, raw: []const u8, mode: ContentMode, attribute: bool) Error![]const u8 {
        const limit = if (attribute) self.limits.max_attr_value_bytes else self.limits.max_input_bytes;
        const replace_nulls = attribute or (mode != .data and mode != .cdata);
        const references = attribute or mode == .data or mode == .rcdata;
        if (std.mem.indexOfScalar(u8, raw, '\r') == null and
            (!replace_nulls or std.mem.indexOfScalar(u8, raw, 0) == null))
        {
            if (references) return entities.decodeAlloc(self.allocator, raw, attribute, limit);
            return self.allocator.dupe(u8, raw);
        }
        const normalized = try preprocess.copy(self.allocator, raw, replace_nulls, false);
        errdefer self.allocator.free(normalized);
        if (references and std.mem.indexOfScalar(u8, normalized, '&') != null) {
            const decoded = try entities.decodeAlloc(self.allocator, normalized, attribute, limit);
            self.allocator.free(normalized);
            return decoded;
        }
        if (normalized.len > limit) return error.OutputTooLarge;
        return normalized;
    }

    /// Free memory owned by a single token returned by `next()`.
    /// Safe no-op when the tokenizer uses an arena allocator that resets in bulk.
    pub fn freeToken(self: *Tokenizer, token: Token) void {
        switch (token) {
            .doctype => |d| d.deinit(self.allocator),
            .processing_instruction => |pi| {
                self.allocator.free(pi.target);
                self.allocator.free(pi.data);
            },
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
        // Missing end tag names are ignored without recursing for a run of </>.
        while (self.content_mode == .data and std.mem.startsWith(u8, self.input[self.pos..], "</>")) self.pos += 3;
        if (self.pos >= self.input.len) return .eof;

        switch (self.content_mode) {
            .rawtext, .rcdata, .script_data => return self.nextSpecial(),
            .cdata => return self.parseCdata(self.pos),
            .plaintext => return try self.nextPlaintext(),
            .data => {},
        }

        if (self.input[self.pos] == '<') {
            return try self.parseMarkup();
        }
        return try self.parseDataText();
    }

    /// Return the next complete HTML5 token if enough bytes are buffered, or
    /// `null` when `is_eof` is false and more input bytes are required to
    /// produce the exact same token as single-shot tokenization.
    pub fn nextStreaming(self: *Tokenizer, is_eof: bool) Error!?Token {
        while (true) {
            if (self.pos >= self.input.len) return if (is_eof) .eof else null;
            if (self.content_mode == .data and
                self.pos + 2 < self.input.len and
                self.input[self.pos] == '<' and
                self.input[self.pos + 1] == '/' and
                self.input[self.pos + 2] == '>')
            {
                self.pos += 3;
                continue;
            }
            if (!is_eof and !self.hasCompleteToken()) return null;
            return try self.next();
        }
    }

    /// The text at the end of the input that further input cannot make into something else, or null.
    /// To be called when there is no complete token.
    pub fn nextPartial(self: *Tokenizer) Error!?Token {
        const rest = self.input[self.pos..];
        var len = switch (self.content_mode) {
            .plaintext => rest.len,
            .data => if (rest.len > 0 and rest[0] == '<') 0 else rest.len,
            .rawtext, .rcdata => self.possibleEnd(rest),
            .script_data => script_data.scan(rest, self.special_tag).safe,
            .cdata => 0,
        };
        if (self.content_mode == .data or self.content_mode == .rcdata) len = possibleReference(rest[0..len]);
        if (len == rest.len and len != 0 and rest[len - 1] == '\r') len -= 1;
        if (len == 0) return null;
        const text = try self.textBytes(rest[0..len], self.content_mode, false);
        errdefer self.allocator.free(text);
        try self.countToken();
        self.pos += len;
        return .{ .text = text };
    }

    /// Where the end tag that the text goes until may begin.
    fn possibleEnd(self: *const Tokenizer, rest: []const u8) usize {
        const tag = self.special_tag;
        var from: usize = 0;
        while (std.mem.indexOfScalarPos(u8, rest, from, '<')) |at| : (from = at + 1) {
            const tail = rest[at + 1 ..];
            if (tail.len == 0) return at;
            if (tail[0] != '/') continue;
            const name = tail[1..];
            const known = @min(name.len, tag.len);
            if (!eqlIgnoreCaseAscii(name[0..known], tag[0..known])) continue;
            if (name.len <= tag.len or isEndTagDelimiter(name[tag.len])) return at;
        }
        return rest.len;
    }

    /// Where the reference begins that the text may end within.
    fn possibleReference(text: []const u8) usize {
        const longest = 40;
        const at = std.mem.lastIndexOfScalar(u8, text, '&') orelse return text.len;
        if (text.len - at > longest) return text.len;
        for (text[at + 1 ..]) |c| if (!std.ascii.isAlphanumeric(c) and c != '#') return text.len;
        return at;
    }

    fn hasCompleteToken(self: *const Tokenizer) bool {
        if (self.pos >= self.input.len) return false;
        switch (self.content_mode) {
            .plaintext => return false,
            .cdata => return std.mem.indexOf(u8, self.input[self.pos..], "]]>") != null,
            .rawtext, .rcdata, .script_data => {
                const at = self.specialEnd() orelse return false;
                return self.tagEnd(at + 2) != null;
            },
            .data => {
                if (self.input[self.pos] != '<') {
                    return std.mem.indexOfScalarPos(u8, self.input, self.pos, '<') != null;
                }
                const lt = self.pos;
                if (lt + 1 >= self.input.len) return false;
                const next_ch = self.input[lt + 1];

                if (next_ch == '!') {
                    const rem = self.input[lt + 2 ..];
                    if (rem.len == 0) return false;
                    if (rem.len == 1 and rem[0] == '-') return false;
                    if (std.mem.startsWith(u8, rem, "--")) {
                        const body = rem[2..];
                        if (body.len == 0) return false;
                        if (body[0] == '>') return true;
                        if (body.len == 1 and body[0] == '-') return false;
                        if (body[0] == '-' and body[1] == '>') return true;
                        var j: usize = 0;
                        while (j < body.len) : (j += 1) {
                            if (body[j] == '-' and j + 2 < body.len and body[j + 1] == '-' and body[j + 2] == '>') return true;
                            if (body[j] == '-' and j + 3 < body.len and body[j + 1] == '-' and body[j + 2] == '!' and body[j + 3] == '>') return true;
                        }
                        return false;
                    }
                    if (rem.len < 7 and eqlIgnoreCaseAscii(rem, "doctype"[0..rem.len])) return false;
                    if (rem.len >= 7 and eqlIgnoreCaseAscii(rem[0..7], "doctype")) {
                        return std.mem.indexOfScalar(u8, rem[7..], '>') != null;
                    }
                    if (rem.len < 7 and std.mem.startsWith(u8, "[CDATA[", rem)) return false;
                    if (self.allow_cdata and std.mem.startsWith(u8, rem, "[CDATA[")) {
                        return std.mem.indexOf(u8, rem[7..], "]]>") != null;
                    }
                    return std.mem.indexOfScalar(u8, rem, '>') != null;
                }

                if (next_ch == '?') {
                    return std.mem.indexOfScalar(u8, self.input[lt + 2 ..], '>') != null;
                }

                if (next_ch == '/') {
                    if (lt + 2 >= self.input.len) return false;
                    if (self.input[lt + 2] == '>') return true;
                    if (isAsciiAlpha(self.input[lt + 2])) return self.tagEnd(lt + 2) != null;
                    return std.mem.indexOfScalar(u8, self.input[lt + 2 ..], '>') != null;
                }

                if (isAsciiAlpha(next_ch)) {
                    return self.tagEnd(lt + 1) != null;
                }

                // Lone '<' not starting markup is immediately complete.
                return true;
            },
        }
    }

    /// End tags also pass through the attribute states. A quoted '>' does
    /// not finish a tag, and EOF anywhere in a tag discards it.
    fn tagEnd(self: *const Tokenizer, name_start: usize) ?usize {
        var i = name_start;
        while (i < self.input.len and !isEndTagDelimiter(self.input[i])) : (i += 1) {}
        if (i >= self.input.len) return null;

        while (i < self.input.len) {
            while (i < self.input.len and isWhitespace(self.input[i])) : (i += 1) {}
            if (i >= self.input.len) return null;

            if (self.input[i] == '>') return i + 1;
            if (self.input[i] == '/') {
                i += 1;
                if (i >= self.input.len) return null;
                if (self.input[i] == '>') return i + 1;
                continue;
            }

            const an_start = i;
            if (self.input[i] == '=') i += 1;
            while (i < self.input.len) : (i += 1) {
                const c = self.input[i];
                if (isWhitespace(c) or c == '/' or c == '>' or c == '=') break;
            }
            if (i >= self.input.len) return null;
            if (i == an_start) {
                i += 1;
                continue;
            }

            while (i < self.input.len and isWhitespace(self.input[i])) : (i += 1) {}
            if (i >= self.input.len) return null;

            if (self.input[i] == '=') {
                i += 1;
                while (i < self.input.len and isWhitespace(self.input[i])) : (i += 1) {}
                if (i >= self.input.len) return null;
                const qc = self.input[i];
                if (qc == '"' or qc == '\'') {
                    i += 1;
                    while (i < self.input.len and self.input[i] != qc) : (i += 1) {}
                    if (i >= self.input.len) return null;
                    i += 1;
                } else if (qc != '>') {
                    while (i < self.input.len) : (i += 1) {
                        const c = self.input[i];
                        if (isWhitespace(c) or c == '>') break;
                    }
                    if (i >= self.input.len) return null;
                }
            }
        }
        return null;
    }

    fn nextPlaintext(self: *Tokenizer) Error!Token {
        const raw = self.input[self.pos..];
        self.pos = self.input.len;
        const out = try self.textBytes(raw, .plaintext, false);
        errdefer self.allocator.free(out);
        try self.countToken();
        return .{ .text = out };
    }

    fn parseDataText(self: *Tokenizer) Error!Token {
        const start = self.pos;
        while (self.pos < self.input.len and self.input[self.pos] != '<') {
            self.pos += 1;
        }
        const raw = self.input[start..self.pos];
        const decoded = try self.textBytes(raw, .data, false);
        errdefer self.allocator.free(decoded);
        try self.countToken();
        return .{ .text = decoded };
    }

    /// Once a delimiter follows an appropriate end tag name the tokenizer
    /// commits to the tag, even if EOF will later discard it.
    fn specialEnd(self: *const Tokenizer) ?usize {
        const tag = self.special_tag;
        if (tag.len == 0) return null;
        const rest = self.input[self.pos..];
        if (self.content_mode == .script_data) {
            const at = script_data.scan(rest, tag).end orelse return null;
            return self.pos + at;
        }
        const at = self.possibleEnd(rest);
        if (rest.len - at <= 2 + tag.len) return null;
        return self.pos + at;
    }

    fn nextSpecial(self: *Tokenizer) Error!Token {
        const start = self.pos;
        const end = self.specialEnd() orelse self.input.len;
        if (start == end) {
            self.setContentMode(.data, "");
            return self.parseEndTag();
        }
        const out = try self.textBytes(self.input[start..end], self.content_mode, false);
        errdefer self.allocator.free(out);
        try self.countToken();
        self.pos = end;
        return .{ .text = out };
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

        if (next_ch == '?') return self.parseProcessingInstruction();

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
        if (self.allow_cdata and std.mem.startsWith(u8, rem, "[CDATA[")) {
            return try self.parseCdata(start + 7);
        }

        // Fallback bogus comment: <! ... >
        self.pos = start;
        return try self.parseBogusComment();
    }

    /// HTML processing instructions have a restricted target. Invalid or
    /// reserved targets become bogus comments, including the initial '?'.
    fn parseProcessingInstruction(self: *Tokenizer) Error!Token {
        self.pos += 1;
        const start = self.pos + 1;
        var i = start;
        if (i < self.input.len and !isAsciiAlpha(self.input[i]) and self.input[i] != '_')
            return self.parseBogusComment();
        while (i < self.input.len) : (i += 1) {
            const c = self.input[i];
            if (isWhitespace(c) or c == '?' or c == '>') break;
            if (!std.ascii.isAlphanumeric(c) and c != '-' and c != '_') return self.parseBogusComment();
        }
        const name = self.input[start..i];
        if (i < self.input.len and (eqlIgnoreCaseAscii(name, "xml") or eqlIgnoreCaseAscii(name, "xml-stylesheet")))
            return self.parseBogusComment();
        while (i < self.input.len and isWhitespace(self.input[i])) : (i += 1) {}
        const end = std.mem.indexOfScalarPos(u8, self.input, i, '>') orelse {
            self.pos = self.input.len;
            return .eof;
        };
        self.pos = end + 1;
        const data = self.input[i..if (end > i and self.input[end - 1] == '?') end - 1 else end];
        try self.countToken();
        const target = try self.allocator.dupe(u8, name[0..@min(name.len, self.limits.max_tag_name_bytes)]);
        errdefer self.allocator.free(target);
        return .{ .processing_instruction = .{
            .target = target,
            .data = try preprocess.copy(self.allocator, data[0..@min(data.len, self.limits.max_comment_bytes)], false, false),
        } };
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
            // At EOF the pending bytes of the end-dash, end, and end-bang
            // states have not been appended to the comment.
            const body = self.input[start..];
            const pending: usize = if (std.mem.endsWith(u8, body, "--!"))
                3
            else if (std.mem.endsWith(u8, body, "--"))
                2
            else if (std.mem.endsWith(u8, body, "-"))
                1
            else
                0;
            data_end = self.input.len - pending;
            self.pos = self.input.len;
        }

        const raw = self.input[start..data_end];
        try self.countToken();
        const bounded = preprocess.bounded(raw, self.limits.max_comment_bytes);
        return .{ .comment = try preprocess.copy(self.allocator, bounded, true, false) };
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
        try self.countToken();
        const bounded = preprocess.bounded(raw, self.limits.max_comment_bytes);
        return .{ .comment = try preprocess.copy(self.allocator, bounded, true, false) };
    }

    fn parseDoctype(self: *Tokenizer, start: usize) Error!Token {
        const end = std.mem.indexOfScalarPos(u8, self.input, start, '>') orelse self.input.len;
        const terminated = end < self.input.len;
        self.pos = end + @as(usize, @intFromBool(terminated));
        try self.countToken();
        return .{ .doctype = try doctype.parse(self.allocator, self.input[start..end], terminated, self.limits.max_tag_name_bytes, self.limits.max_attr_value_bytes) };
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
        self.content_mode = .data;
        return .{ .text = try self.textBytes(self.input[start..end], .cdata, false) };
    }

    fn parseEndTag(self: *Tokenizer) Error!Token {
        const name_start = self.pos + 2; // after '</'
        var i = name_start;
        while (i < self.input.len and !isEndTagDelimiter(self.input[i])) : (i += 1) {}
        const name_raw = self.input[name_start..i];
        self.pos = self.tagEnd(name_start) orelse {
            self.pos = self.input.len;
            return .eof;
        };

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
        var attrs: std.ArrayListUnmanaged(Attribute) = .empty;
        var emitted = false;
        defer if (!emitted) {
            self.allocator.free(name);
            for (attrs.items) |attr| {
                self.allocator.free(attr.name);
                self.allocator.free(attr.value);
            }
            attrs.deinit(self.allocator);
        };

        var complete = false;
        var self_closing = false;

        while (i < self.input.len) {
            // Skip whitespace before attribute name or end of tag.
            while (i < self.input.len and isWhitespace(self.input[i])) : (i += 1) {}
            if (i >= self.input.len) break;

            if (self.input[i] == '>') {
                i += 1;
                complete = true;
                break;
            }
            if (self.input[i] == '/') {
                i += 1;
                if (i < self.input.len and self.input[i] == '>') {
                    complete = true;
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

            const av_clamped = preprocess.bounded(av_raw, self.limits.max_attr_value_bytes);
            const attr_value = try self.textBytes(av_clamped, .data, true);
            errdefer self.allocator.free(attr_value);

            try attrs.append(self.allocator, .{
                .name = attr_name,
                .value = attr_value,
            });
        }

        self.pos = i;
        if (!complete) return .eof;
        try self.countToken();

        const owned_attrs = try attrs.toOwnedSlice(self.allocator);
        emitted = true;
        return .{
            .start_tag = .{
                .name = name,
                .attrs = owned_attrs,
                .self_closing = self_closing,
            },
        };
    }
};
