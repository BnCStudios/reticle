const std = @import("std");
const values = @import("values.zig");
const selector = @import("selector.zig");
const animation = @import("animation.zig");

pub const Limits = struct {
    max_input_bytes: usize = 256 * 1024,
    max_tokens: usize = 32_768,
    max_rules: usize = 4_096,
    max_selectors_per_rule: usize = 64,
    max_declarations_per_rule: usize = 256,
    max_media_depth: u8 = 4,
    max_container_depth: u8 = 4,
    max_scope_depth: u8 = 4,
    max_nesting_depth: u8 = 8,
    max_layers: usize = 256,
    max_layer_depth: u8 = 8,
    max_keyframes: usize = 256,
    max_keyframe_stops: usize = 128,
    max_not_depth: u8 = 4,
    max_var_depth: u8 = 16,
    max_var_bytes: usize = 4_096,
};

pub const ColorScheme = enum {
    light,
    dark,
};

pub const ReducedMotion = enum {
    no_preference,
    reduce,
};

pub const Orientation = enum {
    portrait,
    landscape,
};

pub const MediaAxis = enum {
    width,
    height,
    aspect_ratio,
};

pub const MediaTri = enum {
    t,
    f,
    u,

    pub fn invert(self: MediaTri) MediaTri {
        return switch (self) {
            .t => .f,
            .f => .t,
            .u => .u,
        };
    }

    pub fn andOp(a: MediaTri, b: MediaTri) MediaTri {
        if (a == .f or b == .f) return .f;
        if (a == .u or b == .u) return .u;
        return .t;
    }

    pub fn orOp(a: MediaTri, b: MediaTri) MediaTri {
        if (a == .t or b == .t) return .t;
        if (a == .u or b == .u) return .u;
        return .f;
    }
};

pub const MediaRangeOp = enum {
    lt,
    lte,
    eq,
    gte,
    gt,

    pub fn eval(self: MediaRangeOp, lhs: f32, rhs: f32) bool {
        return switch (self) {
            .lt => lhs < rhs,
            .lte => lhs <= rhs,
            .eq => lhs == rhs,
            .gte => lhs >= rhs,
            .gt => lhs > rhs,
        };
    }

    pub fn flip(self: MediaRangeOp) MediaRangeOp {
        return switch (self) {
            .lt => .gt,
            .lte => .gte,
            .eq => .eq,
            .gte => .lte,
            .gt => .lt,
        };
    }
};

pub const MediaRange = struct {
    axis: MediaAxis,
    op: MediaRangeOp,
    value: f32,
};

pub const MediaContext = struct {
    viewport_width: f32 = 1280.0,
    viewport_height: f32 = 720.0,
    color_scheme: ColorScheme = .light,
    reduced_motion: ReducedMotion = .no_preference,
};

pub const MediaFeature = union(enum) {
    min_width: f32,
    max_width: f32,
    min_height: f32,
    max_height: f32,
    range: MediaRange,
    prefers_color_scheme: ColorScheme,
    prefers_reduced_motion: ReducedMotion,
    orientation: Orientation,
    group_or: []const MediaCondition,
    group_and: []const MediaFeature,
    negated_cond: *const MediaCondition,
    always_false,
    always_true,
    unknown,

    pub fn matches(self: MediaFeature, ctx: MediaContext) bool {
        return self.evalTriDepth(ctx, 0) == .t;
    }

    fn evalTriDepth(self: MediaFeature, ctx: MediaContext, depth: u8) MediaTri {
        if (depth >= 16) return .u;
        return switch (self) {
            .min_width => |w| blk: {
                if (!std.math.isFinite(ctx.viewport_width) or !std.math.isFinite(w)) break :blk .u;
                break :blk if (ctx.viewport_width >= w) .t else .f;
            },
            .max_width => |w| blk: {
                if (!std.math.isFinite(ctx.viewport_width) or !std.math.isFinite(w)) break :blk .u;
                break :blk if (ctx.viewport_width <= w) .t else .f;
            },
            .min_height => |h| blk: {
                if (!std.math.isFinite(ctx.viewport_height) or !std.math.isFinite(h)) break :blk .u;
                break :blk if (ctx.viewport_height >= h) .t else .f;
            },
            .max_height => |h| blk: {
                if (!std.math.isFinite(ctx.viewport_height) or !std.math.isFinite(h)) break :blk .u;
                break :blk if (ctx.viewport_height <= h) .t else .f;
            },
            .range => |r| blk: {
                if (!std.math.isFinite(r.value)) break :blk .u;
                const actual: f32 = switch (r.axis) {
                    .width => ctx.viewport_width,
                    .height => ctx.viewport_height,
                    .aspect_ratio => ratio_blk: {
                        if (!std.math.isFinite(ctx.viewport_width) or !std.math.isFinite(ctx.viewport_height) or ctx.viewport_height <= 0.0) {
                            break :blk .u;
                        }
                        break :ratio_blk ctx.viewport_width / ctx.viewport_height;
                    },
                };
                if (!std.math.isFinite(actual)) break :blk .u;
                break :blk if (r.op.eval(actual, r.value)) .t else .f;
            },
            .prefers_color_scheme => |cs| if (ctx.color_scheme == cs) .t else .f,
            .prefers_reduced_motion => |rm| if (ctx.reduced_motion == rm) .t else .f,
            .orientation => |ori| blk: {
                if (!std.math.isFinite(ctx.viewport_width) or !std.math.isFinite(ctx.viewport_height)) break :blk .u;
                break :blk switch (ori) {
                    .portrait => if (ctx.viewport_height >= ctx.viewport_width) .t else .f,
                    .landscape => if (ctx.viewport_width > ctx.viewport_height) .t else .f,
                };
            },
            .group_or => |conds| blk: {
                var acc: MediaTri = .f;
                for (conds) |c| {
                    acc = acc.orOp(c.evalTriDepth(ctx, depth + 1));
                    if (acc == .t) break;
                }
                break :blk acc;
            },
            .group_and => |feats| blk: {
                var acc: MediaTri = .t;
                for (feats) |f| {
                    acc = acc.andOp(f.evalTriDepth(ctx, depth + 1));
                    if (acc == .f) break;
                }
                break :blk acc;
            },
            .negated_cond => |cond| cond.evalTriDepth(ctx, depth + 1).invert(),
            .always_false => .f,
            .always_true => .t,
            .unknown => .u,
        };
    }
};

pub const MediaCondition = struct {
    negated: bool = false,
    features: []const MediaFeature = &.{},

    pub fn matches(self: MediaCondition, ctx: MediaContext) bool {
        return self.evalTriDepth(ctx, 0) == .t;
    }

    fn evalTriDepth(self: MediaCondition, ctx: MediaContext, depth: u8) MediaTri {
        if (depth >= 16) return .u;
        var result: MediaTri = .t;
        for (self.features) |feat| {
            result = result.andOp(feat.evalTriDepth(ctx, depth + 1));
            if (result == .f) break;
        }
        return if (self.negated) result.invert() else result;
    }
};

pub const MediaQuery = struct {
    conditions: []const MediaCondition = &.{},

    pub fn matches(self: MediaQuery, ctx: MediaContext) bool {
        if (self.conditions.len == 0) return true;
        for (self.conditions) |cond| {
            if (cond.matches(ctx)) return true;
        }
        return false;
    }
};

pub const Declaration = struct {
    property: []const u8,
    value: []const u8,
    important: bool = false,
};

pub const ContainerContext = struct {
    name: ?[]const u8 = null,
    container_type: values.ContainerType = .normal,
    inline_size: f32 = 0.0,
    block_size: f32 = 0.0,

    pub fn width(self: ContainerContext) f32 {
        return self.inline_size;
    }

    pub fn height(self: ContainerContext) f32 {
        return self.block_size;
    }
};

pub const ContainerAxis = enum {
    width,
    height,
    inline_size,
    block_size,
    aspect_ratio,
};

pub const ContainerRange = struct {
    axis: ContainerAxis,
    op: MediaRangeOp,
    value: f32,
};

pub const ContainerFeature = union(enum) {
    min_width: f32,
    max_width: f32,
    min_height: f32,
    max_height: f32,
    min_inline_size: f32,
    max_inline_size: f32,
    min_block_size: f32,
    max_block_size: f32,
    range: ContainerRange,
    orientation: Orientation,
    group_or: []const ContainerCondition,
    group_and: []const ContainerFeature,
    negated_cond: *const ContainerCondition,
    always_false,
    always_true,
    unknown,

    pub fn matches(self: ContainerFeature, ctx: ContainerContext) bool {
        return self.evalTriDepth(ctx, 0) == .t;
    }

    fn evalTriDepth(self: ContainerFeature, ctx: ContainerContext, depth: u8) MediaTri {
        if (depth >= 16) return .u;
        if (ctx.container_type == .normal) return .u;
        const has_block = (ctx.container_type == .size);
        return switch (self) {
            .min_width, .min_inline_size => |w| blk: {
                if (!std.math.isFinite(ctx.inline_size) or !std.math.isFinite(w)) break :blk .u;
                break :blk if (ctx.inline_size >= w) .t else .f;
            },
            .max_width, .max_inline_size => |w| blk: {
                if (!std.math.isFinite(ctx.inline_size) or !std.math.isFinite(w)) break :blk .u;
                break :blk if (ctx.inline_size <= w) .t else .f;
            },
            .min_height, .min_block_size => |h| blk: {
                if (!has_block or !std.math.isFinite(ctx.block_size) or !std.math.isFinite(h)) break :blk .u;
                break :blk if (ctx.block_size >= h) .t else .f;
            },
            .max_height, .max_block_size => |h| blk: {
                if (!has_block or !std.math.isFinite(ctx.block_size) or !std.math.isFinite(h)) break :blk .u;
                break :blk if (ctx.block_size <= h) .t else .f;
            },
            .range => |r| blk: {
                if (!std.math.isFinite(r.value)) break :blk .u;
                const actual: f32 = switch (r.axis) {
                    .width, .inline_size => ctx.inline_size,
                    .height, .block_size => height_blk: {
                        if (!has_block) break :blk .u;
                        break :height_blk ctx.block_size;
                    },
                    .aspect_ratio => ratio_blk: {
                        if (!has_block or !std.math.isFinite(ctx.inline_size) or !std.math.isFinite(ctx.block_size) or ctx.block_size <= 0.0) {
                            break :blk .u;
                        }
                        break :ratio_blk ctx.inline_size / ctx.block_size;
                    },
                };
                if (!std.math.isFinite(actual)) break :blk .u;
                break :blk if (r.op.eval(actual, r.value)) .t else .f;
            },
            .orientation => |ori| blk: {
                if (!has_block or !std.math.isFinite(ctx.inline_size) or !std.math.isFinite(ctx.block_size)) break :blk .u;
                break :blk switch (ori) {
                    .portrait => if (ctx.block_size >= ctx.inline_size) .t else .f,
                    .landscape => if (ctx.inline_size > ctx.block_size) .t else .f,
                };
            },
            .group_or => |conds| blk: {
                var acc: MediaTri = .f;
                for (conds) |c| {
                    acc = acc.orOp(c.evalTriDepth(ctx, depth + 1));
                    if (acc == .t) break;
                }
                break :blk acc;
            },
            .group_and => |feats| blk: {
                var acc: MediaTri = .t;
                for (feats) |f| {
                    acc = acc.andOp(f.evalTriDepth(ctx, depth + 1));
                    if (acc == .f) break;
                }
                break :blk acc;
            },
            .negated_cond => |cond| cond.evalTriDepth(ctx, depth + 1).invert(),
            .always_false => .f,
            .always_true => .t,
            .unknown => .u,
        };
    }
};

pub const ContainerCondition = struct {
    negated: bool = false,
    features: []const ContainerFeature = &.{},

    pub fn matches(self: ContainerCondition, ctx: ContainerContext) bool {
        return self.evalTriDepth(ctx, 0) == .t;
    }

    fn evalTriDepth(self: ContainerCondition, ctx: ContainerContext, depth: u8) MediaTri {
        if (depth >= 16) return .u;
        var result: MediaTri = .t;
        for (self.features) |feat| {
            result = result.andOp(feat.evalTriDepth(ctx, depth + 1));
            if (result == .f) break;
        }
        return if (self.negated) result.invert() else result;
    }
};

