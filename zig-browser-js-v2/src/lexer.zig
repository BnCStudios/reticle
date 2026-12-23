//! Bounded ES2020+ JavaScript lexer.
//!
//! Supports decimal/hex/octal/binary/scientific numbers, single/double strings
//! with escapes, template literals with `${expr}` interpolation, identifiers,
//! keywords, ES2020 operators, comments, and strict input/token limits.

const std = @import("std");
const bigint = @import("bigint.zig");
const numbers = @import("numbers.zig");

pub const Limits = struct {
    max_input_bytes: usize = 2 * 1024 * 1024,
    max_tokens: usize = 200_000,
    max_string_bytes: usize = 256 * 1024,
    max_template_depth: usize = 32,
};

pub const Error = error{
    OutOfMemory,
    InputTooLarge,
    TooManyTokens,
    StringTooLarge,
    TemplateDepthExceeded,
    InvalidSyntax,
};

pub const TokenKind = enum {
    eof,
    number,
    bigint,
    string,
    ident,
    /// `#name`; the lexeme has no `#`.
    private_name,
    /// A keyword written with an escape: only good as a property name.
    escaped_keyword,
    regex,
    template_no_sub,
    template_head,
    template_middle,
    template_tail,

    // Keywords
    kw_let,
    kw_const,
    kw_var,
    kw_function,
    kw_return,
    kw_if,
    kw_else,
    kw_while,
    kw_do,
    kw_for,
    kw_of,
    kw_in,
    kw_switch,
    kw_case,
    kw_default,
    kw_break,
    kw_continue,
    kw_try,
    kw_catch,
    kw_finally,
    kw_throw,
    kw_new,
    kw_class,
    kw_extends,
    kw_super,
    kw_this,
    kw_true,
    kw_false,
    kw_null,
    kw_typeof,
    kw_void,
    kw_delete,
    kw_instanceof,
    kw_static,

    // Punctuation
    l_paren,
    r_paren,
    l_brace,
    r_brace,
    l_bracket,
    r_bracket,
    semicolon,
    comma,
    colon,
    dot,
    ellipsis,
    question,
    question_dot,
    arrow,

    // Operators
    plus,
    minus,
    star,
    slash,
    percent,
    star_star,
    plus_plus,
    minus_minus,
    bang,
    tilde,
    eq,
    eq_eq,
    eq_eq_eq,
    bang_eq,
    bang_eq_eq,
    lt,
    lt_eq,
    gt,
    gt_eq,
    amp,
    pipe,
    caret,
    amp_amp,
    pipe_pipe,
    question_question,
    lt_lt,
    gt_gt,
    gt_gt_gt,
    plus_eq,
    minus_eq,
    star_eq,
    slash_eq,
    percent_eq,
    star_star_eq,
    amp_eq,
    pipe_eq,
    caret_eq,
    lt_lt_eq,
    gt_gt_eq,
    gt_gt_gt_eq,
    amp_amp_eq,
    pipe_pipe_eq,
    question_question_eq,
};

pub const Token = struct {
    kind: TokenKind,
    lexeme: []const u8,
    regex_flags: []const u8 = "",
    /// Template segments: the source text, and whether it has no cooked value.
    raw: []const u8 = "",
    bad_escape: bool = false,
    /// Has an octal escape or a leading zero, which strict code does not allow.
    legacy_octal: bool = false,
    number_val: f64 = 0,
    /// A name written with escapes, which is never a contextual keyword.
    escaped: bool = false,
    line: u32 = 1,
    had_newline_before: bool = false,
    /// Where the token is in the source.
    start: u32 = 0,
    end: u32 = 0,
};

fn isIdentStart(c: u8) bool {
    return (c >= 'a' and c <= 'z') or
        (c >= 'A' and c <= 'Z') or
        c == '_' or c == '$' or c >= 0x80;
}

fn isIdentContinue(c: u8) bool {
    return isIdentStart(c) or (c >= '0' and c <= '9');
}

fn isDigit(c: u8) bool {
    return c >= '0' and c <= '9';
}

fn hexVal(c: u8) ?u8 {
    if (c >= '0' and c <= '9') return c - '0';
    if (c >= 'a' and c <= 'f') return 10 + (c - 'a');
    if (c >= 'A' and c <= 'F') return 10 + (c - 'A');
    return null;
}

