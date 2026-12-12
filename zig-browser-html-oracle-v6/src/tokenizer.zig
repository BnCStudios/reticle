const std = @import("std");

pub const Mode = enum { data, rcdata, rawtext, script, plaintext };
pub const Kind = enum { text, start_tag, end_tag, comment, doctype, processing_instruction };

pub const Span = struct { start: usize, end: usize };

pub const Doctype = struct {
    name: []const u8 = "",
    public_id: ?[]const u8 = null,
    system_id: ?[]const u8 = null,
    force_quirks: bool = false,
};
pub const Token = struct {
    kind: Kind,
    value: []const u8,
    mode: Mode = .data,
    closes_text_state: bool = false,
    self_closing: bool = false,
    // An ignored missing-name end tag is a marker, not a comment node.
    creates_node: bool = true,
    attributes: []const u8 = "",
    start_tag: ?Span = null,
    attributes_start: usize = 0,
    processing_target: []const u8 = "",
    doctype: Doctype = .{},

    /// Inspect the tokenizer's bounded raw attribute slice without allocating.
    /// Consume quoted/unquoted values, so text in a value is never a name.
    pub fn hasAnyAttribute(self: Token, names: []const []const u8) bool {
        const source = self.attributes;
        var i: usize = 0;
        while (i < source.len) {
            while (i < source.len and (whitespace(source[i]) or source[i] == '/')) i += 1;
            if (i == source.len) break;
            const start = i;
            i += 1;
            while (i < source.len and !whitespace(source[i]) and source[i] != '/' and source[i] != '=') i += 1;
            for (names) |name| if (eq(name, source[start..i])) return true;
            while (i < source.len and whitespace(source[i])) i += 1;
            if (i == source.len or source[i] != '=') continue;
            i += 1;
            while (i < source.len and whitespace(source[i])) i += 1;
            if (i == source.len) break;
            const q = source[i];
            if (q == '"' or q == '\'') {
                i += 1;
                while (i < source.len and source[i] != q) i += 1;
                if (i < source.len) i += 1;
            } else {
                while (i < source.len and !whitespace(source[i])) i += 1;
            }
        }
        return false;
    }
};

/// HTML callers decide whether the token enters a text element. Actual
/// tree construction supplies namespace/phase; byte prescan is speculative.
pub fn htmlTextMode(name: []const u8, scripting_enabled: bool) ?Mode {
    if (eq(name, "title") or eq(name, "textarea")) return .rcdata;
    if (eq(name, "script")) return .script;
    if (eq(name, "plaintext")) return .plaintext;
    if (scripting_enabled and eq(name, "noscript")) return .rawtext;
    for ([_][]const u8{ "style", "xmp", "iframe", "noembed", "noframes" }) |tag| {
        if (eq(name, tag)) return .rawtext;
    }
    return null;
}

