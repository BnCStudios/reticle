//! ASCII-only lexical atoms for the bounded VM RegExp compiler. Brackets,
//! escapes and consuming atom quantifiers must be owned before the matcher
//! sees any grouping or alternation. This file never visits the subject.
const std = @import("std");
const assertions = @import("regexp_ascii_assertion.zig");

pub const max_bytes = 255;
pub const max_masks = max_bytes / 2; // '[' ... ']' or backslash + letter.
pub const max_depth = 32;
pub const max_captures = max_bytes / 2;

pub const Error = error{ InvalidPattern, UnsupportedPattern, PatternLimit, NestingLimit };
pub const Mask = u128;
const MaskId = u8;

pub const Repeat = struct {
    min: u8 = 1,
    max: ?u8 = 1, // null means no upper bound; only consuming atoms reach this type.
    greedy: bool = true,
};
pub const Atom = union(enum) { literal: u8, dot, class: MaskId };
pub const Term = struct { atom: Atom, repeat: Repeat };
pub const Token = union(enum) {
    choice,
    open,
    close: ?u8,
    term: Term,
    assertion: assertions.Kind,
};

pub const Pattern = struct {
    tokens: [max_bytes]Token = undefined,
    masks: [max_masks]Mask = undefined,
    len: usize = 0,
    mask_len: usize = 0,
    capture_count: usize = 0,

    fn emit(self: *Pattern, tok: Token) Error!void {
        if (self.len == self.tokens.len) return error.PatternLimit;
        self.tokens[self.len] = tok;
        self.len += 1;
    }

    fn addMask(self: *Pattern, mask: Mask) Error!MaskId {
        if (self.mask_len == self.masks.len) return error.PatternLimit;
        const id: MaskId = @intCast(self.mask_len);
        self.masks[self.mask_len] = mask;
        self.mask_len += 1;
        return id;
    }
};

fn one(c: u8) Mask {
    return @as(Mask, 1) << @as(u7, @intCast(c));
}

fn range(lo: u8, hi: u8) Mask {
    return ((one(hi) - 1) | one(hi)) & ~(one(lo) - 1);
}

const digit_set = range('0', '9');
const upper = range('A', 'Z');
const lower = range('a', 'z');
const word_set = upper | lower | digit_set | one('_');
const space_set = range('\t', '\r') | one(' ');

fn fold(mask: Mask, ignore_case: bool) Mask {
    if (!ignore_case) return mask;
    return mask | ((mask & upper) << 32) | ((mask & lower) >> 32);
}

pub fn accepts(mask: Mask, byte: u8) bool {
    return mask & one(byte) != 0; // The matcher first validates the entire subject as ASCII.
}

pub fn consumes(value: Atom, masks: []const Mask, byte: ?u8) bool {
    const c = byte orelse return false;
    return switch (value) {
        .literal => |literal| c == literal,
        .dot => dotMatches(c),
        .class => |index| accepts(masks[index], c),
    };
}

pub fn dotMatches(byte: u8) bool {
    return byte != '\n' and byte != '\r'; // Other LineTerminators are outside this subject domain.
}

const Part = union(enum) {
    scalar: u8,
    set: Mask,

    fn mask(part: Part) Mask {
        return switch (part) {
            .scalar => |c| one(c),
            .set => |bits| bits,
        };
    }
};

fn hexDigit(c: u8) ?u8 {
    return switch (c) {
        '0'...'9' => c - '0',
        'a'...'f' => c - 'a' + 10,
        'A'...'F' => c - 'A' + 10,
        else => null,
    };
}

fn asciiEscape(raw: []const u8, at: *usize, count: usize) Error!u8 {
    var value: u16 = 0;
    for (0..count) |_| {
        if (at.* == raw.len) return error.UnsupportedPattern;
        value = value * 16 + (hexDigit(raw[at.*]) orelse return error.UnsupportedPattern);
        at.* += 1;
    }
    return if (value <= 127) @as(u8, @intCast(value)) else error.UnsupportedPattern;
}

fn escape(raw: []const u8, at: *usize, in_class: bool) Error!Part {
    if (at.* == raw.len) return error.InvalidPattern;
    const ch = raw[at.*];
    at.* += 1;
    return switch (ch) {
        'd' => .{ .set = digit_set },
        'D' => .{ .set = ~digit_set },
        'w' => .{ .set = word_set },
        'W' => .{ .set = ~word_set },
        's' => .{ .set = space_set },
        'S' => .{ .set = ~space_set },
        'n' => .{ .scalar = '\n' },
        'r' => .{ .scalar = '\r' },
        't' => .{ .scalar = '\t' },
        'f' => .{ .scalar = 0x0c },
        'v' => .{ .scalar = 0x0b },
        'b' => if (in_class) .{ .scalar = 0x08 } else error.UnsupportedPattern,
        '0' => if (at.* < raw.len and std.ascii.isDigit(raw[at.*])) error.UnsupportedPattern else .{ .scalar = 0 },
        'x' => .{ .scalar = try asciiEscape(raw, at, 2) },
        'u' => .{ .scalar = try asciiEscape(raw, at, 4) },
        '^', '$', '\\', '.', '*', '+', '?', '(', ')', '[', ']', '{', '}', '|', '/' => .{ .scalar = ch },
        '-' => if (in_class) .{ .scalar = '-' } else error.UnsupportedPattern,
        else => error.UnsupportedPattern, // No backreference, legacy identity, property or control-name escape.
    };
}