fn keywordKind(ident: []const u8) TokenKind {
    const map = std.StaticStringMap(TokenKind).initComptime(.{
        .{ "let", .kw_let },
        .{ "const", .kw_const },
        .{ "var", .kw_var },
        .{ "function", .kw_function },
        .{ "return", .kw_return },
        .{ "if", .kw_if },
        .{ "else", .kw_else },
        .{ "while", .kw_while },
        .{ "do", .kw_do },
        .{ "for", .kw_for },
        .{ "of", .kw_of },
        .{ "in", .kw_in },
        .{ "switch", .kw_switch },
        .{ "case", .kw_case },
        .{ "default", .kw_default },
        .{ "break", .kw_break },
        .{ "continue", .kw_continue },
        .{ "try", .kw_try },
        .{ "catch", .kw_catch },
        .{ "finally", .kw_finally },
        .{ "throw", .kw_throw },
        .{ "new", .kw_new },
        .{ "class", .kw_class },
        .{ "extends", .kw_extends },
        .{ "super", .kw_super },
        .{ "this", .kw_this },
        .{ "true", .kw_true },
        .{ "false", .kw_false },
        .{ "null", .kw_null },
        .{ "typeof", .kw_typeof },
        .{ "void", .kw_void },
        .{ "delete", .kw_delete },
        .{ "instanceof", .kw_instanceof },
        .{ "static", .kw_static },
    });
    return map.get(ident) orelse .ident;
}