pub const ContainerQuery = struct {
    name: ?[]const u8 = null,
    condition: ContainerCondition = .{},
    raw_condition: []const u8 = "",

    pub fn matches(self: ContainerQuery, ctx: ContainerContext) bool {
        if (ctx.container_type == .normal) return false;
        if (self.name) |want| {
            if (!containerNameMatches(ctx.name, want)) return false;
        }
        return self.condition.matches(ctx);
    }

    /// Evaluates against an ancestor container stack ordered nearest-first (index 0 = nearest ancestor).
    pub fn matchesNearest(self: ContainerQuery, containers: []const ContainerContext) bool {
        for (containers) |ctx| {
            if (ctx.container_type == .normal) continue;
            if (self.name) |want| {
                if (!containerNameMatches(ctx.name, want)) continue;
            }
            return self.condition.matches(ctx);
        }
        return false;
    }
};

pub fn containerNameMatches(container_names: ?[]const u8, want: []const u8) bool {
    const names = container_names orelse return false;
    var it = std.mem.tokenizeAny(u8, names, " \t\n\r\x0c");
    while (it.next()) |tok| {
        if (std.mem.eql(u8, tok, want)) return true;
    }
    return false;
}

pub const ScopeRule = struct {
    root_selectors: []const []const u8 = &.{},
    limit_selectors: []const []const u8 = &.{},
};

pub const Rule = struct {
    selectors: []const []const u8,
    declarations: []const Declaration,
    media_queries: []const MediaQuery,
    container_queries: []const ContainerQuery = &.{},
    scopes: []const ScopeRule = &.{},
    layer_path: []const []const u8 = &.{},
    order: u32,

    pub fn matchesMedia(self: Rule, ctx: MediaContext) bool {
        for (self.media_queries) |mq| {
            if (!mq.matches(ctx)) return false;
        }
        return true;
    }

    pub fn matchesContainers(self: Rule, containers: []const ContainerContext) bool {
        for (self.container_queries) |cq| {
            if (!cq.matchesNearest(containers)) return false;
        }
        return true;
    }
};

pub const StyleSheet = struct {
    rules: []Rule,
    layer_declarations: []const []const []const u8 = &.{},
    keyframes: []animation.KeyframeRule = &.{},
    arena: std.heap.ArenaAllocator,

    pub fn deinit(self: *StyleSheet) void {
        self.arena.deinit();
    }

    pub fn findKeyframes(self: *const StyleSheet, name: []const u8, media_ctx: MediaContext) ?animation.KeyframeRule {
        var found: ?animation.KeyframeRule = null;
        for (self.keyframes) |kf| {
            if (std.mem.eql(u8, kf.name, name) and kf.matchesMedia(media_ctx)) {
                found = kf;
            }
        }
        return found;
    }
};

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