/// Token slices borrow the original input. Callers bound input length and tree
/// size, normalize line breaks before parsing, and select the text state once
/// the tree builder has accepted a corresponding start tag.
pub const Tokenizer = struct {
    source: []const u8,
    pos: usize = 0,
    mode: Mode = .data,
    text_tag: []const u8 = "",
    // Set only when the adjusted current node is in a foreign namespace.
    allow_cdata: bool = false,

    pub fn enterText(self: *Tokenizer, mode: Mode, tag: []const u8) void {
        self.mode = mode;
        self.text_tag = tag;
    }

    pub fn next(self: *Tokenizer) ?Token {
        if (self.pos == self.source.len) return null;
        return switch (self.mode) {
            .data => self.nextData(),
            .plaintext => self.emitText(self.source.len, .plaintext),
            .rcdata, .rawtext, .script => if (self.text_tag.len == 0) self.emitText(self.source.len, self.mode) else self.nextRaw(),
        };
    }

    fn emitText(self: *Tokenizer, end: usize, mode: Mode) Token {
        const value = self.source[self.pos..end];
        self.pos = end;
        return .{ .kind = .text, .value = value, .mode = mode };
    }

    fn nextData(self: *Tokenizer) ?Token {
        const source = self.source;
        const start = self.pos;
        var i = start;
        while (i < source.len) : (i += 1) {
            if (source[i] != '<' or !markupAt(source, i)) continue;
            if (i != start) return self.emitText(i, .data);
            const tail = source[i..];
            if (std.mem.startsWith(u8, tail, "<!--")) return self.comment(i + 4);
            if (self.allow_cdata and std.mem.startsWith(u8, tail, "<![CDATA[")) return self.cdata(i + 9);
            if (tail.len >= 9 and eq(tail[0..9], "<!doctype")) {
                const begin = i + 9;
                const end = std.mem.indexOfScalarPos(u8, source, begin, '>') orelse source.len;
                self.pos = if (end == source.len) end else end + 1;
                return .{ .kind = .doctype, .value = source[begin..end], .doctype = parseDoctype(source[begin..end], end < source.len) };
            }
            if (tail[1] == '!') return self.bogus(i + 2);
            if (tail[1] == '?') return self.processingInstruction(i + 1);
            const close = tail[1] == '/';
            const name_start = i + 1 + @as(usize, @intFromBool(close));
            if (!std.ascii.isAlphabetic(source[name_start])) {
                // A missing end-tag name is ignored. Other malformed end tags
                // become bogus comments. Neither becomes a text node.
                if (source[name_start] == '>') {
                    self.pos = name_start + 1;
                    return .{ .kind = .comment, .value = "", .creates_node = false };
                }
                return self.bogus(name_start);
            }
            return self.tagToken(name_start, close);
        }
        return self.emitText(source.len, .data);
    }

    fn tagToken(self: *Tokenizer, name_start: usize, close: bool) ?Token {
        const source = self.source;
        var name_end = name_start;
        while (name_end < source.len and !tagDelimiter(source[name_end])) : (name_end += 1) {}
        const end = scanTagEnd(source, name_end) orelse {
            self.pos = source.len;
            return null;
        };
        self.pos = end.index + 1;
        const attrs_end = if (end.self_closing) end.index - 1 else end.index;
        return .{
            .kind = if (close) .end_tag else .start_tag,
            .value = source[name_start..name_end],
            .attributes = source[name_end..attrs_end],
            .start_tag = if (close) null else .{ .start = name_start - 1, .end = end.index + 1 },
            .attributes_start = name_end,
            .self_closing = end.self_closing,
        };
    }

    const DoctypeIdentifier = struct {
        value: []const u8,
        rest: []const u8,
        closed: bool,
    };

    fn doctypeIdentifier(raw: []const u8) ?DoctypeIdentifier {
        if (raw.len == 0 or raw[0] != '\'' and raw[0] != '"') return null;
        if (std.mem.indexOfScalarPos(u8, raw, 1, raw[0])) |end| {
            return .{ .value = raw[1..end], .rest = raw[end + 1 ..], .closed = true };
        }
        // The outer scanner stops at '>' even inside a quoted DOCTYPE
        // identifier. That abrupt delimiter (or EOF) preserves the
        // already consumed identifier and sets force-quirks.
        return .{ .value = raw[1..], .rest = "", .closed = false };
    }

    fn parseDoctype(raw: []const u8, terminated: bool) Doctype {
        const spaces = " \t\r\n\x0c";
        const content = std.mem.trimStart(u8, raw, spaces);
        const name_end = std.mem.indexOfAny(u8, content, spaces) orelse content.len;
        var result: Doctype = .{ .name = content[0..name_end], .force_quirks = true };
        if (name_end == 0) return result;
        var tail = std.mem.trimStart(u8, content[name_end..], spaces);
        if (tail.len == 0) {
            result.force_quirks = !terminated;
            return result;
        }
        if (tail.len < 6) return result;
        const is_public = eq(tail[0..6], "public");
        if (!is_public and !eq(tail[0..6], "system")) return result;
        tail = std.mem.trimStart(u8, tail[6..], spaces);
        if (is_public) {
            const public = doctypeIdentifier(tail) orelse return result;
            result.public_id = public.value;
            if (!public.closed) return result;
            tail = std.mem.trimStart(u8, public.rest, spaces);
            if (tail.len == 0) {
                result.force_quirks = !terminated;
                return result;
            }
        }
        const system = doctypeIdentifier(tail) orelse return result;
        result.system_id = system.value;
        if (!system.closed) return result;
        // Junk after a complete system identifier enters bogus DOCTYPE
        // without changing the force-quirks flag.
        result.force_quirks = !terminated and std.mem.trimStart(u8, system.rest, spaces).len == 0;
        return result;
    }

    const ScriptEscaping = enum {
        data,
        escaped,
        escaped_dash,
        escaped_dash_dash,
        double_escaped,
        double_escaped_dash,
        double_escaped_dash_dash,

        fn advance(self: ScriptEscaping, c: u8) ScriptEscaping {
            return switch (self) {
                .data => .data,
                .escaped => if (c == '-') .escaped_dash else .escaped,
                .escaped_dash => if (c == '-') .escaped_dash_dash else .escaped,
                .escaped_dash_dash => switch (c) {
                    '-' => .escaped_dash_dash,
                    '>' => .data,
                    else => .escaped,
                },
                .double_escaped => if (c == '-') .double_escaped_dash else .double_escaped,
                .double_escaped_dash => if (c == '-') .double_escaped_dash_dash else .double_escaped,
                .double_escaped_dash_dash => switch (c) {
                    '-' => .double_escaped_dash_dash,
                    '>' => .data,
                    else => .double_escaped,
                },
            };
        }
    };

    fn nextRaw(self: *Tokenizer) ?Token {
        const source = self.source;
        const mode = self.mode;
        const name = self.text_tag;
        if (name.len == 0) return self.emitText(source.len, mode);
        var cursor = self.pos;
        var script_state: ScriptEscaping = .data;
        while (cursor < source.len) {
            const at = cursor;
            cursor += 1;
            if (mode == .script) {
                if (script_state == .data and std.mem.startsWith(u8, source[at..], "<!--")) {
                    // The escape-start and escape-start-dash states have
                    // consumed two dashes. A following '>' closes the
                    // escaped region even without two further dashes.
                    script_state = .escaped_dash_dash;
                    cursor = at + 4;
                    continue;
                }
                if (source[at] == '<') {
                    switch (script_state) {
                        .escaped, .escaped_dash, .escaped_dash_dash => {
                            script_state = .escaped;
                            if (nameFollowedByDelimiter(source, cursor, "script")) {
                                script_state = .double_escaped;
                                // The delimiter belongs to double-escape
                                // start, not to the new ordinary state.
                                cursor += "script".len + 1;
                                continue;
                            }
                        },
                        .double_escaped, .double_escaped_dash, .double_escaped_dash_dash => {
                            script_state = .double_escaped;
                            if (cursor < source.len and source[cursor] == '/' and
                                nameFollowedByDelimiter(source, cursor + 1, "script"))
                            {
                                script_state = .escaped;
                                cursor += 1 + "script".len + 1;
                            }
                            continue;
                        },
                        .data => {},
                    }
                } else {
                    script_state = script_state.advance(source[at]);
                    continue;
                }
            }
            if (source[at] != '<' or cursor >= source.len or source[cursor] != '/' or
                !nameFollowedByDelimiter(source, cursor + 1, name)) continue;
            if (at != self.pos) return self.emitText(at, mode);
            self.mode = .data;
            self.text_tag = "";
            var close = self.tagToken(cursor + 1, true) orelse return null;
            close.closes_text_state = true;
            return close;
        }
        return self.emitText(source.len, mode);
    }

    fn cdata(self: *Tokenizer, start: usize) Token {
        const source = self.source;
        const end = std.mem.indexOfPos(u8, source, start, "]]>") orelse source.len;
        self.pos = if (end == source.len) end else end + 3;
        if (start == end) return .{ .kind = .comment, .value = "", .creates_node = false };
        return .{ .kind = .text, .value = source[start..end], .mode = .rawtext };
    }

    // The HTML processing-instruction states are not XML parsing. A valid
    // instruction is inert metadata and either '>' or '?>' ends it.
    fn processingInstruction(self: *Tokenizer, question: usize) ?Token {
        const source = self.source;
        const target_start = question + 1;
        if (target_start == source.len) {
            self.pos = source.len;
            return null;
        }
        const first = source[target_start];
        if (!std.ascii.isAlphabetic(first) and first != '_') return self.bogus(question);
        var target_end = target_start + 1;
        while (target_end < source.len) : (target_end += 1) {
            const c = source[target_end];
            if (whitespace(c) or c == '?' or c == '>') break;
            if (!std.ascii.isAlphanumeric(c) and c != '-' and c != '_') return self.bogus(question);
        }
        if (target_end == source.len) {
            self.pos = source.len;
            return null;
        }
        const target = source[target_start..target_end];
        if (eq(target, "xml") or eq(target, "xml-stylesheet")) return self.bogus(question);
        var data_start = target_end;
        while (data_start < source.len and whitespace(source[data_start])) data_start += 1;
        const close = std.mem.indexOfScalarPos(u8, source, data_start, '>') orelse {
            self.pos = source.len;
            return null;
        };
        const data_end = if (close > data_start and source[close - 1] == '?') close - 1 else close;
        self.pos = close + 1;
        return .{
            .kind = .processing_instruction,
            .value = source[data_start..data_end],
            .processing_target = target,
        };
    }

    fn bogus(self: *Tokenizer, start: usize) Token {
        const source = self.source;
        const end = std.mem.indexOfScalarPos(u8, source, start, '>') orelse source.len;
        self.pos = if (end == source.len) end else end + 1;
        return .{ .kind = .comment, .value = source[start..end] };
    }

    fn comment(self: *Tokenizer, start: usize) Token {
        const source = self.source;
        const tail = source[start..];
        var end: usize = source.len;
        var closer: usize = 0;
        if (std.mem.startsWith(u8, tail, ">")) {
            end = start;
            closer = 1;
        } else if (std.mem.startsWith(u8, tail, "->")) {
            end = start;
            closer = 2;
        } else {
            var i = start;
            while (std.mem.indexOfScalarPos(u8, source, i, '-')) |at| {
                i = at + 1;
                if (std.mem.startsWith(u8, source[at..], "-->")) {
                    end = at;
                    closer = 3;
                    break;
                }
                if (std.mem.startsWith(u8, source[at..], "--!>")) {
                    end = at;
                    closer = 4;
                    break;
                }
            }
        }
        if (closer == 0) {
            // EOF in comment-start-dash, comment-end-dash, comment-end,
            // or comment-end-bang emits without their pending delimiter
            // bytes. Extra earlier dashes were already comment data.
            var pending: usize = 0;
            if (std.mem.endsWith(u8, tail, "--!")) {
                pending = 3;
            } else if (std.mem.endsWith(u8, tail, "--")) {
                pending = 2;
            } else if (std.mem.endsWith(u8, tail, "-")) {
                pending = 1;
            }
            end -= pending;
        }
        self.pos = if (closer == 0) source.len else end + closer;
        return .{ .kind = .comment, .value = source[start..end] };
    }
};