pub const Lexer = struct {
    allocator: std.mem.Allocator,
    src: []const u8,
    pos: usize = 0,
    line: u32 = 1,
    limits: Limits,
    token_start: usize = 0,
    token_count: usize = 0,
    /// Tracks nested `{` depth inside `${...}` template expressions.
    template_brace_stack: [32]u32 = @splat(0),
    template_depth: usize = 0,
    prev_kind: ?TokenKind = null,
    /// What each open bracket began, to tell a regular expression from a division
    /// after it closes.
    brackets: std.ArrayListUnmanaged(Bracket) = .empty,
    /// The bracket closed by the previous token.
    closed: Bracket = .group,
    saw_octal: bool = false,

    const Bracket = enum { group, condition, block, expression };

    pub fn init(allocator: std.mem.Allocator, src: []const u8, limits: Limits) Error!Lexer {
        if (src.len > limits.max_input_bytes) return error.InputTooLarge;
        return .{
            .allocator = allocator,
            .src = src,
            .limits = limits,
        };
    }

    pub fn tokenizeAll(self: *Lexer) Error![]Token {
        var list: std.ArrayListUnmanaged(Token) = .empty;
        errdefer list.deinit(self.allocator);
        while (true) {
            const tok = try self.nextToken();
            try list.append(self.allocator, tok);
            if (tok.kind == .eof) break;
        }
        return try list.toOwnedSlice(self.allocator);
    }

    fn countToken(self: *Lexer) Error!void {
        if (self.token_count >= self.limits.max_tokens) return error.TooManyTokens;
        self.token_count += 1;
    }

    fn skipWhitespaceAndComments(self: *Lexer) Error!bool {
        var saw_nl = false;
        while (self.pos < self.src.len) {
            const c = self.src[self.pos];
            if (c == '\r') saw_nl = true;
            if (c == ' ' or c == '\t' or c == '\r' or c == 0x0b or c == 0x0c) {
                self.pos += 1;
                continue;
            }
            if (c == '\n') {
                self.pos += 1;
                self.line += 1;
                saw_nl = true;
                continue;
            }
            if (c >= 0x80) {
                const len = bigint.whitespaceLen(self.src[self.pos..]);
                if (len == 0) break;
                if (self.atLineSeparator()) saw_nl = true;
                self.pos += len;
                continue;
            }
            if (c == '/' and self.pos + 1 < self.src.len) {
                const n = self.src[self.pos + 1];
                if (n == '/') {
                    self.pos += 2;
                    while (self.pos < self.src.len and self.src[self.pos] != '\n' and self.src[self.pos] != '\r' and !self.atLineSeparator()) : (self.pos += 1) {}
                    continue;
                }
                if (n == '*') {
                    self.pos += 2;
                    var closed = false;
                    while (self.pos + 1 < self.src.len) : (self.pos += 1) {
                        if (self.src[self.pos] == '\n') {
                            self.line += 1;
                            saw_nl = true;
                        }
                        if (self.src[self.pos] == '\r' or self.atLineSeparator()) saw_nl = true;
                        if (self.src[self.pos] == '*' and self.src[self.pos + 1] == '/') {
                            self.pos += 2;
                            closed = true;
                            break;
                        }
                    }
                    if (!closed) return error.InvalidSyntax;
                    continue;
                }
            }
            break;
        }
        return saw_nl;
    }

    /// U+2028 or U+2029, which end a line like a newline does.
    fn atLineSeparator(self: *const Lexer) bool {
        const rest = self.src[self.pos..];
        return rest.len >= 3 and rest[0] == 0xe2 and rest[1] == 0x80 and (rest[2] == 0xa8 or rest[2] == 0xa9);
    }

    fn canStartRegex(self: *const Lexer) bool {
        const k = self.prev_kind orelse return true;
        return switch (k) {
            .ident,
            .private_name,
            .escaped_keyword,
            .number,
            .bigint,
            .string,
            .regex,
            .template_no_sub,
            .template_tail,
            .kw_this,
            .kw_true,
            .kw_false,
            .kw_null,
            .kw_super,
            .r_bracket,
            .plus_plus,
            .minus_minus,
            => false,
            .r_paren => self.closed == .condition,
            .r_brace => self.closed == .block,
            else => true,
        };
    }

    fn openBracket(self: *Lexer, kind: TokenKind) Error!void {
        const prev = self.prev_kind orelse .semicolon;
        const bracket: Bracket = switch (kind) {
            .l_paren => switch (prev) {
                .kw_if, .kw_while, .kw_for => .condition,
                else => .group,
            },
            .l_brace => switch (prev) {
                .semicolon, .l_brace, .r_brace, .r_paren, .arrow, .kw_else, .kw_do, .kw_try, .kw_finally, .kw_catch, .kw_static, .ident => .block,
                // After a label or a `case`, unless in an object literal or a group.
                .colon => if (self.brackets.items.len == 0 or self.brackets.items[self.brackets.items.len - 1] == .block) .block else .expression,
                else => .expression,
            },
            else => .group,
        };
        try self.brackets.append(self.allocator, bracket);
    }

    pub fn nextToken(self: *Lexer) Error!Token {
        self.saw_octal = false;
        var tok = try self.nextTokenInner();
        tok.legacy_octal = self.saw_octal;
        tok.start = @intCast(self.token_start);
        tok.end = @intCast(self.pos);
        switch (tok.kind) {
            .l_paren, .l_brace, .l_bracket => try self.openBracket(tok.kind),
            .r_paren, .r_brace, .r_bracket => self.closed = self.brackets.pop() orelse .block,
            else => {},
        }
        self.prev_kind = tok.kind;
        return tok;
    }

    fn nextTokenInner(self: *Lexer) Error!Token {
        const had_nl = try self.skipWhitespaceAndComments();
        self.token_start = self.pos;
        try self.countToken();

        if (self.pos >= self.src.len) {
            return .{ .kind = .eof, .lexeme = "", .line = self.line, .had_newline_before = had_nl };
        }

        const start_line = self.line;
        const c = self.src[self.pos];

        // Template literal continuation when closing `}` matches `${`.
        if (c == '}' and self.template_depth > 0) {
            if (self.template_brace_stack[self.template_depth - 1] == 0) {
                self.pos += 1;
                return try self.lexTemplateSegment(false, start_line, had_nl);
            } else {
                self.template_brace_stack[self.template_depth - 1] -= 1;
                self.pos += 1;
                return .{ .kind = .r_brace, .lexeme = "}", .line = start_line, .had_newline_before = had_nl };
            }
        }
        if (c == '{' and self.template_depth > 0) {
            self.template_brace_stack[self.template_depth - 1] += 1;
            self.pos += 1;
            return .{ .kind = .l_brace, .lexeme = "{", .line = start_line, .had_newline_before = had_nl };
        }

        // Template literal start.
        if (c == '`') {
            self.pos += 1;
            return try self.lexTemplateSegment(true, start_line, had_nl);
        }

        // Strings.
        if (c == '"' or c == '\'') {
            return try self.lexString(c, start_line, had_nl);
        }

        // Numbers (including leading `.5`).
        if (isDigit(c) or (c == '.' and self.pos + 1 < self.src.len and isDigit(self.src[self.pos + 1]))) {
            return try self.lexNumber(start_line, had_nl);
        }

        // Identifiers & keywords.
        if (isIdentStart(c) or c == '\\' or c == '#') {
            if (c == '#') {
                self.pos += 1;
                if (self.pos >= self.src.len or !(isIdentStart(self.src[self.pos]) or self.src[self.pos] == '\\')) return error.InvalidSyntax;
            }
            const ident, const escaped = try self.lexIdentName();
            const kind: TokenKind = if (c == '#') .private_name else keywordKind(ident);
            return .{
                .kind = if (!escaped) kind else switch (kind) {
                    // These are names unless they are where they mean something.
                    .ident, .kw_let, .kw_of, .kw_static => .ident,
                    .private_name => .private_name,
                    else => .escaped_keyword,
                },
                .lexeme = ident,
                .escaped = escaped,
                .line = start_line,
                .had_newline_before = had_nl,
            };
        }

        // Regular expression literal.
        if (c == '/' and self.canStartRegex()) {
            return try self.lexRegex(start_line, had_nl);
        }

        // Operators and punctuation.
        return try self.lexOperator(start_line, had_nl);
    }

    /// The identifier at the current position, and whether it has escapes.
    fn lexIdentName(self: *Lexer) Error!struct { []const u8, bool } {
        const start = self.pos;
        while (self.pos < self.src.len and isIdentContinue(self.src[self.pos])) {
            if (self.src[self.pos] >= 0x80 and bigint.whitespaceLen(self.src[self.pos..]) > 0) break;
            self.pos += 1;
        }
        if (self.pos >= self.src.len or self.src[self.pos] != '\\') return .{ self.src[start..self.pos], false };
        var out: std.ArrayListUnmanaged(u8) = .empty;
        errdefer out.deinit(self.allocator);
        try out.appendSlice(self.allocator, self.src[start..self.pos]);
        while (self.pos < self.src.len) {
            const c = self.src[self.pos];
            if (c == '\\') {
                self.pos += 1;
                if (self.pos >= self.src.len or self.src[self.pos] != 'u') return error.InvalidSyntax;
                const at = out.items.len;
                try self.appendEscape(&out);
                const valid = if (at == 0) isIdentStart(out.items[at]) else isIdentContinue(out.items[at]);
                if (!valid or !isIdentEscape(out.items[at..], at == 0)) return error.InvalidSyntax;
            } else if (isIdentContinue(c)) {
                try out.append(self.allocator, c);
                self.pos += 1;
            } else break;
        }
        return .{ try out.toOwnedSlice(self.allocator), true };
    }

    /// Whether a name can contain, or start with, this character. Only those that
    /// matter outside of ASCII are told apart: joiners, spaces and VERTICAL TILDE.
    fn isIdentEscape(char: []const u8, at_start: bool) bool {
        if (bigint.whitespaceLen(char) > 0 or std.mem.eql(u8, char, "\u{2E2F}")) return false;
        return !at_start or !(std.mem.eql(u8, char, "\u{200C}") or std.mem.eql(u8, char, "\u{200D}"));
    }

    /// Four hexadecimal digits.
    fn lexHex4(self: *Lexer) Error!u32 {
        if (self.pos + 4 > self.src.len) return error.InvalidSyntax;
        var cp: u32 = 0;
        for (self.src[self.pos..][0..4]) |ch| cp = cp << 4 | (hexVal(ch) orelse return error.InvalidSyntax);
        self.pos += 4;
        return cp;
    }

    fn appendEscape(self: *Lexer, out: *std.ArrayListUnmanaged(u8)) Error!void {
        if (self.pos >= self.src.len) return error.InvalidSyntax;
        const esc = self.src[self.pos];
        self.pos += 1;
        switch (esc) {
            'n' => try out.append(self.allocator, '\n'),
            'r' => try out.append(self.allocator, '\r'),
            't' => try out.append(self.allocator, '\t'),
            'b' => try out.append(self.allocator, 0x08),
            'f' => try out.append(self.allocator, 0x0c),
            'v' => try out.append(self.allocator, 0x0b),
            '0'...'7' => {
                var cp: u21 = esc - '0';
                const next = if (self.pos < self.src.len) self.src[self.pos] else 0;
                if (esc != '0' or isDigit(next)) self.saw_octal = true;
                const max_digits: usize = if (esc <= '3') 2 else 1;
                for (0..max_digits) |_| {
                    if (self.pos >= self.src.len or self.src[self.pos] < '0' or self.src[self.pos] > '7') break;
                    cp = cp * 8 + (self.src[self.pos] - '0');
                    self.pos += 1;
                }
                var buf: [4]u8 = undefined;
                const n = std.unicode.utf8Encode(cp, &buf) catch unreachable;
                try out.appendSlice(self.allocator, buf[0..n]);
            },
            '8', '9' => {
                self.saw_octal = true;
                try out.append(self.allocator, esc);
            },
            '\r' => if (self.pos < self.src.len and self.src[self.pos] == '\n') {
                self.pos += 1;
                self.line += 1;
            },
            '\\' => try out.append(self.allocator, '\\'),
            '\'' => try out.append(self.allocator, '\''),
            '"' => try out.append(self.allocator, '"'),
            '`' => try out.append(self.allocator, '`'),
            '$' => try out.append(self.allocator, '$'),
            '\n' => self.line += 1,
            'x' => {
                if (self.pos + 2 > self.src.len) return error.InvalidSyntax;
                const h1 = hexVal(self.src[self.pos]) orelse return error.InvalidSyntax;
                const h2 = hexVal(self.src[self.pos + 1]) orelse return error.InvalidSyntax;
                self.pos += 2;
                var buf: [4]u8 = undefined;
                const n = std.unicode.utf8Encode(@as(u21, (h1 << 4) | h2), &buf) catch return error.InvalidSyntax;
                try out.appendSlice(self.allocator, buf[0..n]);
            },
            'u' => {
                var cp: u32 = 0;
                if (self.pos < self.src.len and self.src[self.pos] == '{') {
                    self.pos += 1;
                    var digits: usize = 0;
                    while (self.pos < self.src.len and self.src[self.pos] != '}') : (self.pos += 1) {
                        const hv = hexVal(self.src[self.pos]) orelse return error.InvalidSyntax;
                        cp = (cp << 4) | hv;
                        digits += 1;
                        if (cp > 0x10FFFF or digits > 64) return error.InvalidSyntax;
                    }
                    if (digits == 0 or self.pos >= self.src.len or self.src[self.pos] != '}') {
                        return error.InvalidSyntax;
                    }
                    self.pos += 1;
                } else {
                    cp = try self.lexHex4();
                    // The two halves of a surrogate pair are one character.
                    if (cp >= 0xD800 and cp <= 0xDBFF and std.mem.startsWith(u8, self.src[self.pos..], "\\u")) {
                        self.pos += 2;
                        const low = try self.lexHex4();
                        if (low < 0xDC00 or low > 0xDFFF) return error.InvalidSyntax;
                        cp = 0x10000 + ((cp - 0xD800) << 10) + (low - 0xDC00);
                    }
                }
                if (cp > 0x10FFFF or (cp >= 0xD800 and cp <= 0xDFFF)) return error.InvalidSyntax;
                var buf: [4]u8 = undefined;
                const n = std.unicode.utf8Encode(@intCast(cp), &buf) catch return error.InvalidSyntax;
                try out.appendSlice(self.allocator, buf[0..n]);
            },
            else => {
                // A line separator after the backslash continues the line.
                self.pos -= 1;
                if (self.atLineSeparator()) {
                    self.pos += 3;
                    return;
                }
                self.pos += 1;
                try out.append(self.allocator, esc);
            },
        }
    }

    fn lexRegex(self: *Lexer, start_line: u32, had_nl: bool) Error!Token {
        self.pos += 1; // skip opening '/'
        const pat_start = self.pos;
        var in_class = false;

        while (self.pos < self.src.len) {
            const ch = self.src[self.pos];
            if (ch == '\n' or ch == '\r' or self.atLineSeparator()) return error.InvalidSyntax;
            if (ch == '\\') {
                self.pos += 1;
                if (self.pos >= self.src.len or self.src[self.pos] == '\n' or self.src[self.pos] == '\r' or self.atLineSeparator()) {
                    return error.InvalidSyntax;
                }
                self.pos += 1;
                continue;
            }
            if (ch == '[' and !in_class) {
                in_class = true;
                self.pos += 1;
                continue;
            }
            if (ch == ']' and in_class) {
                in_class = false;
                self.pos += 1;
                continue;
            }
            if (ch == '/' and !in_class) {
                const pattern = self.src[pat_start..self.pos];
                if (pattern.len > self.limits.max_string_bytes) return error.StringTooLarge;
                self.pos += 1; // skip closing '/'
                const flags_start = self.pos;
                while (self.pos < self.src.len and isIdentContinue(self.src[self.pos])) : (self.pos += 1) {}
                const flags = self.src[flags_start..self.pos];
                return .{
                    .kind = .regex,
                    .lexeme = pattern,
                    .regex_flags = flags,
                    .line = start_line,
                    .had_newline_before = had_nl,
                };
            }
            self.pos += 1;
        }
        return error.InvalidSyntax;
    }

    fn lexString(self: *Lexer, quote: u8, start_line: u32, had_nl: bool) Error!Token {
        self.pos += 1; // skip opening quote
        const start = self.pos;
        var out: std.ArrayListUnmanaged(u8) = .empty;
        errdefer out.deinit(self.allocator);

        while (self.pos < self.src.len) {
            const ch = self.src[self.pos];
            if (ch == quote) {
                self.pos += 1;
                const owned = try out.toOwnedSlice(self.allocator);
                return .{ .kind = .string, .lexeme = owned, .raw = self.src[start .. self.pos - 1], .line = start_line, .had_newline_before = had_nl };
            }
            if (ch == '\n' or ch == '\r') return error.InvalidSyntax;
            if (out.items.len >= self.limits.max_string_bytes) return error.StringTooLarge;
            if (ch == '\\') {
                self.pos += 1;
                try self.appendEscape(&out);
            } else {
                try out.append(self.allocator, ch);
                self.pos += 1;
            }
        }
        return error.InvalidSyntax;
    }

    fn lexTemplateSegment(self: *Lexer, is_start: bool, start_line: u32, had_nl: bool) Error!Token {
        var out: std.ArrayListUnmanaged(u8) = .empty;
        errdefer out.deinit(self.allocator);
        const raw_start = self.pos;
        var bad_escape = false;

        while (self.pos < self.src.len) {
            const ch = self.src[self.pos];
            if (ch == '`') {
                const raw = try self.templateText(raw_start);
                self.pos += 1;
                if (!is_start and self.template_depth > 0) {
                    self.template_depth -= 1;
                }
                const owned = try out.toOwnedSlice(self.allocator);
                return .{
                    .kind = if (is_start) .template_no_sub else .template_tail,
                    .lexeme = owned,
                    .raw = raw,
                    .bad_escape = bad_escape,
                    .line = start_line,
                    .had_newline_before = had_nl,
                };
            }
            if (ch == '$' and self.pos + 1 < self.src.len and self.src[self.pos + 1] == '{') {
                const raw = try self.templateText(raw_start);
                self.pos += 2;
                if (is_start) {
                    if (self.template_depth >= self.limits.max_template_depth or
                        self.template_depth >= self.template_brace_stack.len)
                    {
                        return error.TemplateDepthExceeded;
                    }
                    self.template_brace_stack[self.template_depth] = 0;
                    self.template_depth += 1;
                } else {
                    self.template_brace_stack[self.template_depth - 1] = 0;
                }
                const owned = try out.toOwnedSlice(self.allocator);
                return .{
                    .kind = if (is_start) .template_head else .template_middle,
                    .lexeme = owned,
                    .raw = raw,
                    .bad_escape = bad_escape,
                    .line = start_line,
                    .had_newline_before = had_nl,
                };
            }
            if (out.items.len >= self.limits.max_string_bytes) return error.StringTooLarge;
            if (ch == '\\') {
                self.pos += 1;
                const at = self.pos;
                self.saw_octal = false;
                self.appendEscape(&out) catch |err| switch (err) {
                    error.InvalidSyntax => bad_escape = true,
                    else => return err,
                };
                // Octal escapes do not exist here, and only a tag may see a bad one.
                if (self.saw_octal) bad_escape = true;
                self.saw_octal = false;
                if (bad_escape) self.pos = @min(at + 1, self.src.len);
            } else if (ch == '\r') {
                // Line ends are normalized.
                self.pos += 1;
                if (self.pos >= self.src.len or self.src[self.pos] != '\n') try out.append(self.allocator, '\n');
            } else {
                if (ch == '\n') self.line += 1;
                try out.append(self.allocator, ch);
                self.pos += 1;
            }
        }
        return error.InvalidSyntax;
    }

    /// The source of a template segment, with normalized line ends.
    fn templateText(self: *Lexer, start: usize) Error![]const u8 {
        const text = self.src[start..self.pos];
        if (std.mem.indexOfScalar(u8, text, '\r') == null) return text;
        const no_crlf = try std.mem.replaceOwned(u8, self.allocator, text, "\r\n", "\n");
        std.mem.replaceScalar(u8, no_crlf, '\r', '\n');
        return no_crlf;
    }

    /// A `_` in a number separates two digits.
    fn skipSeparator(self: *Lexer, radix: u8) Error!void {
        const before = self.src[self.pos - 1];
        self.pos += 1;
        const after = if (self.pos < self.src.len) self.src[self.pos] else 0;
        _ = std.fmt.charToDigit(before, radix) catch return error.InvalidSyntax;
        _ = std.fmt.charToDigit(after, radix) catch return error.InvalidSyntax;
    }

    fn lexNumber(self: *Lexer, start_line: u32, had_nl: bool) Error!Token {
        const tok = try self.lexNumberText(start_line, had_nl);
        if (self.pos < self.src.len and (isIdentContinue(self.src[self.pos]) or self.src[self.pos] == '\\')) {
            // A name cannot follow directly.
            if (self.src[self.pos] < 0x80 or bigint.whitespaceLen(self.src[self.pos..]) == 0) return error.InvalidSyntax;
        }
        return tok;
    }

    fn lexNumberText(self: *Lexer, start_line: u32, had_nl: bool) Error!Token {
        const start = self.pos;
        if (self.src[self.pos] == '0' and self.pos + 1 < self.src.len) {
            const p = self.src[self.pos + 1];
            if (p == 'x' or p == 'X' or p == 'b' or p == 'B' or p == 'o' or p == 'O') {
                const base: u8 = if (p == 'x' or p == 'X') 16 else if (p == 'b' or p == 'B') 2 else 8;
                self.pos += 2;
                var digits: std.ArrayListUnmanaged(u8) = .empty;
                defer digits.deinit(self.allocator);
                while (self.pos < self.src.len) {
                    const ch = self.src[self.pos];
                    if (ch == '_') {
                        try self.skipSeparator(base);
                        continue;
                    }
                    _ = std.fmt.charToDigit(ch, base) catch break;
                    try digits.append(self.allocator, ch);
                    self.pos += 1;
                }
                const val = numbers.parseDigits(digits.items, base) orelse return error.InvalidSyntax;
                if (self.pos < self.src.len and self.src[self.pos] == 'n') {
                    self.pos += 1;
                    return .{
                        .kind = .bigint,
                        .lexeme = self.src[start..self.pos],
                        .line = start_line,
                        .had_newline_before = had_nl,
                    };
                }
                return .{
                    .kind = .number,
                    .lexeme = self.src[start..self.pos],
                    .number_val = val,
                    .line = start_line,
                    .had_newline_before = had_nl,
                };
            }
        }

        if (self.src[start] == '0' and start + 1 < self.src.len and (isDigit(self.src[start + 1]) or self.src[start + 1] == '_')) {
            // `017` is octal, `019` decimal, and neither takes separators.
            self.saw_octal = true;
            while (self.pos < self.src.len and isDigit(self.src[self.pos])) self.pos += 1;
            const text = self.src[start..self.pos];
            if (numbers.parseDigits(text, 8)) |val| {
                return .{ .kind = .number, .lexeme = text, .number_val = val, .line = start_line, .had_newline_before = had_nl };
            }
            self.pos = start;
        }
        const legacy = self.saw_octal;

        var clean: [128]u8 = undefined;
        var clen: usize = 0;
        var seen_dot = false;
        var seen_exp = false;
        while (self.pos < self.src.len) {
            const ch = self.src[self.pos];
            if (ch == '_') {
                if (legacy) return error.InvalidSyntax;
                try self.skipSeparator(10);
                continue;
            }
            if (isDigit(ch)) {
                if (clen < clean.len) {
                    clean[clen] = ch;
                    clen += 1;
                }
                self.pos += 1;
                continue;
            }
            if (ch == '.' and !seen_dot and !seen_exp) {
                seen_dot = true;
                if (clen < clean.len) {
                    clean[clen] = ch;
                    clen += 1;
                }
                self.pos += 1;
                continue;
            }
            if ((ch == 'e' or ch == 'E') and !seen_exp) {
                seen_exp = true;
                if (clen < clean.len) {
                    clean[clen] = ch;
                    clen += 1;
                }
                self.pos += 1;
                if (self.pos < self.src.len and (self.src[self.pos] == '+' or self.src[self.pos] == '-')) {
                    if (clen < clean.len) {
                        clean[clen] = self.src[self.pos];
                        clen += 1;
                    }
                    self.pos += 1;
                }
                continue;
            }
            break;
        }
        if (self.pos < self.src.len and self.src[self.pos] == 'n') {
            if (seen_dot or seen_exp) return error.InvalidSyntax;
            if (clen == 0) return error.InvalidSyntax;
            if (clen > 1 and clean[0] == '0') return error.InvalidSyntax;
            self.pos += 1;
            return .{
                .kind = .bigint,
                .lexeme = self.src[start..self.pos],
                .line = start_line,
                .had_newline_before = had_nl,
            };
        }
        const parsed = std.fmt.parseFloat(f64, clean[0..clen]) catch return error.InvalidSyntax;
        return .{
            .kind = .number,
            .lexeme = self.src[start..self.pos],
            .number_val = parsed,
            .line = start_line,
            .had_newline_before = had_nl,
        };
    }

    fn matchStr(self: *Lexer, s: []const u8) bool {
        if (self.pos + s.len > self.src.len) return false;
        if (std.mem.eql(u8, self.src[self.pos .. self.pos + s.len], s)) {
            self.pos += s.len;
            return true;
        }
        return false;
    }

    fn lexOperator(self: *Lexer, start_line: u32, had_nl: bool) Error!Token {
        const start = self.pos;
        const ops = [_]struct { []const u8, TokenKind }{
            .{ ">>>=", .gt_gt_gt_eq },
            .{ "===", .eq_eq_eq },
            .{ "!==", .bang_eq_eq },
            .{ ">>>", .gt_gt_gt },
            .{ "...", .ellipsis },
            .{ "**=", .star_star_eq },
            .{ "&&=", .amp_amp_eq },
            .{ "||=", .pipe_pipe_eq },
            .{ "??=", .question_question_eq },
            .{ "<<=", .lt_lt_eq },
            .{ ">>=", .gt_gt_eq },
            .{ "=>", .arrow },
            .{ "==", .eq_eq },
            .{ "!=", .bang_eq },
            .{ "<=", .lt_eq },
            .{ ">=", .gt_eq },
            .{ "**", .star_star },
            .{ "++", .plus_plus },
            .{ "--", .minus_minus },
            .{ "&&", .amp_amp },
            .{ "||", .pipe_pipe },
            .{ "??", .question_question },
            .{ "?.", .question_dot },
            .{ "<<", .lt_lt },
            .{ ">>", .gt_gt },
            .{ "+=", .plus_eq },
            .{ "-=", .minus_eq },
            .{ "*=", .star_eq },
            .{ "/=", .slash_eq },
            .{ "%=", .percent_eq },
            .{ "&=", .amp_eq },
            .{ "|=", .pipe_eq },
            .{ "^=", .caret_eq },
            .{ "(", .l_paren },
            .{ ")", .r_paren },
            .{ "{", .l_brace },
            .{ "}", .r_brace },
            .{ "[", .l_bracket },
            .{ "]", .r_bracket },
            .{ ";", .semicolon },
            .{ ",", .comma },
            .{ ":", .colon },
            .{ ".", .dot },
            .{ "?", .question },
            .{ "+", .plus },
            .{ "-", .minus },
            .{ "*", .star },
            .{ "/", .slash },
            .{ "%", .percent },
            .{ "!", .bang },
            .{ "~", .tilde },
            .{ "=", .eq },
            .{ "<", .lt },
            .{ ">", .gt },
            .{ "&", .amp },
            .{ "|", .pipe },
            .{ "^", .caret },
        };
        for (ops) |entry| {
            // Avoid consuming `?.` when followed by a digit (e.g. `x?.5:0` is ternary `x ? .5 : 0`).
            if (entry[1] == .question_dot and self.pos + 2 < self.src.len and isDigit(self.src[self.pos + 2])) {
                continue;
            }
            if (self.matchStr(entry[0])) {
                return .{
                    .kind = entry[1],
                    .lexeme = self.src[start..self.pos],
                    .line = start_line,
                    .had_newline_before = had_nl,
                };
            }
        }
        return error.InvalidSyntax;
    }
};