fn classPart(raw: []const u8, at: *usize) Error!Part {
    if (at.* == raw.len) return error.InvalidPattern;
    const c = raw[at.*];
    at.* += 1;
    return if (c == '\\') escape(raw, at, true) else .{ .scalar = c };
}

fn bracket(raw: []const u8, at: *usize, ignore_case: bool) Error!Mask {
    const negated = at.* < raw.len and raw[at.*] == '^';
    if (negated) at.* += 1;
    var mask: Mask = 0;
    while (at.* < raw.len and raw[at.*] != ']') {
        const lo = try classPart(raw, at);
        if (at.* + 1 < raw.len and raw[at.*] == '-' and raw[at.* + 1] != ']') {
            at.* += 1;
            const hi = try classPart(raw, at);
            // Annex B permits some class-escape range endpoints as literal
            // hyphen unions. Keep those patterns unimplemented, not misparsed.
            if (lo != .scalar or hi != .scalar) return error.UnsupportedPattern;
            if (lo.scalar > hi.scalar) return error.InvalidPattern;
            mask |= range(lo.scalar, hi.scalar);
        } else mask |= lo.mask();
    }
    if (at.* == raw.len) return error.InvalidPattern;
    at.* += 1;
    const closed = fold(mask, ignore_case);
    return if (negated) ~closed else closed;
}

fn decimal(raw: []const u8, at: *usize) Error!u8 {
    if (at.* == raw.len or !std.ascii.isDigit(raw[at.*])) return error.UnsupportedPattern;
    var n: u16 = 0;
    while (at.* < raw.len and std.ascii.isDigit(raw[at.*])) : (at.* += 1) {
        n = n * 10 + (raw[at.*] - '0');
        if (n > max_bytes) return error.PatternLimit;
    }
    return @intCast(n);
}

fn atomRepeat(raw: []const u8, at: *usize) Error!Repeat {
    if (at.* == raw.len) return .{};
    var result: Repeat = .{};
    switch (raw[at.*]) {
        '?' => {
            at.* += 1;
            result.min = 0;
        },
        '{' => {
            at.* += 1;
            result.min = try decimal(raw, at);
            result.max = result.min;
            if (at.* < raw.len and raw[at.*] == ',') {
                at.* += 1;
                result.max = if (at.* < raw.len and raw[at.*] == '}') null else try decimal(raw, at);
            }
            if (at.* == raw.len or raw[at.*] != '}') return error.UnsupportedPattern;
            if (result.max) |max| if (result.min > max) return error.InvalidPattern;
            at.* += 1;
        },
        '*', '+' => {
            result.min = if (raw[at.*] == '*') 0 else 1;
            at.* += 1;
            result.max = null;
        },
        else => return result,
    }
    if (at.* < raw.len and raw[at.*] == '?') {
        result.greedy = false;
        at.* += 1;
    }
    return result;
}

pub fn scan(raw: []const u8, ignore_case: bool) Error!Pattern {
    if (raw.len > max_bytes) return error.PatternLimit;
    // Raw source controls/non-ASCII stay refused; ASCII escaped controls are
    // decoded below. No partial acceptance of a non-ASCII pattern.
    for (raw) |c| if (!std.ascii.isPrint(c)) return error.UnsupportedPattern;

    var out: Pattern = .{};
    var groups: [max_depth]?u8 = undefined;
    var depth: usize = 0;
    var at: usize = 0;
    while (at < raw.len) {
        const c = raw[at];
        at += 1;
        switch (c) {
            '(' => {
                if (depth == groups.len) return error.NestingLimit;
                if (at < raw.len and raw[at] == '?') {
                    // Ordinary noncapturing group. Assertions and modifiers
                    // must not accidentally enter this group path.
                    if (at + 1 == raw.len or raw[at + 1] != ':') return error.UnsupportedPattern;
                    at += 2;
                    groups[depth] = null;
                } else {
                    if (out.capture_count == max_captures) return error.PatternLimit;
                    groups[depth] = @as(u8, @intCast(out.capture_count));
                    out.capture_count += 1;
                }
                depth += 1;
                try out.emit(.open);
            },
            ')' => {
                if (depth == 0) return error.InvalidPattern;
                depth -= 1;
                try out.emit(.{ .close = groups[depth] });
            },
            '|' => try out.emit(.choice),
            '^' => try out.emit(.{ .assertion = .input_start }),
            '$' => try out.emit(.{ .assertion = .input_end }),
            else => {
                // In character classes these remain the existing escape
                // grammar; in particular [\b] means a backspace byte.
                if (c == '\\' and at < raw.len) {
                    const kind: ?assertions.Kind = switch (raw[at]) {
                        'b' => .word_boundary,
                        'B' => .nonword_boundary,
                        else => null,
                    };
                    if (kind) |assertion| {
                        at += 1;
                        try out.emit(.{ .assertion = assertion });
                        continue;
                    }
                }
                const atom: Atom = switch (c) {
                    '.' => .dot,
                    '[' => .{ .class = try out.addMask(try bracket(raw, &at, ignore_case)) },
                    '\\' => switch (try escape(raw, &at, false)) {
                        .scalar => |value| .{ .literal = value },
                        .set => |mask| .{ .class = try out.addMask(mask) },
                    },
                    '*', '+', '?', ']', '{', '}', '/' => return error.UnsupportedPattern,
                    else => .{ .literal = c },
                };
                try out.emit(.{ .term = .{ .atom = atom, .repeat = try atomRepeat(raw, &at) } });
            },
        }
    }
    if (depth != 0) return error.InvalidPattern;
    return out;
}