pub const ParseError = error{
    InputTooLarge,
    TokenLimitExceeded,
    RuleLimitExceeded,
    OutOfMemory,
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
                self.pos += 2;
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

fn isIdentChar(c: u8) bool {
    return isIdentStartChar(c) or std.ascii.isDigit(c) or c == '-';
}

fn isIdentStart(input: []const u8, pos: usize) bool {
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

const ParseState = struct {
    aa: std.mem.Allocator,
    rules: std.ArrayList(Rule) = .empty,
    layer_decls: std.ArrayList([]const []const u8) = .empty,
    keyframes: std.ArrayList(animation.KeyframeRule) = .empty,
    active_media: std.ArrayList(MediaQuery) = .empty,
    active_containers: std.ArrayList(ContainerQuery) = .empty,
    active_scopes: std.ArrayList(ScopeRule) = .empty,
    active_layer: std.ArrayList([]const u8) = .empty,
    next_order: u32 = 0,
    next_anon_layer: u32 = 0,
    limits: Limits,

    fn recordLayerPath(self: *ParseState, path: []const []const u8) ParseError!void {
        if (path.len == 0) return;
        if (self.layer_decls.items.len >= self.limits.max_layers) return;
        const copy = try self.aa.dupe([]const u8, path);
        try self.layer_decls.append(self.aa, copy);
    }

    fn emitRule(
        self: *ParseState,
        selectors: []const []const u8,
        decls: []const Declaration,
    ) ParseError!void {
        if (self.rules.items.len >= self.limits.max_rules) return error.RuleLimitExceeded;
        const media_copy = try self.aa.dupe(MediaQuery, self.active_media.items);
        const container_copy = try self.aa.dupe(ContainerQuery, self.active_containers.items);
        const scope_copy = try self.aa.dupe(ScopeRule, self.active_scopes.items);
        const layer_copy = try self.aa.dupe([]const u8, self.active_layer.items);
        try self.rules.append(self.aa, .{
            .selectors = selectors,
            .declarations = decls,
            .media_queries = media_copy,
            .container_queries = container_copy,
            .scopes = scope_copy,
            .layer_path = layer_copy,
            .order = self.next_order,
        });
        self.next_order += 1;
    }
};

pub fn parseStylesheet(allocator: std.mem.Allocator, input: []const u8, limits: Limits) ParseError!StyleSheet {
    if (input.len > limits.max_input_bytes) return error.InputTooLarge;

    var arena = std.heap.ArenaAllocator.init(allocator);
    errdefer arena.deinit();
    const aa = arena.allocator();

    var state = ParseState{
        .aa = aa,
        .limits = limits,
    };

    var tok = try Tokenizer.init(input, limits);
    try parseBlock(&tok, input, &state, 0);

    return .{
        .rules = try state.rules.toOwnedSlice(aa),
        .layer_declarations = try state.layer_decls.toOwnedSlice(aa),
        .keyframes = try state.keyframes.toOwnedSlice(aa),
        .arena = arena,
    };
}

fn parseBlock(
    tok: *Tokenizer,
    input: []const u8,
    state: *ParseState,
    depth: u8,
) ParseError!void {
    while (true) {
        const t = try tok.next();
        switch (t.kind) {
            .eof => return,
            .rbrace => {
                if (depth > 0) return;
                continue;
            },
            .whitespace, .comment, .semicolon => continue,
            .at_keyword => {
                if (std.ascii.eqlIgnoreCase(t.text, "@media")) {
                    const prelude_start = tok.pos;
                    var brace_found = false;
                    var prelude_end = tok.pos;
                    while (true) {
                        const pt = try tok.next();
                        if (pt.kind == .eof) break;
                        if (pt.kind == .semicolon) break;
                        if (pt.kind == .lbrace) {
                            prelude_end = pt.start;
                            brace_found = true;
                            break;
                        }
                    }
                    if (!brace_found) continue;
                    if (depth >= state.limits.max_media_depth) {
                        try skipBalancedBlock(tok);
                        continue;
                    }
                    const mq_text = trimCss(input[prelude_start..prelude_end]);
                    const mq = try parseMediaQuery(state.aa, mq_text);
                    try state.active_media.append(state.aa, mq);
                    try parseBlock(tok, input, state, depth + 1);
                    _ = state.active_media.pop();
                } else if (std.ascii.eqlIgnoreCase(t.text, "@supports")) {
                    const prelude_start = tok.pos;
                    var brace_found = false;
                    var prelude_end = tok.pos;
                    while (true) {
                        const pt = try tok.next();
                        if (pt.kind == .eof) break;
                        if (pt.kind == .semicolon) break;
                        if (pt.kind == .lbrace) {
                            prelude_end = pt.start;
                            brace_found = true;
                            break;
                        }
                    }
                    if (!brace_found) continue;
                    if (depth >= state.limits.max_media_depth) {
                        try skipBalancedBlock(tok);
                        continue;
                    }
                    const cond_text = trimCss(input[prelude_start..prelude_end]);
                    if (evalSupportsCondition(cond_text)) {
                        try parseBlock(tok, input, state, depth + 1);
                    } else {
                        try skipBalancedBlock(tok);
                    }
                } else if (std.ascii.eqlIgnoreCase(t.text, "@layer")) {
                    const prelude_start = tok.pos;
                    var brace_found = false;
                    var semi_found = false;
                    var prelude_end = tok.pos;
                    while (true) {
                        const pt = try tok.next();
                        if (pt.kind == .eof) break;
                        if (pt.kind == .semicolon) {
                            prelude_end = pt.start;
                            semi_found = true;
                            break;
                        }
                        if (pt.kind == .lbrace) {
                            prelude_end = pt.start;
                            brace_found = true;
                            break;
                        }
                    }
                    const prelude = stripCommentsInline(trimCss(input[prelude_start..prelude_end]));
                    if (semi_found) {
                        try registerLayerStatement(state, prelude);
                    } else if (brace_found) {
                        if (state.active_layer.items.len >= state.limits.max_layer_depth) {
                            try skipBalancedBlock(tok);
                            continue;
                        }
                        const pushed = try pushLayerBlock(state, prelude);
                        if (pushed == 0) {
                            try skipBalancedBlock(tok);
                            continue;
                        }
                        try parseBlock(tok, input, state, depth + 1);
                        state.active_layer.shrinkRetainingCapacity(state.active_layer.items.len - pushed);
                    }
                } else if (std.ascii.eqlIgnoreCase(t.text, "@keyframes") or std.ascii.eqlIgnoreCase(t.text, "@-webkit-keyframes")) {
                    const prelude_start = tok.pos;
                    var brace_found = false;
                    var prelude_end = tok.pos;
                    while (true) {
                        const pt = try tok.next();
                        if (pt.kind == .eof) break;
                        if (pt.kind == .semicolon) break;
                        if (pt.kind == .lbrace) {
                            prelude_end = pt.start;
                            brace_found = true;
                            break;
                        }
                    }
                    if (!brace_found) continue;
                    const body_start = tok.pos;
                    var body_end = tok.pos;
                    var brace_depth: usize = 1;
                    while (true) {
                        const bt = try tok.next();
                        if (bt.kind == .eof) {
                            body_end = bt.end;
                            break;
                        }
                        if (bt.kind == .lbrace) {
                            brace_depth += 1;
                        } else if (bt.kind == .rbrace) {
                            brace_depth -= 1;
                            if (brace_depth == 0) {
                                body_end = bt.start;
                                break;
                            }
                        }
                    }
                    const kf_name = parseKeyframeName(stripCommentsInline(trimCss(input[prelude_start..prelude_end]))) orelse continue;
                    if (state.keyframes.items.len >= state.limits.max_keyframes) continue;
                    const stops = try parseKeyframeStops(state.aa, input[body_start..body_end], state.limits);
                    const media_copy = try state.aa.dupe(MediaQuery, state.active_media.items);
                    try state.keyframes.append(state.aa, .{
                        .name = kf_name,
                        .stops = stops,
                        .media_queries = media_copy,
                    });
                } else if (std.ascii.eqlIgnoreCase(t.text, "@container")) {
                    const prelude_start = tok.pos;
                    var brace_found = false;
                    var prelude_end = tok.pos;
                    while (true) {
                        const pt = try tok.next();
                        if (pt.kind == .eof) break;
                        if (pt.kind == .semicolon) break;
                        if (pt.kind == .lbrace) {
                            prelude_end = pt.start;
                            brace_found = true;
                            break;
                        }
                    }
                    if (!brace_found) continue;
                    if (state.active_containers.items.len >= state.limits.max_container_depth) {
                        try skipBalancedBlock(tok);
                        continue;
                    }
                    const cq_text = trimCss(input[prelude_start..prelude_end]);
                    const cq = try parseContainerQuery(state.aa, cq_text);
                    try state.active_containers.append(state.aa, cq);
                    try parseBlock(tok, input, state, depth + 1);
                    _ = state.active_containers.pop();
                } else if (std.ascii.eqlIgnoreCase(t.text, "@scope")) {
                    const prelude_start = tok.pos;
                    var brace_found = false;
                    var prelude_end = tok.pos;
                    while (true) {
                        const pt = try tok.next();
                        if (pt.kind == .eof) break;
                        if (pt.kind == .semicolon) break;
                        if (pt.kind == .lbrace) {
                            prelude_end = pt.start;
                            brace_found = true;
                            break;
                        }
                    }
                    if (!brace_found) continue;
                    if (state.active_scopes.items.len >= state.limits.max_scope_depth) {
                        try skipBalancedBlock(tok);
                        continue;
                    }
                    const scope_text = trimCss(input[prelude_start..prelude_end]);
                    const scope_rule = (try parseScopePrelude(state.aa, scope_text, state.limits.max_selectors_per_rule)) orelse {
                        try skipBalancedBlock(tok);
                        continue;
                    };
                    try state.active_scopes.append(state.aa, scope_rule);
                    try parseBlock(tok, input, state, depth + 1);
                    _ = state.active_scopes.pop();
                } else {
                    try skipUnknownAtRule(tok);
                }
            },
            else => {
                const sel_start = t.start;
                var sel_end = t.end;
                var found_lbrace = false;
                while (true) {
                    const st = try tok.next();
                    if (st.kind == .eof) return;
                    if (st.kind == .lbrace) {
                        sel_end = st.start;
                        found_lbrace = true;
                        break;
                    }
                    if (st.kind == .semicolon) {
                        break;
                    }
                    if (st.kind == .rbrace) {
                        if (depth > 0) return;
                        break;
                    }
                }
                if (!found_lbrace) continue;

                const body_start = tok.pos;
                var body_end = tok.pos;
                var brace_depth: usize = 1;
                while (true) {
                    const bt = try tok.next();
                    if (bt.kind == .eof) {
                        body_end = bt.end;
                        break;
                    }
                    if (bt.kind == .lbrace) {
                        brace_depth += 1;
                    } else if (bt.kind == .rbrace) {
                        brace_depth -= 1;
                        if (brace_depth == 0) {
                            body_end = bt.start;
                            break;
                        }
                    }
                }

                const raw_selectors = input[sel_start..sel_end];
                const selectors = try splitSelectorList(state.aa, raw_selectors, state.limits.max_selectors_per_rule);
                if (selectors.len == 0) continue;

                const raw_body = input[body_start..body_end];
                try parseStyleRuleBody(state, selectors, raw_body, 0, depth);
            },
        }
    }
}

fn parseStyleRuleBody(
    state: *ParseState,
    parent_selectors: []const []const u8,
    raw_body: []const u8,
    nesting_depth: u8,
    media_depth: u8,
) ParseError!void {
    var pending_decls: std.ArrayList(Declaration) = .empty;
    var emitted_any = false;

    var i: usize = 0;
    while (i < raw_body.len) {
        i = skipWsAndComments(raw_body, i);
        if (i >= raw_body.len) break;
        if (raw_body[i] == ';') {
            i += 1;
            continue;
        }

        // Scan forward to determine whether this statement is a declaration (`;` or EOF)
        // or a nested block (`{ ... }`), respecting strings, comments, parens, and brackets.
        const stmt_start = i;
        var scan = i;
        var pdepth: usize = 0;
        var bdepth: usize = 0;
        var quote: u8 = 0;
        var delim_kind: enum { eof, semi, lbrace } = .eof;
        var delim_pos: usize = raw_body.len;

        while (scan < raw_body.len) : (scan += 1) {
            const c = raw_body[scan];
            if (quote != 0) {
                if (c == '\\' and scan + 1 < raw_body.len) {
                    scan += 1;
                } else if (c == quote) {
                    quote = 0;
                }
                continue;
            }
            if (c == '/' and scan + 1 < raw_body.len and raw_body[scan + 1] == '*') {
                scan += 2;
                while (scan + 1 < raw_body.len and !(raw_body[scan] == '*' and raw_body[scan + 1] == '/')) : (scan += 1) {}
                if (scan + 1 < raw_body.len) scan += 1;
                continue;
            }
            if (c == '"' or c == '\'') {
                quote = c;
                continue;
            }
            if (c == '(') {
                pdepth += 1;
                continue;
            }
            if (c == ')' and pdepth > 0) {
                pdepth -= 1;
                continue;
            }
            if (c == '[') {
                bdepth += 1;
                continue;
            }
            if (c == ']' and bdepth > 0) {
                bdepth -= 1;
                continue;
            }
            if (pdepth == 0 and bdepth == 0) {
                if (c == ';') {
                    delim_kind = .semi;
                    delim_pos = scan;
                    break;
                }
                if (c == '{') {
                    delim_kind = .lbrace;
                    delim_pos = scan;
                    break;
                }
            }
        }

        if (delim_kind == .lbrace) {
            // Find matching closing brace for the nested block.
            const block_start = delim_pos + 1;
            const block_end = findBalancedBrace(raw_body, delim_pos) orelse raw_body.len;
            i = if (block_end < raw_body.len) block_end + 1 else raw_body.len;

            // Flush any declarations accumulated before this nested rule to preserve cascade order.
            if (pending_decls.items.len > 0) {
                try state.emitRule(parent_selectors, try pending_decls.toOwnedSlice(state.aa));
                emitted_any = true;
            }

            const prelude = stripCommentsInline(trimCss(raw_body[stmt_start..delim_pos]));
            const nested_body = raw_body[block_start..block_end];

            if (prelude.len > 0 and prelude[0] == '@') {
                try handleNestedAtRule(state, parent_selectors, prelude, nested_body, nesting_depth, media_depth);
            } else if (prelude.len > 0 and nesting_depth < state.limits.max_nesting_depth) {
                const child_sels = try splitSelectorList(state.aa, prelude, state.limits.max_selectors_per_rule);
                if (child_sels.len > 0) {
                    const resolved = try resolveNestedSelectors(
                        state.aa,
                        parent_selectors,
                        child_sels,
                        state.limits.max_selectors_per_rule,
                    );
                    if (resolved.len > 0) {
                        try parseStyleRuleBody(state, resolved, nested_body, nesting_depth + 1, media_depth);
                        emitted_any = true;
                    }
                }
            }
        } else {
            const chunk = trimCss(raw_body[stmt_start..delim_pos]);
            i = if (delim_kind == .semi) delim_pos + 1 else raw_body.len;
            if (chunk.len == 0) continue;

            if (chunk[0] == '@') {
                // Nested statement at-rule (e.g. `@layer foo, bar;`)
                if (startsWithAtKeyword(chunk, "@layer")) {
                    const rest = stripCommentsInline(trimCss(chunk["@layer".len..]));
                    try registerLayerStatement(state, rest);
                }
                continue;
            }

            if (pending_decls.items.len < state.limits.max_declarations_per_rule) {
                if (parseSingleDeclaration(chunk)) |decl| {
                    try pending_decls.append(state.aa, decl);
                }
            }
        }
    }

    if (pending_decls.items.len > 0 or !emitted_any) {
        try state.emitRule(parent_selectors, try pending_decls.toOwnedSlice(state.aa));
    }
}

fn handleNestedAtRule(
    state: *ParseState,
    parent_selectors: []const []const u8,
    prelude: []const u8,
    nested_body: []const u8,
    nesting_depth: u8,
    media_depth: u8,
) ParseError!void {
    if (startsWithAtKeyword(prelude, "@media")) {
        if (media_depth >= state.limits.max_media_depth) return;
        const mq_text = trimCss(prelude["@media".len..]);
        const mq = try parseMediaQuery(state.aa, mq_text);
        try state.active_media.append(state.aa, mq);
        try parseStyleRuleBody(state, parent_selectors, nested_body, nesting_depth, media_depth + 1);
        _ = state.active_media.pop();
    } else if (startsWithAtKeyword(prelude, "@supports")) {
        if (media_depth >= state.limits.max_media_depth) return;
        const cond_text = trimCss(prelude["@supports".len..]);
        if (evalSupportsCondition(cond_text)) {
            try parseStyleRuleBody(state, parent_selectors, nested_body, nesting_depth, media_depth + 1);
        }
    } else if (startsWithAtKeyword(prelude, "@layer")) {
        if (state.active_layer.items.len >= state.limits.max_layer_depth) return;
        const layer_text = stripCommentsInline(trimCss(prelude["@layer".len..]));
        const pushed = try pushLayerBlock(state, layer_text);
        if (pushed == 0) return;
        try parseStyleRuleBody(state, parent_selectors, nested_body, nesting_depth, media_depth);
        state.active_layer.shrinkRetainingCapacity(state.active_layer.items.len - pushed);
    } else if (startsWithAtKeyword(prelude, "@container")) {
        if (state.active_containers.items.len >= state.limits.max_container_depth) return;
        const cq_text = trimCss(prelude["@container".len..]);
        const cq = try parseContainerQuery(state.aa, cq_text);
        try state.active_containers.append(state.aa, cq);
        try parseStyleRuleBody(state, parent_selectors, nested_body, nesting_depth, media_depth);
        _ = state.active_containers.pop();
    } else if (startsWithAtKeyword(prelude, "@scope")) {
        if (state.active_scopes.items.len >= state.limits.max_scope_depth) return;
        const scope_text = trimCss(prelude["@scope".len..]);
        const scope_rule = (try parseScopePrelude(state.aa, scope_text, state.limits.max_selectors_per_rule)) orelse return;
        try state.active_scopes.append(state.aa, scope_rule);
        try parseStyleRuleBody(state, parent_selectors, nested_body, nesting_depth, media_depth);
        _ = state.active_scopes.pop();
    }
}

fn startsWithAtKeyword(s: []const u8, kw: []const u8) bool {
    if (s.len < kw.len) return false;
    if (!std.ascii.eqlIgnoreCase(s[0..kw.len], kw)) return false;
    if (s.len == kw.len) return true;
    const next = s[kw.len];
    return isWhitespace(next) or next == '(' or next == '{' or next == ';';
}

fn findBalancedBrace(s: []const u8, open_idx: usize) ?usize {
    if (open_idx >= s.len or s[open_idx] != '{') return null;
    var depth: usize = 0;
    var quote: u8 = 0;
    var i = open_idx;
    while (i < s.len) : (i += 1) {
        const c = s[i];
        if (quote != 0) {
            if (c == '\\' and i + 1 < s.len) {
                i += 1;
            } else if (c == quote) {
                quote = 0;
            }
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

fn registerLayerStatement(state: *ParseState, prelude: []const u8) ParseError!void {
    if (prelude.len == 0) return;
    var it = std.mem.splitScalar(u8, prelude, ',');
    while (it.next()) |raw_name| {
        const name = stripCommentsInline(trimCss(raw_name));
        if (name.len == 0) return;
        const segs = try parseDottedLayerName(state.aa, name) orelse return;
        if (state.active_layer.items.len + segs.len > state.limits.max_layer_depth) continue;
        var full: std.ArrayList([]const u8) = .empty;
        try full.appendSlice(state.aa, state.active_layer.items);
        try full.appendSlice(state.aa, segs);
        try state.recordLayerPath(full.items);
    }
}

fn pushLayerBlock(state: *ParseState, prelude: []const u8) ParseError!usize {
    if (prelude.len == 0) {
        // Anonymous layer `@layer { ... }`
        const anon_name = try std.fmt.allocPrint(state.aa, "__anon_{d}", .{state.next_anon_layer});
        state.next_anon_layer += 1;
        try state.active_layer.append(state.aa, anon_name);
        try state.recordLayerPath(state.active_layer.items);
        return 1;
    }
    const segs = try parseDottedLayerName(state.aa, prelude) orelse return 0;
    if (state.active_layer.items.len + segs.len > state.limits.max_layer_depth) return 0;
    for (segs) |seg| {
        try state.active_layer.append(state.aa, seg);
    }
    try state.recordLayerPath(state.active_layer.items);
    return segs.len;
}

fn parseDottedLayerName(aa: std.mem.Allocator, raw: []const u8) ParseError!?[][]const u8 {
    if (raw.len == 0) return null;
    var segs: std.ArrayList([]const u8) = .empty;
    var it = std.mem.splitScalar(u8, raw, '.');
    while (it.next()) |part| {
        if (part.len == 0) return null;
        if (!isValidLayerIdent(part)) return null;
        try segs.append(aa, part);
    }
    if (segs.items.len == 0) return null;
    return try segs.toOwnedSlice(aa);
}

fn isValidLayerIdent(s: []const u8) bool {
    if (s.len == 0) return false;
    if (!isIdentStart(s, 0)) return false;
    for (s) |c| {
        if (!isIdentChar(c)) return false;
    }
    return true;
}

fn isSingleCompoundSelector(s: []const u8) bool {
    var pdepth: usize = 0;
    var bdepth: usize = 0;
    var quote: u8 = 0;
    var i: usize = 0;
    while (i < s.len) : (i += 1) {
        const c = s[i];
        if (quote != 0) {
            if (c == '\\' and i + 1 < s.len) {
                i += 1;
            } else if (c == quote) {
                quote = 0;
            }
            continue;
        }
        if (c == '"' or c == '\'') {
            quote = c;
            continue;
        }
        if (c == '(') {
            pdepth += 1;
            continue;
        }
        if (c == ')' and pdepth > 0) {
            pdepth -= 1;
            continue;
        }
        if (c == '[') {
            bdepth += 1;
            continue;
        }
        if (c == ']' and bdepth > 0) {
            bdepth -= 1;
            continue;
        }
        if (pdepth == 0 and bdepth == 0) {
            if (isWhitespace(c) or c == '>' or c == '+' or c == '~' or c == ',') return false;
        }
    }
    return true;
}

fn resolveNestedSelectors(
    aa: std.mem.Allocator,
    parent_selectors: []const []const u8,
    child_selectors: []const []const u8,
    max_sels: usize,
) ParseError![][]const u8 {
    // Build canonical `:is(...)` form for multi-selector or complex parents,
    // and direct form for single compound parents.
    const parent_is_wrapped = blk: {
        var buf: std.ArrayList(u8) = .empty;
        try buf.appendSlice(aa, ":is(");
        for (parent_selectors, 0..) |ps, idx| {
            if (idx > 0) try buf.appendSlice(aa, ", ");
            try buf.appendSlice(aa, ps);
        }
        try buf.append(aa, ')');
        break :blk try buf.toOwnedSlice(aa);
    };

    const parent_direct: []const u8 = if (parent_selectors.len == 1 and isSingleCompoundSelector(parent_selectors[0]))
        parent_selectors[0]
    else
        parent_is_wrapped;

    const parent_starts_with_tag = parent_direct.len > 0 and
        (std.ascii.isAlphabetic(parent_direct[0]) or parent_direct[0] == '_' or parent_direct[0] == '-');

    var out: std.ArrayList([]const u8) = .empty;
    for (child_selectors) |child| {
        if (out.items.len >= max_sels) break;
        if (containsNestingAmpersand(child)) {
            var buf: std.ArrayList(u8) = .empty;
            var quote: u8 = 0;
            var i: usize = 0;
            while (i < child.len) : (i += 1) {
                const c = child[i];
                if (quote != 0) {
                    try buf.append(aa, c);
                    if (c == '\\' and i + 1 < child.len) {
                        i += 1;
                        try buf.append(aa, child[i]);
                    } else if (c == quote) {
                        quote = 0;
                    }
                    continue;
                }
                if (c == '"' or c == '\'') {
                    quote = c;
                    try buf.append(aa, c);
                    continue;
                }
                if (c == '&') {
                    const prev_attached = i > 0 and !isWhitespace(child[i - 1]) and
                        child[i - 1] != '>' and child[i - 1] != '+' and child[i - 1] != '~' and
                        child[i - 1] != '(' and child[i - 1] != ',';
                    if (prev_attached and parent_starts_with_tag) {
                        try buf.appendSlice(aa, parent_is_wrapped);
                    } else {
                        try buf.appendSlice(aa, parent_direct);
                    }
                    continue;
                }
                try buf.append(aa, c);
            }
            try out.append(aa, try buf.toOwnedSlice(aa));
        } else {
            // Implicit descendant or implicit relative combinator (`> .x`, `+ p`, `~ li`, `.child`)
            const combined = try std.fmt.allocPrint(aa, "{s} {s}", .{ parent_direct, child });
            try out.append(aa, combined);
        }
    }
    return out.toOwnedSlice(aa);
}

fn containsNestingAmpersand(s: []const u8) bool {
    var quote: u8 = 0;
    var i: usize = 0;
    while (i < s.len) : (i += 1) {
        const c = s[i];
        if (quote != 0) {
            if (c == '\\' and i + 1 < s.len) {
                i += 1;
            } else if (c == quote) {
                quote = 0;
            }
            continue;
        }
        if (c == '"' or c == '\'') {
            quote = c;
            continue;
        }
        if (c == '&') return true;
    }
    return false;
}

fn parseKeyframeName(raw: []const u8) ?[]const u8 {
    if (raw.len == 0) return null;
    if (raw.len >= 2 and ((raw[0] == '"' and raw[raw.len - 1] == '"') or (raw[0] == '\'' and raw[raw.len - 1] == '\''))) {
        const inner = raw[1 .. raw.len - 1];
        return if (inner.len > 0) inner else null;
    }
    if (std.ascii.eqlIgnoreCase(raw, "none")) return null;
    if (!isValidLayerIdent(raw)) return null;
    return raw;
}

fn parseKeyframeStops(aa: std.mem.Allocator, raw_body: []const u8, limits: Limits) ParseError![]animation.KeyframeStop {
    var stops: std.ArrayList(animation.KeyframeStop) = .empty;
    var i: usize = 0;

    while (i < raw_body.len) {
        i = skipWsAndComments(raw_body, i);
        if (i >= raw_body.len) break;

        const sel_start = i;
        var lbrace_pos: ?usize = null;
        while (i < raw_body.len) : (i += 1) {
            if (raw_body[i] == '{') {
                lbrace_pos = i;
                break;
            }
        }
        const open = lbrace_pos orelse break;
        const close = findBalancedBrace(raw_body, open) orelse raw_body.len;
        i = if (close < raw_body.len) close + 1 else raw_body.len;

        const stop_sel = stripCommentsInline(trimCss(raw_body[sel_start..open]));
        if (stop_sel.len == 0) continue;

        const all_decls = try parseDeclarations(aa, raw_body[open + 1 .. close], limits.max_declarations_per_rule);
        // Per CSS Animations Level 1, `!important` declarations inside `@keyframes` are ignored.
        var filtered: std.ArrayList(Declaration) = .empty;
        for (all_decls) |d| {
            if (!d.important) try filtered.append(aa, d);
        }
        const decls = try filtered.toOwnedSlice(aa);

        var it = std.mem.splitScalar(u8, stop_sel, ',');
        while (it.next()) |raw_part| {
            if (stops.items.len >= limits.max_keyframe_stops) break;
            const part = stripCommentsInline(trimCss(raw_part));
            const offset = parseKeyframeOffset(part) orelse continue;
            try stops.append(aa, .{
                .offset = offset,
                .declarations = decls,
            });
        }
    }

    return stops.toOwnedSlice(aa);
}

fn parseKeyframeOffset(s: []const u8) ?f32 {
    if (s.len == 0) return null;
    if (std.ascii.eqlIgnoreCase(s, "from")) return 0.0;
    if (std.ascii.eqlIgnoreCase(s, "to")) return 1.0;
    if (s[s.len - 1] != '%') return null;
    const v = std.fmt.parseFloat(f32, trimCss(s[0 .. s.len - 1])) catch return null;
    if (!std.math.isFinite(v) or v < 0.0 or v > 100.0) return null;
    return v / 100.0;
}

fn skipUnknownAtRule(tok: *Tokenizer) ParseError!void {
    while (true) {
        const t = try tok.next();
        switch (t.kind) {
            .eof, .semicolon => return,
            .lbrace => {
                try skipBalancedBlock(tok);
                return;
            },
            else => continue,
        }
    }
}

fn skipBalancedBlock(tok: *Tokenizer) ParseError!void {
    var depth: usize = 1;
    while (depth > 0) {
        const t = try tok.next();
        switch (t.kind) {
            .eof => return,
            .lbrace => depth += 1,
            .rbrace => depth -= 1,
            else => continue,
        }
    }
}

pub fn parseInlineDeclarations(allocator: std.mem.Allocator, input: []const u8, limits: Limits) ParseError![]Declaration {
    if (input.len > limits.max_input_bytes) return error.InputTooLarge;
    return parseDeclarations(allocator, input, limits.max_declarations_per_rule);
}

pub fn parseDeclarations(allocator: std.mem.Allocator, raw: []const u8, max_decls: usize) ![]Declaration {
    var decls: std.ArrayList(Declaration) = .empty;
    errdefer decls.deinit(allocator);

    var i: usize = 0;
    var decl_start: usize = 0;
    var paren_depth: usize = 0;
    var bracket_depth: usize = 0;
    var quote: u8 = 0;

    while (i <= raw.len) : (i += 1) {
        const at_end = (i == raw.len);
        if (!at_end) {
            const c = raw[i];
            if (quote != 0) {
                if (c == '\\' and i + 1 < raw.len) {
                    i += 1;
                } else if (c == quote) {
                    quote = 0;
                }
                continue;
            }
            if (c == '/' and i + 1 < raw.len and raw[i + 1] == '*') {
                i += 2;
                while (i + 1 < raw.len and !(raw[i] == '*' and raw[i + 1] == '/')) : (i += 1) {}
                if (i + 1 < raw.len) i += 1;
                continue;
            }
            if (c == '"' or c == '\'') {
                quote = c;
                continue;
            }
            if (c == '(') {
                paren_depth += 1;
                continue;
            }
            if (c == ')' and paren_depth > 0) {
                paren_depth -= 1;
                continue;
            }
            if (c == '[') {
                bracket_depth += 1;
                continue;
            }
            if (c == ']' and bracket_depth > 0) {
                bracket_depth -= 1;
                continue;
            }
            if (c != ';' or paren_depth > 0 or bracket_depth > 0) continue;
        }

        const chunk = trimCss(raw[decl_start..i]);
        decl_start = i + 1;
        if (chunk.len == 0) continue;
        if (decls.items.len >= max_decls) break;

        if (parseSingleDeclaration(chunk)) |decl| {
            try decls.append(allocator, decl);
        }
    }
    return decls.toOwnedSlice(allocator);
}

fn parseSingleDeclaration(chunk: []const u8) ?Declaration {
    const colon_idx = std.mem.indexOfScalar(u8, chunk, ':') orelse return null;
    const prop = stripCommentsInline(trimCss(chunk[0..colon_idx]));
    if (prop.len == 0) return null;
    if (!isValidPropertyName(prop)) return null;

    var val = trimCss(chunk[colon_idx + 1 ..]);
    if (val.len == 0) return null;

    var important = false;
    if (stripImportant(val)) |stripped| {
        val = stripped;
        important = true;
    }
    if (val.len == 0) return null;
    return .{
        .property = prop,
        .value = val,
        .important = important,
    };
}

fn isValidPropertyName(name: []const u8) bool {
    if (name.len == 0) return false;
    if (std.mem.startsWith(u8, name, "--")) return name.len > 2;
    for (name) |c| {
        if (!(std.ascii.isAlphanumeric(c) or c == '-' or c == '_')) return false;
    }
    return true;
}

fn stripImportant(val: []const u8) ?[]const u8 {
    const trimmed = trimCss(val);
    if (trimmed.len < 10) return null;
    const tail = trimmed[trimmed.len - 9 ..];
    if (!std.ascii.eqlIgnoreCase(tail, "important")) return null;
    var bang = trimmed.len - 9;
    while (bang > 0 and isWhitespace(trimmed[bang - 1])) : (bang -= 1) {}
    if (bang == 0 or trimmed[bang - 1] != '!') return null;
    return trimCss(trimmed[0 .. bang - 1]);
}

fn splitSelectorList(allocator: std.mem.Allocator, raw: []const u8, max_sels: usize) ![][]const u8 {
    var list: std.ArrayList([]const u8) = .empty;
    errdefer list.deinit(allocator);

    var i: usize = 0;
    var start: usize = 0;
    var paren_depth: usize = 0;
    var bracket_depth: usize = 0;
    var quote: u8 = 0;

    while (i <= raw.len) : (i += 1) {
        const at_end = (i == raw.len);
        if (!at_end) {
            const c = raw[i];
            if (quote != 0) {
                if (c == '\\' and i + 1 < raw.len) {
                    i += 1;
                } else if (c == quote) {
                    quote = 0;
                }
                continue;
            }
            if (c == '"' or c == '\'') {
                quote = c;
                continue;
            }
            if (c == '/' and i + 1 < raw.len and raw[i + 1] == '*') {
                i += 2;
                while (i + 1 < raw.len and !(raw[i] == '*' and raw[i + 1] == '/')) : (i += 1) {}
                if (i + 1 < raw.len) i += 1;
                continue;
            }
            if (c == '(') {
                paren_depth += 1;
                continue;
            }
            if (c == ')' and paren_depth > 0) {
                paren_depth -= 1;
                continue;
            }
            if (c == '[') {
                bracket_depth += 1;
                continue;
            }
            if (c == ']' and bracket_depth > 0) {
                bracket_depth -= 1;
                continue;
            }
            if (c != ',' or paren_depth > 0 or bracket_depth > 0) continue;
        }

        const part = trimCss(raw[start..i]);
        start = i + 1;
        if (part.len == 0) continue;
        if (list.items.len >= max_sels) break;
        try list.append(allocator, part);
    }

    return list.toOwnedSlice(allocator);
}

const max_media_cond_depth: u8 = 16;

pub fn parseMediaQuery(allocator: std.mem.Allocator, raw: []const u8) !MediaQuery {
    const trimmed = trimCss(raw);
    if (trimmed.len == 0) return .{ .conditions = &.{} };

    var conds: std.ArrayList(MediaCondition) = .empty;
    errdefer conds.deinit(allocator);

    var pos: usize = 0;
    var seg_start: usize = 0;
    var pdepth: usize = 0;
    var quote: u8 = 0;
    while (pos <= trimmed.len) : (pos += 1) {
        const at_end = (pos == trimmed.len);
        if (!at_end) {
            const c = trimmed[pos];
            if (quote != 0) {
                if (c == '\\' and pos + 1 < trimmed.len) {
                    pos += 1;
                } else if (c == quote) {
                    quote = 0;
                }
                continue;
            }
            if (c == '"' or c == '\'') {
                quote = c;
                continue;
            }
            if (c == '(') {
                pdepth += 1;
                continue;
            }
            if (c == ')' and pdepth > 0) {
                pdepth -= 1;
                continue;
            }
            if (c != ',' or pdepth > 0) continue;
        }
        const part = trimCss(trimmed[seg_start..pos]);
        seg_start = pos + 1;
        if (part.len == 0) continue;
        try conds.append(allocator, try parseMediaConditionDepth(allocator, part, 0));
    }

    return .{ .conditions = try conds.toOwnedSlice(allocator) };
}

fn parseMediaConditionDepth(allocator: std.mem.Allocator, raw: []const u8, depth: u8) std.mem.Allocator.Error!MediaCondition {
    if (depth >= max_media_cond_depth) {
        const f = try allocator.alloc(MediaFeature, 1);
        f[0] = .always_false;
        return .{ .negated = false, .features = f };
    }

    var rest = stripCommentsInline(trimCss(raw));
    if (rest.len == 0) {
        const f = try allocator.alloc(MediaFeature, 1);
        f[0] = .always_false;
        return .{ .negated = false, .features = f };
    }

    var negated = false;
    if (startsWithWordIgnoreCase(rest, "not")) {
        negated = true;
        rest = stripCommentsInline(trimCss(rest[3..]));
    } else if (startsWithWordIgnoreCase(rest, "only")) {
        rest = stripCommentsInline(trimCss(rest[4..]));
    }
    if (rest.len == 0) {
        const f = try allocator.alloc(MediaFeature, 1);
        f[0] = .always_false;
        return .{ .negated = false, .features = f };
    }

    // Split top-level `or` branches when present.
    var or_branches: std.ArrayList(MediaCondition) = .empty;
    errdefer or_branches.deinit(allocator);
    var saw_or = false;
    {
        var scan: usize = 0;
        var seg_start: usize = 0;
        var pdepth: usize = 0;
        while (scan < rest.len) : (scan += 1) {
            const c = rest[scan];
            if (c == '(') {
                pdepth += 1;
            } else if (c == ')' and pdepth > 0) {
                pdepth -= 1;
            } else if (pdepth == 0 and scan > 0 and (isWhitespace(rest[scan - 1]) or rest[scan - 1] == ')') and
                scan + 2 < rest.len and
                (rest[scan] == 'o' or rest[scan] == 'O') and
                (rest[scan + 1] == 'r' or rest[scan + 1] == 'R') and
                (isWhitespace(rest[scan + 2]) or rest[scan + 2] == '('))
            {
                saw_or = true;
                const seg = trimCss(rest[seg_start..scan]);
                try or_branches.append(allocator, try parseMediaAndChain(allocator, seg, depth + 1));
                seg_start = scan + 2;
                scan += 1;
            }
        }
        if (saw_or) {
            const tail = trimCss(rest[seg_start..]);
            try or_branches.append(allocator, try parseMediaAndChain(allocator, tail, depth + 1));
            const feat = try allocator.alloc(MediaFeature, 1);
            feat[0] = .{ .group_or = try or_branches.toOwnedSlice(allocator) };
            return .{ .negated = negated, .features = feat };
        }
    }

    var cond = try parseMediaAndChain(allocator, rest, depth);
    cond.negated = negated;
    return cond;
}

fn parseMediaAndChain(allocator: std.mem.Allocator, rest: []const u8, depth: u8) std.mem.Allocator.Error!MediaCondition {
    if (depth >= max_media_cond_depth or rest.len == 0) {
        const f = try allocator.alloc(MediaFeature, 1);
        f[0] = .always_false;
        return .{ .negated = false, .features = f };
    }

    var features: std.ArrayList(MediaFeature) = .empty;
    errdefer features.deinit(allocator);

    var i: usize = 0;
    var expect_operand = true;
    var saw_media_type = false;

    while (i < rest.len) {
        i = skipWsAndComments(rest, i);
        if (i >= rest.len) break;

        if (rest[i] == '(') {
            const close = findBalancedParen(rest, i) orelse {
                try features.append(allocator, .always_false);
                break;
            };
            const inner = stripCommentsInline(trimCss(rest[i + 1 .. close]));
            i = close + 1;
            try features.append(allocator, try parseMediaParen(allocator, inner, depth + 1));
            expect_operand = false;
        } else {
            const wstart = i;
            while (i < rest.len and !isWhitespace(rest[i]) and rest[i] != '(' and rest[i] != ')') : (i += 1) {}
            const word = rest[wstart..i];
            if (std.ascii.eqlIgnoreCase(word, "and")) {
                if (expect_operand) {
                    try features.append(allocator, .always_false);
                    break;
                }
                expect_operand = true;
                continue;
            }
            if (std.ascii.eqlIgnoreCase(word, "not")) {
                i = skipWsAndComments(rest, i);
                if (i >= rest.len or rest[i] != '(') {
                    try features.append(allocator, .always_false);
                    break;
                }
                const close = findBalancedParen(rest, i) orelse {
                    try features.append(allocator, .always_false);
                    break;
                };
                const inner = stripCommentsInline(trimCss(rest[i + 1 .. close]));
                i = close + 1;
                const sub_ptr = try allocator.create(MediaCondition);
                sub_ptr.* = try parseMediaConditionDepth(allocator, inner, depth + 1);
                try features.append(allocator, .{ .negated_cond = sub_ptr });
                expect_operand = false;
                continue;
            }
            if (!saw_media_type and features.items.len == 0) {
                saw_media_type = true;
                expect_operand = false;
                if (std.ascii.eqlIgnoreCase(word, "all") or std.ascii.eqlIgnoreCase(word, "screen")) {
                    continue;
                }
                try features.append(allocator, .always_false);
                continue;
            }
            // Unknown trailing token fails closed.
            try features.append(allocator, .always_false);
            break;
        }
    }

    if (expect_operand) {
        try features.append(allocator, .always_false);
    }

    return .{
        .negated = false,
        .features = try features.toOwnedSlice(allocator),
    };
}

fn parseMediaParen(allocator: std.mem.Allocator, inner: []const u8, depth: u8) std.mem.Allocator.Error!MediaFeature {
    if (depth >= max_media_cond_depth or inner.len == 0) return .always_false;

    // Nested parenthesized condition: `((width >= 500px) or (prefers-color-scheme: dark))` or `(not (...))`
    if (inner[0] == '(' or startsWithWordIgnoreCase(inner, "not")) {
        const sub = try parseMediaConditionDepth(allocator, inner, depth + 1);
        if (sub.negated) {
            const sub_ptr = try allocator.create(MediaCondition);
            sub_ptr.* = .{ .negated = false, .features = sub.features };
            return .{ .negated_cond = sub_ptr };
        }
        return .{ .group_and = sub.features };
    }

    // Check for Media Queries Level 4 range syntax (`<`, `<=`, `=`, `>=`, `>`) when no top-level colon.
    if (std.mem.indexOfScalar(u8, inner, ':') == null) {
        return try parseMediaRangeFeature(allocator, inner);
    }

    return parseMediaColonFeature(inner);
}

fn parseMediaColonFeature(inner: []const u8) MediaFeature {
    const colon = std.mem.indexOfScalar(u8, inner, ':') orelse return .unknown;
    const name = trimCss(inner[0..colon]);
    const val = trimCss(inner[colon + 1 ..]);
    if (name.len == 0 or val.len == 0) return .unknown;

    if (std.ascii.eqlIgnoreCase(name, "min-width")) {
        const px = parseMediaPx(val) orelse return .unknown;
        return .{ .min_width = px };
    }
    if (std.ascii.eqlIgnoreCase(name, "max-width")) {
        const px = parseMediaPx(val) orelse return .unknown;
        return .{ .max_width = px };
    }
    if (std.ascii.eqlIgnoreCase(name, "width")) {
        const px = parseMediaPx(val) orelse return .unknown;
        return .{ .range = .{ .axis = .width, .op = .eq, .value = px } };
    }
    if (std.ascii.eqlIgnoreCase(name, "min-height")) {
        const px = parseMediaPx(val) orelse return .unknown;
        return .{ .min_height = px };
    }
    if (std.ascii.eqlIgnoreCase(name, "max-height")) {
        const px = parseMediaPx(val) orelse return .unknown;
        return .{ .max_height = px };
    }
    if (std.ascii.eqlIgnoreCase(name, "height")) {
        const px = parseMediaPx(val) orelse return .unknown;
        return .{ .range = .{ .axis = .height, .op = .eq, .value = px } };
    }
    if (std.ascii.eqlIgnoreCase(name, "prefers-color-scheme")) {
        if (std.ascii.eqlIgnoreCase(val, "dark")) return .{ .prefers_color_scheme = .dark };
        if (std.ascii.eqlIgnoreCase(val, "light")) return .{ .prefers_color_scheme = .light };
        return .unknown;
    }
    if (std.ascii.eqlIgnoreCase(name, "prefers-reduced-motion")) {
        if (std.ascii.eqlIgnoreCase(val, "reduce")) return .{ .prefers_reduced_motion = .reduce };
        if (std.ascii.eqlIgnoreCase(val, "no-preference")) return .{ .prefers_reduced_motion = .no_preference };
        return .unknown;
    }
    if (std.ascii.eqlIgnoreCase(name, "orientation")) {
        if (std.ascii.eqlIgnoreCase(val, "portrait")) return .{ .orientation = .portrait };
        if (std.ascii.eqlIgnoreCase(val, "landscape")) return .{ .orientation = .landscape };
        return .unknown;
    }
    if (std.ascii.eqlIgnoreCase(name, "aspect-ratio")) {
        const ratio = parseMediaRatio(val) orelse return .unknown;
        return .{ .range = .{ .axis = .aspect_ratio, .op = .eq, .value = ratio } };
    }
    if (std.ascii.eqlIgnoreCase(name, "min-aspect-ratio")) {
        const ratio = parseMediaRatio(val) orelse return .unknown;
        return .{ .range = .{ .axis = .aspect_ratio, .op = .gte, .value = ratio } };
    }
    if (std.ascii.eqlIgnoreCase(name, "max-aspect-ratio")) {
        const ratio = parseMediaRatio(val) orelse return .unknown;
        return .{ .range = .{ .axis = .aspect_ratio, .op = .lte, .value = ratio } };
    }
    return .unknown;
}

const RangeOpSpan = struct {
    start: usize,
    end: usize,
    op: MediaRangeOp,
};

fn findNextRangeOp(s: []const u8, from: usize) ?RangeOpSpan {
    var i = from;
    while (i < s.len) : (i += 1) {
        const c = s[i];
        if (c == '<') {
            if (i + 1 < s.len and s[i + 1] == '=') {
                return .{ .start = i, .end = i + 2, .op = .lte };
            }
            return .{ .start = i, .end = i + 1, .op = .lt };
        }
        if (c == '>') {
            if (i + 1 < s.len and s[i + 1] == '=') {
                return .{ .start = i, .end = i + 2, .op = .gte };
            }
            return .{ .start = i, .end = i + 1, .op = .gt };
        }
        if (c == '=') {
            return .{ .start = i, .end = i + 1, .op = .eq };
        }
    }
    return null;
}

fn parseMediaAxis(name: []const u8) ?MediaAxis {
    if (std.ascii.eqlIgnoreCase(name, "width")) return .width;
    if (std.ascii.eqlIgnoreCase(name, "height")) return .height;
    if (std.ascii.eqlIgnoreCase(name, "aspect-ratio")) return .aspect_ratio;
    return null;
}

fn parseMediaAxisValue(axis: MediaAxis, raw: []const u8) ?f32 {
    return switch (axis) {
        .width, .height => parseMediaPx(raw),
        .aspect_ratio => parseMediaRatio(raw),
    };
}

fn parseMediaRatio(raw: []const u8) ?f32 {
    const s = trimCss(raw);
    if (s.len == 0) return null;
    if (std.mem.indexOfScalar(u8, s, '/')) |slash| {
        const num = std.fmt.parseFloat(f32, trimCss(s[0..slash])) catch return null;
        const den = std.fmt.parseFloat(f32, trimCss(s[slash + 1 ..])) catch return null;
        if (!std.math.isFinite(num) or !std.math.isFinite(den) or num < 0.0 or den <= 0.0) return null;
        const r = num / den;
        return if (std.math.isFinite(r)) r else null;
    }
    const v = std.fmt.parseFloat(f32, s) catch return null;
    if (!std.math.isFinite(v) or v < 0.0) return null;
    return v;
}

fn parseMediaRangeFeature(allocator: std.mem.Allocator, inner: []const u8) !MediaFeature {
    const first_op = findNextRangeOp(inner, 0) orelse {
        // Boolean context media features per Media Queries Level 4.
        if (std.ascii.eqlIgnoreCase(inner, "width")) {
            return .{ .range = .{ .axis = .width, .op = .gt, .value = 0.0 } };
        }
        if (std.ascii.eqlIgnoreCase(inner, "height")) {
            return .{ .range = .{ .axis = .height, .op = .gt, .value = 0.0 } };
        }
        if (std.ascii.eqlIgnoreCase(inner, "prefers-color-scheme")) {
            return .always_true;
        }
        if (std.ascii.eqlIgnoreCase(inner, "prefers-reduced-motion")) {
            return .{ .prefers_reduced_motion = .reduce };
        }
        return .unknown;
    };
    const lhs = trimCss(inner[0..first_op.start]);
    const after_first = inner[first_op.end..];

    if (findNextRangeOp(after_first, 0)) |second_op_rel| {
        // Double-bounded range: e.g. `400px <= width <= 1024px` or `1024px >= width >= 400px`.
        if (findNextRangeOp(after_first, second_op_rel.end) != null) return .unknown;
        const mid = trimCss(after_first[0..second_op_rel.start]);
        const rhs = trimCss(after_first[second_op_rel.end..]);

        // Both operators must point in the same direction (both < / <=, or both > / >=).
        const both_lt = (first_op.op == .lt or first_op.op == .lte) and
            (second_op_rel.op == .lt or second_op_rel.op == .lte);
        const both_gt = (first_op.op == .gt or first_op.op == .gte) and
            (second_op_rel.op == .gt or second_op_rel.op == .gte);
        if (!both_lt and !both_gt) return .unknown;

        const axis = parseMediaAxis(mid) orelse return .unknown;
        const v1 = parseMediaAxisValue(axis, lhs) orelse return .unknown;
        const v2 = parseMediaAxisValue(axis, rhs) orelse return .unknown;

        const pair = try allocator.alloc(MediaFeature, 2);
        pair[0] = .{ .range = .{ .axis = axis, .op = first_op.op.flip(), .value = v1 } };
        pair[1] = .{ .range = .{ .axis = axis, .op = second_op_rel.op, .value = v2 } };
        return .{ .group_and = pair };
    }

    const rhs = trimCss(after_first);
    if (parseMediaAxis(lhs)) |axis| {
        const val = parseMediaAxisValue(axis, rhs) orelse return .unknown;
        return .{ .range = .{ .axis = axis, .op = first_op.op, .value = val } };
    }
    if (parseMediaAxis(rhs)) |axis| {
        const val = parseMediaAxisValue(axis, lhs) orelse return .unknown;
        return .{ .range = .{ .axis = axis, .op = first_op.op.flip(), .value = val } };
    }
    return .unknown;
}

pub fn parseContainerQuery(allocator: std.mem.Allocator, raw: []const u8) std.mem.Allocator.Error!ContainerQuery {
    const cleaned = stripCommentsInline(trimCss(raw));
    if (cleaned.len == 0) {
        const f = try allocator.alloc(ContainerFeature, 1);
        f[0] = .always_false;
        return .{ .name = null, .condition = .{ .negated = false, .features = f }, .raw_condition = "" };
    }

    var name: ?[]const u8 = null;
    var cond_raw = cleaned;

    if (cleaned[0] != '(') {
        var i: usize = 0;
        while (i < cleaned.len and !isWhitespace(cleaned[i]) and cleaned[i] != '(') : (i += 1) {}
        const first = cleaned[0..i];
        if (!std.ascii.eqlIgnoreCase(first, "not") and values.isValidContainerIdent(first)) {
            name = first;
            cond_raw = stripCommentsInline(trimCss(cleaned[i..]));
        }
    }

    if (cond_raw.len == 0) {
        const f = try allocator.alloc(ContainerFeature, 1);
        f[0] = .always_false;
        return .{ .name = name, .condition = .{ .negated = false, .features = f }, .raw_condition = "" };
    }

    const cond = try parseContainerConditionDepth(allocator, cond_raw, 0);
    return .{
        .name = name,
        .condition = cond,
        .raw_condition = cond_raw,
    };
}

fn parseContainerConditionDepth(allocator: std.mem.Allocator, raw: []const u8, depth: u8) std.mem.Allocator.Error!ContainerCondition {
    if (depth >= max_media_cond_depth) {
        const f = try allocator.alloc(ContainerFeature, 1);
        f[0] = .always_false;
        return .{ .negated = false, .features = f };
    }

    var rest = stripCommentsInline(trimCss(raw));
    if (rest.len == 0) {
        const f = try allocator.alloc(ContainerFeature, 1);
        f[0] = .always_false;
        return .{ .negated = false, .features = f };
    }

    var negated = false;
    if (startsWithWordIgnoreCase(rest, "not")) {
        negated = true;
        rest = stripCommentsInline(trimCss(rest[3..]));
    }
    if (rest.len == 0) {
        const f = try allocator.alloc(ContainerFeature, 1);
        f[0] = .always_false;
        return .{ .negated = false, .features = f };
    }

    var or_branches: std.ArrayList(ContainerCondition) = .empty;
    errdefer or_branches.deinit(allocator);
    var saw_or = false;
    {
        var scan: usize = 0;
        var seg_start: usize = 0;
        var pdepth: usize = 0;
        while (scan < rest.len) : (scan += 1) {
            const c = rest[scan];
            if (c == '(') {
                pdepth += 1;
            } else if (c == ')' and pdepth > 0) {
                pdepth -= 1;
            } else if (pdepth == 0 and scan > 0 and (isWhitespace(rest[scan - 1]) or rest[scan - 1] == ')') and
                scan + 2 < rest.len and
                (rest[scan] == 'o' or rest[scan] == 'O') and
                (rest[scan + 1] == 'r' or rest[scan + 1] == 'R') and
                (isWhitespace(rest[scan + 2]) or rest[scan + 2] == '('))
            {
                saw_or = true;
                const seg = trimCss(rest[seg_start..scan]);
                try or_branches.append(allocator, try parseContainerAndChain(allocator, seg, depth + 1));
                seg_start = scan + 2;
                scan += 1;
            }
        }
        if (saw_or) {
            const tail = trimCss(rest[seg_start..]);
            try or_branches.append(allocator, try parseContainerAndChain(allocator, tail, depth + 1));
            const feat = try allocator.alloc(ContainerFeature, 1);
            feat[0] = .{ .group_or = try or_branches.toOwnedSlice(allocator) };
            return .{ .negated = negated, .features = feat };
        }
    }

    var cond = try parseContainerAndChain(allocator, rest, depth);
    cond.negated = negated;
    return cond;
}

fn parseContainerAndChain(allocator: std.mem.Allocator, rest: []const u8, depth: u8) std.mem.Allocator.Error!ContainerCondition {
    if (depth >= max_media_cond_depth or rest.len == 0) {
        const f = try allocator.alloc(ContainerFeature, 1);
        f[0] = .always_false;
        return .{ .negated = false, .features = f };
    }

    var features: std.ArrayList(ContainerFeature) = .empty;
    errdefer features.deinit(allocator);

    var i: usize = 0;
    var expect_operand = true;

    while (i < rest.len) {
        i = skipWsAndComments(rest, i);
        if (i >= rest.len) break;

        if (rest[i] == '(') {
            const close = findBalancedParen(rest, i) orelse {
                try features.append(allocator, .always_false);
                break;
            };
            const inner = stripCommentsInline(trimCss(rest[i + 1 .. close]));
            i = close + 1;
            try features.append(allocator, try parseContainerParen(allocator, inner, depth + 1));
            expect_operand = false;
        } else {
            const wstart = i;
            while (i < rest.len and !isWhitespace(rest[i]) and rest[i] != '(' and rest[i] != ')') : (i += 1) {}
            const word = rest[wstart..i];
            if (std.ascii.eqlIgnoreCase(word, "and")) {
                if (expect_operand) {
                    try features.append(allocator, .always_false);
                    break;
                }
                expect_operand = true;
                continue;
            }
            if (std.ascii.eqlIgnoreCase(word, "not")) {
                i = skipWsAndComments(rest, i);
                if (i >= rest.len or rest[i] != '(') {
                    try features.append(allocator, .always_false);
                    break;
                }
                const close = findBalancedParen(rest, i) orelse {
                    try features.append(allocator, .always_false);
                    break;
                };
                const inner = stripCommentsInline(trimCss(rest[i + 1 .. close]));
                i = close + 1;
                const sub_ptr = try allocator.create(ContainerCondition);
                sub_ptr.* = try parseContainerConditionDepth(allocator, inner, depth + 1);
                try features.append(allocator, .{ .negated_cond = sub_ptr });
                expect_operand = false;
                continue;
            }
            try features.append(allocator, .always_false);
            break;
        }
    }

    if (expect_operand) {
        try features.append(allocator, .always_false);
    }

    return .{
        .negated = false,
        .features = try features.toOwnedSlice(allocator),
    };
}

fn parseContainerParen(allocator: std.mem.Allocator, inner: []const u8, depth: u8) std.mem.Allocator.Error!ContainerFeature {
    if (depth >= max_media_cond_depth or inner.len == 0) return .always_false;

    if (inner[0] == '(' or startsWithWordIgnoreCase(inner, "not")) {
        const sub = try parseContainerConditionDepth(allocator, inner, depth + 1);
        if (sub.negated) {
            const sub_ptr = try allocator.create(ContainerCondition);
            sub_ptr.* = .{ .negated = false, .features = sub.features };
            return .{ .negated_cond = sub_ptr };
        }
        return .{ .group_and = sub.features };
    }

    if (std.mem.indexOfScalar(u8, inner, ':') == null) {
        return try parseContainerRangeFeature(allocator, inner);
    }

    return parseContainerColonFeature(inner);
}

fn parseContainerColonFeature(inner: []const u8) ContainerFeature {
    const colon = std.mem.indexOfScalar(u8, inner, ':') orelse return .unknown;
    const name = trimCss(inner[0..colon]);
    const val = trimCss(inner[colon + 1 ..]);
    if (name.len == 0 or val.len == 0) return .unknown;

    if (std.ascii.eqlIgnoreCase(name, "min-width")) {
        const px = parseMediaPx(val) orelse return .unknown;
        return .{ .min_width = px };
    }
    if (std.ascii.eqlIgnoreCase(name, "max-width")) {
        const px = parseMediaPx(val) orelse return .unknown;
        return .{ .max_width = px };
    }
    if (std.ascii.eqlIgnoreCase(name, "width")) {
        const px = parseMediaPx(val) orelse return .unknown;
        return .{ .range = .{ .axis = .width, .op = .eq, .value = px } };
    }
    if (std.ascii.eqlIgnoreCase(name, "min-height")) {
        const px = parseMediaPx(val) orelse return .unknown;
        return .{ .min_height = px };
    }
    if (std.ascii.eqlIgnoreCase(name, "max-height")) {
        const px = parseMediaPx(val) orelse return .unknown;
        return .{ .max_height = px };
    }
    if (std.ascii.eqlIgnoreCase(name, "height")) {
        const px = parseMediaPx(val) orelse return .unknown;
        return .{ .range = .{ .axis = .height, .op = .eq, .value = px } };
    }
    if (std.ascii.eqlIgnoreCase(name, "min-inline-size")) {
        const px = parseMediaPx(val) orelse return .unknown;
        return .{ .min_inline_size = px };
    }
    if (std.ascii.eqlIgnoreCase(name, "max-inline-size")) {
        const px = parseMediaPx(val) orelse return .unknown;
        return .{ .max_inline_size = px };
    }
    if (std.ascii.eqlIgnoreCase(name, "inline-size")) {
        const px = parseMediaPx(val) orelse return .unknown;
        return .{ .range = .{ .axis = .inline_size, .op = .eq, .value = px } };
    }
    if (std.ascii.eqlIgnoreCase(name, "min-block-size")) {
        const px = parseMediaPx(val) orelse return .unknown;
        return .{ .min_block_size = px };
    }
    if (std.ascii.eqlIgnoreCase(name, "max-block-size")) {
        const px = parseMediaPx(val) orelse return .unknown;
        return .{ .max_block_size = px };
    }
    if (std.ascii.eqlIgnoreCase(name, "block-size")) {
        const px = parseMediaPx(val) orelse return .unknown;
        return .{ .range = .{ .axis = .block_size, .op = .eq, .value = px } };
    }
    if (std.ascii.eqlIgnoreCase(name, "orientation")) {
        if (std.ascii.eqlIgnoreCase(val, "portrait")) return .{ .orientation = .portrait };
        if (std.ascii.eqlIgnoreCase(val, "landscape")) return .{ .orientation = .landscape };
        return .unknown;
    }
    if (std.ascii.eqlIgnoreCase(name, "aspect-ratio")) {
        const ratio = parseMediaRatio(val) orelse return .unknown;
        return .{ .range = .{ .axis = .aspect_ratio, .op = .eq, .value = ratio } };
    }
    if (std.ascii.eqlIgnoreCase(name, "min-aspect-ratio")) {
        const ratio = parseMediaRatio(val) orelse return .unknown;
        return .{ .range = .{ .axis = .aspect_ratio, .op = .gte, .value = ratio } };
    }
    if (std.ascii.eqlIgnoreCase(name, "max-aspect-ratio")) {
        const ratio = parseMediaRatio(val) orelse return .unknown;
        return .{ .range = .{ .axis = .aspect_ratio, .op = .lte, .value = ratio } };
    }
    return .unknown;
}

fn parseContainerAxis(name: []const u8) ?ContainerAxis {
    if (std.ascii.eqlIgnoreCase(name, "width")) return .width;
    if (std.ascii.eqlIgnoreCase(name, "height")) return .height;
    if (std.ascii.eqlIgnoreCase(name, "inline-size")) return .inline_size;
    if (std.ascii.eqlIgnoreCase(name, "block-size")) return .block_size;
    if (std.ascii.eqlIgnoreCase(name, "aspect-ratio")) return .aspect_ratio;
    return null;
}

fn parseContainerAxisValue(axis: ContainerAxis, raw: []const u8) ?f32 {
    return switch (axis) {
        .width, .height, .inline_size, .block_size => parseMediaPx(raw),
        .aspect_ratio => parseMediaRatio(raw),
    };
}

fn parseContainerRangeFeature(allocator: std.mem.Allocator, inner: []const u8) std.mem.Allocator.Error!ContainerFeature {
    const first_op = findNextRangeOp(inner, 0) orelse {
        if (std.ascii.eqlIgnoreCase(inner, "width")) return .{ .range = .{ .axis = .width, .op = .gt, .value = 0.0 } };
        if (std.ascii.eqlIgnoreCase(inner, "height")) return .{ .range = .{ .axis = .height, .op = .gt, .value = 0.0 } };
        if (std.ascii.eqlIgnoreCase(inner, "inline-size")) return .{ .range = .{ .axis = .inline_size, .op = .gt, .value = 0.0 } };
        if (std.ascii.eqlIgnoreCase(inner, "block-size")) return .{ .range = .{ .axis = .block_size, .op = .gt, .value = 0.0 } };
        if (std.ascii.eqlIgnoreCase(inner, "aspect-ratio")) return .{ .range = .{ .axis = .aspect_ratio, .op = .gt, .value = 0.0 } };
        return .unknown;
    };
    const lhs = trimCss(inner[0..first_op.start]);
    const after_first = inner[first_op.end..];

    if (findNextRangeOp(after_first, 0)) |second_op_rel| {
        if (findNextRangeOp(after_first, second_op_rel.end) != null) return .unknown;
        const mid = trimCss(after_first[0..second_op_rel.start]);
        const rhs = trimCss(after_first[second_op_rel.end..]);

        const both_lt = (first_op.op == .lt or first_op.op == .lte) and
            (second_op_rel.op == .lt or second_op_rel.op == .lte);
        const both_gt = (first_op.op == .gt or first_op.op == .gte) and
            (second_op_rel.op == .gt or second_op_rel.op == .gte);
        if (!both_lt and !both_gt) return .unknown;

        const axis = parseContainerAxis(mid) orelse return .unknown;
        const v1 = parseContainerAxisValue(axis, lhs) orelse return .unknown;
        const v2 = parseContainerAxisValue(axis, rhs) orelse return .unknown;

        const pair = try allocator.alloc(ContainerFeature, 2);
        pair[0] = .{ .range = .{ .axis = axis, .op = first_op.op.flip(), .value = v1 } };
        pair[1] = .{ .range = .{ .axis = axis, .op = second_op_rel.op, .value = v2 } };
        return .{ .group_and = pair };
    }

    const rhs = trimCss(after_first);
    if (parseContainerAxis(lhs)) |axis| {
        const val = parseContainerAxisValue(axis, rhs) orelse return .unknown;
        return .{ .range = .{ .axis = axis, .op = first_op.op, .value = val } };
    }
    if (parseContainerAxis(rhs)) |axis| {
        const val = parseContainerAxisValue(axis, lhs) orelse return .unknown;
        return .{ .range = .{ .axis = axis, .op = first_op.op.flip(), .value = val } };
    }
    return .unknown;
}

fn parseScopePrelude(aa: std.mem.Allocator, raw: []const u8, max_sels: usize) ParseError!?ScopeRule {
    var rest = stripCommentsInline(trimCss(raw));
    if (rest.len == 0) {
        return .{ .root_selectors = &.{}, .limit_selectors = &.{} };
    }

    var root_sels: []const []const u8 = &.{};
    var limit_sels: []const []const u8 = &.{};

    if (rest[0] == '(') {
        const close = findBalancedParen(rest, 0) orelse return null;
        const inner = trimCss(rest[1..close]);
        if (inner.len > 0) {
            root_sels = try splitSelectorList(aa, inner, max_sels);
        }
        rest = stripCommentsInline(trimCss(rest[close + 1 ..]));
    }

    if (rest.len > 0) {
        if (!startsWithWordIgnoreCase(rest, "to")) return null;
        rest = stripCommentsInline(trimCss(rest[2..]));
        if (rest.len == 0 or rest[0] != '(') return null;
        const close = findBalancedParen(rest, 0) orelse return null;
        const inner = trimCss(rest[1..close]);
        if (inner.len > 0) {
            limit_sels = try splitSelectorList(aa, inner, max_sels);
        }
        const trailing = stripCommentsInline(trimCss(rest[close + 1 ..]));
        if (trailing.len != 0) return null;
    }

    return .{
        .root_selectors = root_sels,
        .limit_selectors = limit_sels,
    };
}

fn parseMediaPx(raw: []const u8) ?f32 {
    const s = trimCss(raw);
    if (s.len == 0) return null;
    if (std.ascii.endsWithIgnoreCase(s, "px")) {
        const v = std.fmt.parseFloat(f32, trimCss(s[0 .. s.len - 2])) catch return null;
        return if (std.math.isFinite(v)) v else null;
    }
    if (std.ascii.endsWithIgnoreCase(s, "rem")) {
        const v = std.fmt.parseFloat(f32, trimCss(s[0 .. s.len - 3])) catch return null;
        const px = v * 16.0;
        return if (std.math.isFinite(px)) px else null;
    }
    if (std.ascii.endsWithIgnoreCase(s, "em")) {
        const v = std.fmt.parseFloat(f32, trimCss(s[0 .. s.len - 2])) catch return null;
        const px = v * 16.0;
        return if (std.math.isFinite(px)) px else null;
    }
    if (std.ascii.endsWithIgnoreCase(s, "pt")) {
        const v = std.fmt.parseFloat(f32, trimCss(s[0 .. s.len - 2])) catch return null;
        const px = v * (96.0 / 72.0);
        return if (std.math.isFinite(px)) px else null;
    }
    if (std.ascii.endsWithIgnoreCase(s, "pc")) {
        const v = std.fmt.parseFloat(f32, trimCss(s[0 .. s.len - 2])) catch return null;
        const px = v * 16.0;
        return if (std.math.isFinite(px)) px else null;
    }
    if (std.ascii.endsWithIgnoreCase(s, "in")) {
        const v = std.fmt.parseFloat(f32, trimCss(s[0 .. s.len - 2])) catch return null;
        const px = v * 96.0;
        return if (std.math.isFinite(px)) px else null;
    }
    if (std.ascii.endsWithIgnoreCase(s, "cm")) {
        const v = std.fmt.parseFloat(f32, trimCss(s[0 .. s.len - 2])) catch return null;
        const px = v * (96.0 / 2.54);
        return if (std.math.isFinite(px)) px else null;
    }
    if (std.ascii.endsWithIgnoreCase(s, "mm")) {
        const v = std.fmt.parseFloat(f32, trimCss(s[0 .. s.len - 2])) catch return null;
        const px = v * (96.0 / 25.4);
        return if (std.math.isFinite(px)) px else null;
    }
    const v = std.fmt.parseFloat(f32, s) catch return null;
    if (v == 0.0) return 0.0;
    return null;
}

fn startsWithWordIgnoreCase(s: []const u8, word: []const u8) bool {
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

fn stripCommentsInline(s: []const u8) []const u8 {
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

const max_supports_depth: u8 = 16;

pub fn evalSupportsCondition(raw: []const u8) bool {
    return evalSupportsConditionDepth(raw, 0);
}

fn evalSupportsTerm(s: []const u8, pos: *usize, depth: u8) ?bool {
    pos.* = skipWsAndComments(s, pos.*);
    if (pos.* >= s.len) return null;

    if (s[pos.*] == '(') {
        const close = findBalancedParen(s, pos.*) orelse return null;
        const val = evalSupportsInParens(s[pos.* + 1 .. close], depth + 1);
        pos.* = close + 1;
        return val;
    }
    if (std.ascii.startsWithIgnoreCase(s[pos.*..], "selector(")) {
        const open_paren = pos.* + "selector".len;
        const close = findBalancedParen(s, open_paren) orelse return null;
        const inner = stripCommentsInline(trimCss(s[open_paren + 1 .. close]));
        pos.* = close + 1;
        return supportsSelector(inner);
    }
    return null;
}

fn evalSupportsConditionDepth(raw: []const u8, depth: u8) bool {
    if (depth >= max_supports_depth) return false;
    const s = stripCommentsInline(trimCss(raw));
    if (s.len == 0) return false;

    if (startsWithWordIgnoreCase(s, "not")) {
        var pos: usize = 3;
        const term = evalSupportsTerm(s, &pos, depth) orelse return false;
        if (stripCommentsInline(trimCss(s[pos..])).len != 0) return false;
        return !term;
    }

    var pos: usize = 0;
    var acc = evalSupportsTerm(s, &pos, depth) orelse return false;

    var op_mode: enum { none, op_and, op_or } = .none;
    while (true) {
        pos = skipWsAndComments(s, pos);
        if (pos >= s.len) break;

        if (startsWithWordIgnoreCase(s[pos..], "and")) {
            if (op_mode == .op_or) return false;
            op_mode = .op_and;
            pos += 3;
        } else if (startsWithWordIgnoreCase(s[pos..], "or")) {
            if (op_mode == .op_and) return false;
            op_mode = .op_or;
            pos += 2;
        } else {
            return false;
        }

        const rhs = evalSupportsTerm(s, &pos, depth) orelse return false;

        acc = switch (op_mode) {
            .op_and => acc and rhs,
            .op_or => acc or rhs,
            .none => unreachable,
        };
    }

    return acc;
}

fn evalSupportsInParens(raw: []const u8, depth: u8) bool {
    if (depth >= max_supports_depth) return false;
    const inner = stripCommentsInline(trimCss(raw));
    if (inner.len == 0) return false;

    if (inner[0] == '(' or startsWithWordIgnoreCase(inner, "not") or std.ascii.startsWithIgnoreCase(inner, "selector(")) {
        return evalSupportsConditionDepth(inner, depth + 1);
    }

    const colon = findTopLevelColon(inner) orelse return false;
    const prop = stripCommentsInline(trimCss(inner[0..colon]));
    var val = stripCommentsInline(trimCss(inner[colon + 1 ..]));
    if (prop.len == 0 or val.len == 0) return false;
    if (stripImportant(val)) |stripped| {
        val = stripped;
    }
    if (val.len == 0) return false;
    return supportsDeclaration(prop, val);
}

fn supportsSelector(raw: []const u8) bool {
    if (raw.len == 0) return false;
    var buf: [8192]u8 = undefined;
    var fba = std.heap.FixedBufferAllocator.init(&buf);
    _ = selector.parseSelector(fba.allocator(), raw, 4) catch return false;
    return true;
}

fn supportsDeclaration(prop: []const u8, val: []const u8) bool {
    if (!isValidPropertyName(prop)) return false;
    if (!hasBalancedDelimiters(val)) return false;

    if (std.mem.startsWith(u8, prop, "--")) {
        return prop.len > 2 and val.len > 0;
    }

    if (std.ascii.eqlIgnoreCase(prop, "container-type")) {
        return isCssWideKeyword(val) or isVarRef(val) or values.parseContainerType(val) != null;
    }
    if (std.ascii.eqlIgnoreCase(prop, "container-name")) {
        return isCssWideKeyword(val) or isVarRef(val) or values.isValidContainerName(val);
    }
    if (std.ascii.eqlIgnoreCase(prop, "container")) {
        if (isCssWideKeyword(val) or isVarRef(val)) return true;
        if (std.mem.indexOfScalar(u8, val, '/')) |slash| {
            const left = trimCss(val[0..slash]);
            const right = trimCss(val[slash + 1 ..]);
            if (left.len == 0 or right.len == 0 or std.mem.indexOfScalar(u8, right, '/') != null) return false;
            return values.isValidContainerName(left) and values.parseContainerType(right) != null;
        }
        return values.isValidContainerName(val);
    }
    if (std.ascii.eqlIgnoreCase(prop, "display")) {
        return isCssWideKeyword(val) or isVarRef(val) or matchesAnyIgnoreCase(val, &.{
            "block",      "inline",      "inline-block", "flex",      "inline-flex",
            "grid",       "inline-grid", "none",         "table",     "table-row",
            "table-cell", "list-item",   "contents",     "flow-root",
        });
    }
    if (std.ascii.eqlIgnoreCase(prop, "position")) {
        return isCssWideKeyword(val) or isVarRef(val) or matchesAnyIgnoreCase(val, &.{
            "static", "relative", "absolute", "fixed", "sticky",
        });
    }
    if (std.ascii.eqlIgnoreCase(prop, "box-sizing")) {
        return isCssWideKeyword(val) or isVarRef(val) or matchesAnyIgnoreCase(val, &.{
            "content-box", "border-box",
        });
    }
    if (matchesAnyIgnoreCase(prop, &.{ "overflow", "overflow-x", "overflow-y" })) {
        return isCssWideKeyword(val) or isVarRef(val) or matchesAnyIgnoreCase(val, &.{
            "visible", "hidden", "scroll", "auto", "clip",
        });
    }
    if (std.ascii.eqlIgnoreCase(prop, "visibility")) {
        return isCssWideKeyword(val) or isVarRef(val) or matchesAnyIgnoreCase(val, &.{
            "visible", "hidden", "collapse",
        });
    }
    if (std.ascii.eqlIgnoreCase(prop, "flex-direction")) {
        return isCssWideKeyword(val) or isVarRef(val) or matchesAnyIgnoreCase(val, &.{
            "row", "row-reverse", "column", "column-reverse",
        });
    }
    if (std.ascii.eqlIgnoreCase(prop, "flex-wrap")) {
        return isCssWideKeyword(val) or isVarRef(val) or matchesAnyIgnoreCase(val, &.{
            "nowrap", "wrap", "wrap-reverse",
        });
    }
    if (matchesAnyIgnoreCase(prop, &.{
        "justify-content", "align-items",  "align-content", "align-self",
        "justify-items",   "justify-self", "place-items",   "place-content",
    })) {
        return isCssWideKeyword(val) or isVarRef(val) or matchesAnyIgnoreCase(val, &.{
            "flex-start",    "flex-end",     "start",        "end",     "center",
            "space-between", "space-around", "space-evenly", "stretch", "baseline",
            "normal",        "auto",
        });
    }
    if (std.ascii.eqlIgnoreCase(prop, "text-align")) {
        return isCssWideKeyword(val) or isVarRef(val) or matchesAnyIgnoreCase(val, &.{
            "left", "right", "center", "justify", "start", "end",
        });
    }
    if (std.ascii.eqlIgnoreCase(prop, "font-style")) {
        return isCssWideKeyword(val) or isVarRef(val) or matchesAnyIgnoreCase(val, &.{
            "normal", "italic", "oblique",
        });
    }
    if (std.ascii.eqlIgnoreCase(prop, "font-weight")) {
        if (isCssWideKeyword(val) or isVarRef(val)) return true;
        if (matchesAnyIgnoreCase(val, &.{ "normal", "bold", "bolder", "lighter" })) return true;
        const n = std.fmt.parseFloat(f32, val) catch return false;
        return std.math.isFinite(n) and n >= 1.0 and n <= 1000.0;
    }
    if (matchesAnyIgnoreCase(prop, &.{
        "color",             "background-color",   "border-color",
        "border-top-color",  "border-right-color", "border-bottom-color",
        "border-left-color", "outline-color",
    })) {
        return isCssWideKeyword(val) or isVarRef(val) or values.parseColor(val) != null;
    }
    if (matchesAnyIgnoreCase(prop, &.{
        "width",          "height",       "min-width",      "max-width",
        "min-height",     "max-height",   "margin-top",     "margin-right",
        "margin-bottom",  "margin-left",  "padding-top",    "padding-right",
        "padding-bottom", "padding-left", "top",            "right",
        "bottom",         "left",         "font-size",      "row-gap",
        "column-gap",     "flex-basis",   "letter-spacing", "word-spacing",
        "text-indent",
    })) {
        return isCssWideKeyword(val) or isVarRef(val) or
            matchesAnyIgnoreCase(val, &.{ "auto", "none", "normal", "min-content", "max-content", "fit-content" }) or
            values.parseLength(val) != null;
    }
    if (matchesAnyIgnoreCase(prop, &.{ "margin", "padding", "gap", "border-radius", "border-width", "inset" })) {
        return isCssWideKeyword(val) or isVarRef(val) or isMultiLengthValue(val);
    }
    if (matchesAnyIgnoreCase(prop, &.{ "opacity", "z-index", "flex-grow", "flex-shrink", "order", "line-height" })) {
        if (isCssWideKeyword(val) or isVarRef(val)) return true;
        if (matchesAnyIgnoreCase(val, &.{ "auto", "normal" })) return true;
        if (values.parseLength(val) != null) return true;
        const n = std.fmt.parseFloat(f32, val) catch return false;
        return std.math.isFinite(n);
    }
    if (matchesAnyIgnoreCase(prop, &.{
        "grid-template-columns",     "grid-template-rows",   "grid-column",               "grid-row",
        "grid-area",                 "grid-auto-flow",       "grid-auto-columns",         "grid-auto-rows",
        "background",                "background-image",     "background-size",           "background-position",
        "background-repeat",         "border",               "border-top",                "border-right",
        "border-bottom",             "border-left",          "border-style",              "font",
        "font-family",               "text-decoration",      "text-transform",            "white-space",
        "word-break",                "overflow-wrap",        "box-shadow",                "transform",
        "transition",                "transition-property",  "transition-duration",       "transition-timing-function",
        "transition-delay",          "animation",            "animation-name",            "animation-duration",
        "animation-timing-function", "animation-delay",      "animation-iteration-count", "animation-direction",
        "animation-fill-mode",       "animation-play-state", "cursor",                    "pointer-events",
        "user-select",               "content",              "float",                     "clear",
        "vertical-align",            "aspect-ratio",         "flex",                      "flex-flow",
        "object-fit",                "outline",              "list-style",                "list-style-type",
    })) {
        return true;
    }
    return false;
}

fn isCssWideKeyword(val: []const u8) bool {
    return matchesAnyIgnoreCase(val, &.{ "inherit", "initial", "unset", "revert" });
}

fn isVarRef(val: []const u8) bool {
    return std.ascii.startsWithIgnoreCase(val, "var(") and val[val.len - 1] == ')';
}

fn matchesAnyIgnoreCase(val: []const u8, choices: []const []const u8) bool {
    for (choices) |c| {
        if (std.ascii.eqlIgnoreCase(val, c)) return true;
    }
    return false;
}

fn isMultiLengthValue(val: []const u8) bool {
    var i: usize = 0;
    var count: usize = 0;
    while (i < val.len) {
        while (i < val.len and isWhitespace(val[i])) : (i += 1) {}
        if (i >= val.len) break;
        const start = i;
        var pdepth: usize = 0;
        while (i < val.len) : (i += 1) {
            const c = val[i];
            if (c == '(') {
                pdepth += 1;
            } else if (c == ')' and pdepth > 0) {
                pdepth -= 1;
            } else if (isWhitespace(c) and pdepth == 0) {
                break;
            }
        }
        const tok_slice = val[start..i];
        if (!std.ascii.eqlIgnoreCase(tok_slice, "auto") and values.parseLength(tok_slice) == null) {
            return false;
        }
        count += 1;
        if (count > 4) return false;
    }
    return count > 0;
}

fn hasBalancedDelimiters(s: []const u8) bool {
    var pdepth: usize = 0;
    var bdepth: usize = 0;
    var quote: u8 = 0;
    var i: usize = 0;
    while (i < s.len) : (i += 1) {
        const c = s[i];
        if (quote != 0) {
            if (c == '\\' and i + 1 < s.len) {
                i += 1;
            } else if (c == quote) {
                quote = 0;
            }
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

fn findBalancedParen(s: []const u8, open_idx: usize) ?usize {
    if (open_idx >= s.len or s[open_idx] != '(') return null;
    var depth: usize = 0;
    var quote: u8 = 0;
    var i = open_idx;
    while (i < s.len) : (i += 1) {
        const c = s[i];
        if (quote != 0) {
            if (c == '\\' and i + 1 < s.len) {
                i += 1;
            } else if (c == quote) {
                quote = 0;
            }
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

fn findTopLevelColon(s: []const u8) ?usize {
    var pdepth: usize = 0;
    var bdepth: usize = 0;
    var quote: u8 = 0;
    var i: usize = 0;
    while (i < s.len) : (i += 1) {
        const c = s[i];
        if (quote != 0) {
            if (c == '\\' and i + 1 < s.len) {
                i += 1;
            } else if (c == quote) {
                quote = 0;
            }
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

fn skipWsAndComments(s: []const u8, start: usize) usize {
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
