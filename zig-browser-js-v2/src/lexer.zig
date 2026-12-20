//! Bounded ES2020+ JavaScript lexer.
//!
//! Supports decimal/hex/octal/binary/scientific numbers, single/double strings
//! with escapes, template literals with `${expr}` interpolation, identifiers,
//! keywords, ES2020 operators, comments, and strict input/token limits.

const std = @import("std");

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
    number_val: f64 = 0,
    line: u32 = 1,
    had_newline_before: bool = false,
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
    token_count: usize = 0,
    /// Tracks nested `{` depth inside `${...}` template expressions.
    template_brace_stack: [32]u32 = @splat(0),
    template_depth: usize = 0,
    prev_kind: ?TokenKind = null,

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
            if (c == '/' and self.pos + 1 < self.src.len) {
                const n = self.src[self.pos + 1];
                if (n == '/') {
                    self.pos += 2;
                    while (self.pos < self.src.len and self.src[self.pos] != '\n') : (self.pos += 1) {}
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

    fn canStartRegex(prev: ?TokenKind) bool {
        const k = prev orelse return true;
        return switch (k) {
            .ident,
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
            .r_paren,
            .r_bracket,
            .plus_plus,
            .minus_minus,
            => false,
            else => true,
        };
    }

    pub fn nextToken(self: *Lexer) Error!Token {
        const tok = try self.nextTokenInner();
        self.prev_kind = tok.kind;
        return tok;
    }

    fn nextTokenInner(self: *Lexer) Error!Token {
        const had_nl = try self.skipWhitespaceAndComments();
        try self.countToken();

        if (self.pos >= self.src.len) {
            return .{ .kind = .eof, .lexeme = "", .line = self.line, .had_newline_before = had_nl };
        }

        const start = self.pos;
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
        if (isIdentStart(c)) {
            self.pos += 1;
            while (self.pos < self.src.len and isIdentContinue(self.src[self.pos])) : (self.pos += 1) {}
            const ident = self.src[start..self.pos];
            return .{
                .kind = keywordKind(ident),
                .lexeme = ident,
                .line = start_line,
                .had_newline_before = had_nl,
            };
        }

        // Regular expression literal.
        if (c == '/' and canStartRegex(self.prev_kind)) {
            return try self.lexRegex(start_line, had_nl);
        }

        // Operators and punctuation.
        return try self.lexOperator(start_line, had_nl);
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
            '0' => try out.append(self.allocator, 0),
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
                        if (cp > 0x10FFFF or digits > 8) return error.InvalidSyntax;
                    }
                    if (digits == 0 or self.pos >= self.src.len or self.src[self.pos] != '}') {
                        return error.InvalidSyntax;
                    }
                    self.pos += 1;
                } else {
                    if (self.pos + 4 > self.src.len) return error.InvalidSyntax;
                    for (0..4) |k| {
                        const hv = hexVal(self.src[self.pos + k]) orelse return error.InvalidSyntax;
                        cp = (cp << 4) | hv;
                    }
                    self.pos += 4;
                }
                if (cp > 0x10FFFF or (cp >= 0xD800 and cp <= 0xDFFF)) return error.InvalidSyntax;
                var buf: [4]u8 = undefined;
                const n = std.unicode.utf8Encode(@intCast(cp), &buf) catch return error.InvalidSyntax;
                try out.appendSlice(self.allocator, buf[0..n]);
            },
            else => try out.append(self.allocator, esc),
        }
    }

    fn lexRegex(self: *Lexer, start_line: u32, had_nl: bool) Error!Token {
        self.pos += 1; // skip opening '/'
        const pat_start = self.pos;
        var in_class = false;

        while (self.pos < self.src.len) {
            const ch = self.src[self.pos];
            if (ch == '\n' or ch == '\r') return error.InvalidSyntax;
            if (ch == '\\') {
                self.pos += 1;
                if (self.pos >= self.src.len or self.src[self.pos] == '\n' or self.src[self.pos] == '\r') {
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
        var out: std.ArrayListUnmanaged(u8) = .empty;
        errdefer out.deinit(self.allocator);

        while (self.pos < self.src.len) {
            const ch = self.src[self.pos];
            if (ch == quote) {
                self.pos += 1;
                const owned = try out.toOwnedSlice(self.allocator);
                return .{ .kind = .string, .lexeme = owned, .line = start_line, .had_newline_before = had_nl };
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

        while (self.pos < self.src.len) {
            const ch = self.src[self.pos];
            if (ch == '`') {
                self.pos += 1;
                if (!is_start and self.template_depth > 0) {
                    self.template_depth -= 1;
                }
                const owned = try out.toOwnedSlice(self.allocator);
                return .{
                    .kind = if (is_start) .template_no_sub else .template_tail,
                    .lexeme = owned,
                    .line = start_line,
                    .had_newline_before = had_nl,
                };
            }
            if (ch == '$' and self.pos + 1 < self.src.len and self.src[self.pos + 1] == '{') {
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
                    .line = start_line,
                    .had_newline_before = had_nl,
                };
            }
            if (out.items.len >= self.limits.max_string_bytes) return error.StringTooLarge;
            if (ch == '\\') {
                self.pos += 1;
                try self.appendEscape(&out);
            } else {
                if (ch == '\n') self.line += 1;
                try out.append(self.allocator, ch);
                self.pos += 1;
            }
        }
        return error.InvalidSyntax;
    }

    fn lexNumber(self: *Lexer, start_line: u32, had_nl: bool) Error!Token {
        const start = self.pos;
        if (self.src[self.pos] == '0' and self.pos + 1 < self.src.len) {
            const p = self.src[self.pos + 1];
            if (p == 'x' or p == 'X' or p == 'b' or p == 'B' or p == 'o' or p == 'O') {
                const base: f64 = if (p == 'x' or p == 'X') 16 else if (p == 'b' or p == 'B') 2 else 8;
                self.pos += 2;
                var val: f64 = 0;
                var digits: usize = 0;
                while (self.pos < self.src.len) : (self.pos += 1) {
                    const ch = self.src[self.pos];
                    if (ch == '_') continue;
                    const hv = hexVal(ch) orelse break;
                    if (@as(f64, @floatFromInt(hv)) >= base) return error.InvalidSyntax;
                    val = val * base + @as(f64, @floatFromInt(hv));
                    digits += 1;
                }
                if (digits == 0) return error.InvalidSyntax;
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

        var clean: [128]u8 = undefined;
        var clen: usize = 0;
        var seen_dot = false;
        var seen_exp = false;
        while (self.pos < self.src.len) {
            const ch = self.src[self.pos];
            if (ch == '_') {
                self.pos += 1;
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