pub fn eq(a: []const u8, b: []const u8) bool {
    return std.ascii.eqlIgnoreCase(a, b);
}

pub fn isVoid(name: []const u8) bool {
    for ([_][]const u8{ "area", "base", "br", "col", "embed", "hr", "img", "input", "link", "meta", "param", "source", "track", "wbr" }) |tag| {
        if (eq(name, tag)) return true;
    }
    return false;
}

pub fn whitespace(c: u8) bool {
    return switch (c) {
        ' ', '\t', '\n', '\r', '\x0c' => true,
        else => false,
    };
}

fn tagDelimiter(c: u8) bool {
    return whitespace(c) or c == '/' or c == '>';
}

fn nameFollowedByDelimiter(source: []const u8, at: usize, name: []const u8) bool {
    return at < source.len and name.len < source.len - at and
        eq(source[at..][0..name.len], name) and tagDelimiter(source[at + name.len]);
}

fn markupAt(source: []const u8, i: usize) bool {
    if (i + 1 == source.len) return false;
    return switch (source[i + 1]) {
        '!', '?' => true,
        '/' => i + 2 < source.len,
        else => std.ascii.isAlphabetic(source[i + 1]),
    };
}

const End = struct { index: usize, self_closing: bool };

/// Scan just the token boundary. In an unquoted value '/' or another '=' is
/// value text, and a quote is only special at the start of an attribute value.
fn scanTagEnd(source: []const u8, from: usize) ?End {
    const State = enum { before_name, name, after_name, before_value, unquoted, quoted, after_quoted, slash };
    var state: State = .before_name;
    var quote: u8 = 0;
    var i = from;
    while (i < source.len) {
        const c = source[i];
        switch (state) {
            .before_name => {
                if (c == '>') return .{ .index = i, .self_closing = false };
                if (c == '/') {
                    state = .slash;
                } else if (!whitespace(c)) state = .name;
            },
            .name => {
                if (c == '=') {
                    state = .before_value;
                } else if (tagDelimiter(c)) {
                    state = .after_name;
                    continue;
                }
            },
            .after_name => {
                if (c == '=') {
                    state = .before_value;
                } else if (!whitespace(c)) {
                    state = .before_name;
                    continue;
                }
            },
            .before_value => {
                if (c == '\'' or c == '"') {
                    state = .quoted;
                    quote = c;
                } else if (c == '>') {
                    return .{ .index = i, .self_closing = false };
                } else if (!whitespace(c)) state = .unquoted;
            },
            .unquoted => {
                if (c == '>') return .{ .index = i, .self_closing = false };
                if (whitespace(c)) state = .before_name;
            },
            .quoted => {
                if (c == quote) state = .after_quoted;
            },
            .after_quoted => {
                state = .before_name;
                continue;
            },
            .slash => {
                if (c == '>') return .{ .index = i, .self_closing = true };
                state = .before_name;
                continue;
            },
        }
        i += 1;
    }
    return null;
}

test "element boundary follows HTML quoted and unquoted attribute states" {
    var t: Tokenizer = .{ .source = "<a x=' > ' y=/>hi<br x=z/><b x=u />done" };
    const a = t.next().?;
    try std.testing.expectEqual(.start_tag, a.kind);
    try std.testing.expectEqualStrings("a", a.value);
    try std.testing.expectEqualStrings(" x=' > ' y=/", a.attributes);
    try std.testing.expect(!a.self_closing);
    try std.testing.expectEqualStrings("hi", t.next().?.value);
    const b = t.next().?;
    try std.testing.expect(isVoid(b.value));
    try std.testing.expect(!b.self_closing);
    try std.testing.expect(t.next().?.self_closing);
    try std.testing.expectEqualStrings("done", t.next().?.value);
    try std.testing.expect(t.next() == null);
}

test "data retains literal less-than and comment boundaries" {
    var t: Tokenizer = .{ .source = "a < 3 <# x<!-->b<!bad>c<!--last" };
    try std.testing.expectEqualStrings("a < 3 <# x", t.next().?.value);
    try std.testing.expectEqual(.comment, t.next().?.kind);
    try std.testing.expectEqualStrings("b", t.next().?.value);
    try std.testing.expectEqual(.comment, t.next().?.kind);
    try std.testing.expectEqualStrings("c", t.next().?.value);
    try std.testing.expectEqualStrings("last", t.next().?.value);
    try std.testing.expect(t.next() == null);
}

test "RCDATA retains literal tags, and accepts correctly delimited case-insensitive end" {
    var t: Tokenizer = .{ .source = "<Title>A &amp; <p> </titleExtra> </TITLE >after" };
    const tag = t.next().?.value;
    t.enterText(.rcdata, tag);
    const text = t.next().?;
    try std.testing.expectEqual(.rcdata, text.mode);
    try std.testing.expectEqualStrings("A &amp; <p> </titleExtra> ", text.value);
    try std.testing.expectEqual(.end_tag, t.next().?.kind);
    try std.testing.expectEqualStrings("after", t.next().?.value);
}

test "script closes only once out of the double-escaped script state" {
    var t: Tokenizer = .{ .source = "<script><!--<script>in</script>still-->after</SCRIPT><p>later" };
    t.enterText(.script, t.next().?.value);
    try std.testing.expectEqualStrings("<!--<script>in</script>still-->after", t.next().?.value);
    try std.testing.expectEqual(.end_tag, t.next().?.kind);
    try std.testing.expectEqualStrings("p", t.next().?.value);
}

test "incomplete normal tags are dropped; incomplete openers remain literal" {
    var t: Tokenizer = .{ .source = "hello<element value='x" };
    try std.testing.expectEqualStrings("hello", t.next().?.value);
    try std.testing.expect(t.next() == null);
    t = .{ .source = "hello</" };
    try std.testing.expectEqualStrings("hello</", t.next().?.value);
    try std.testing.expect(t.next() == null);
}

test "a missing-name end tag is ignored, unlike a real or bogus comment" {
    var t: Tokenizer = .{ .source = "a</>b<?bad:note>c<!-- normal -->d" };
    try std.testing.expectEqualStrings("a", t.next().?.value);
    try std.testing.expect(!t.next().?.creates_node);
    try std.testing.expectEqualStrings("b", t.next().?.value);
    const bogus_comment = t.next().?;
    try std.testing.expect(bogus_comment.creates_node);
    try std.testing.expectEqualStrings("?bad:note", bogus_comment.value);
    try std.testing.expectEqualStrings("c", t.next().?.value);
    try std.testing.expect(t.next().?.creates_node);
    try std.testing.expectEqualStrings("d", t.next().?.value);
}

test "fixed sample corpus always consumes input in every text state" {
    const samples = [_][]const u8{
        "",                               "<",               "</",         "<!--",                                             "<!>", "<<<<<", "<x =a ' x=b/>", "abc</q/",
        "<!--<script>sample</script>-->", "<q foo='>  <' >", "<!--!----!", "<style>p { background: url('x>y') }</style><!a >",
    };
    for (samples) |source| {
        for (std.enums.values(Mode)) |mode| {
            var t: Tokenizer = .{ .source = source };
            t.enterText(mode, "q");
            var pos: usize = 0;
            while (t.next()) |token| {
                try std.testing.expect(t.pos > pos and t.pos <= source.len);
                if (token.kind == .text) try std.testing.expect(token.value.len > 0);
                pos = t.pos;
            }
            try std.testing.expectEqual(source.len, t.pos);
        }
    }
}

test "CDATA is literal only with an explicitly selected foreign namespace" {
    const source = "<![CDATA[a<b & c]]>tail";
    var t: Tokenizer = .{ .source = source, .allow_cdata = true };
    const literal = t.next().?;
    try std.testing.expectEqual(.text, literal.kind);
    try std.testing.expectEqual(.rawtext, literal.mode);
    try std.testing.expectEqualStrings("a<b & c", literal.value);
    try std.testing.expectEqualStrings("tail", t.next().?.value);
    t = .{ .source = source };
    try std.testing.expectEqual(.comment, t.next().?.kind);
    try std.testing.expectEqualStrings("tail", t.next().?.value);
}

test "comment EOF discards just the pending delimiter state" {
    const cases = [_]struct { input: []const u8, expected: []const u8 }{
        .{ .input = "<!---", .expected = "" },
        .{ .input = "<!--x-", .expected = "x" },
        .{ .input = "<!--x-----", .expected = "x---" },
        .{ .input = "<!--x--!", .expected = "x" },
        .{ .input = "<!--x--!!", .expected = "x--!!" },
        .{ .input = "<!bogus--", .expected = "bogus--" },
    };
    for (cases) |c| {
        var scanner: Tokenizer = .{ .source = c.input };
        const emitted = scanner.next().?;
        try std.testing.expectEqual(Kind.comment, emitted.kind);
        try std.testing.expectEqualStrings(c.expected, emitted.value);
        try std.testing.expect(scanner.next() == null);
    }
}

test "processing instruction states distinguish target, data, fallback, and EOF" {
    var t: Tokenizer = .{ .source = "<?_Go-2 a??><?xml><?bad:target><?unclosed data?" };
    const first = t.next().?;
    try std.testing.expectEqual(Kind.processing_instruction, first.kind);
    try std.testing.expectEqualStrings("_Go-2", first.processing_target);
    try std.testing.expectEqualStrings("a?", first.value);
    const reserved = t.next().?;
    try std.testing.expectEqual(Kind.comment, reserved.kind);
    try std.testing.expectEqualStrings("?xml", reserved.value);
    const invalid = t.next().?;
    try std.testing.expectEqual(Kind.comment, invalid.kind);
    try std.testing.expectEqualStrings("?bad:target", invalid.value);
    try std.testing.expect(t.next() == null);
    try std.testing.expect(t.next() == null);
}

test "DOCTYPE records preserve partial identifiers and separate EOF and bogus states" {
    var tokenizer: Tokenizer = .{ .source = "<!DOCTYPE html PUBLIC 'partial>after" };
    const public = tokenizer.next().?.doctype;
    try std.testing.expect(public.force_quirks);
    try std.testing.expectEqualStrings("partial", public.public_id.?);
    try std.testing.expectEqualStrings("after", tokenizer.next().?.value);
    tokenizer = .{ .source = "<!DOCTYPE html SYSTEM 'complete'" };
    const eof = tokenizer.next().?.doctype;
    try std.testing.expect(eof.force_quirks);
    try std.testing.expectEqualStrings("complete", eof.system_id.?);
    tokenizer = .{ .source = "<!DOCTYPE html SYSTEM 'complete' junk" };
    const bogus = tokenizer.next().?.doctype;
    try std.testing.expect(!bogus.force_quirks);
    try std.testing.expectEqualStrings("complete", bogus.system_id.?);
}

test "script escape-start dash-dash can return to data on the immediate closing bracket" {
    for ([_][]const u8{ "<!--><script>", "<!---><script>" }) |text| {
        const a = std.testing.allocator;
        const input = try std.fmt.allocPrint(a, "{s}</script><p>", .{text});
        defer a.free(input);
        var tokenizer: Tokenizer = .{ .source = input };
        tokenizer.enterText(.script, "script");
        try std.testing.expectEqualStrings(text, tokenizer.next().?.value);
        try std.testing.expectEqual(Kind.end_tag, tokenizer.next().?.kind);
        try std.testing.expectEqualStrings("p", tokenizer.next().?.value);
    }
}
