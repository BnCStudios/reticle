//! ECMA-262 §12.9.5 RegExp literal boundary only. The expression parser
//! supplies its lexical goal and a slash offset in the original bounded
//! source. This file does not create a RegExp object or run a matcher.
const std = @import("std");

pub const Goal = enum {
    input_element_div,
    input_element_reg_exp,
    input_element_reg_exp_or_template_tail,
    input_element_template_tail,
    input_element_hashbang_or_reg_exp,

    fn admitsRegExp(self: Goal) bool {
        return switch (self) {
            .input_element_reg_exp, .input_element_reg_exp_or_template_tail, .input_element_hashbang_or_reg_exp => true,
            .input_element_div, .input_element_template_tail => false,
        };
    }
};

pub const Span = struct { start: usize, end: usize };
pub const Literal = struct {
    token: Span,
    body: Span,
    flags: Span,
};

pub const Error = error{ InvalidSourceCharacter, UnterminatedRegExp, UnclassifiedFlagBoundary };

/// Import the shared IdentifierPartChar policy when one exists. The current
/// ASCII front end may explicitly decline Unicode flag-adjacent boundaries
/// rather than silently splitting an identifier from a RegExp token.
pub fn asciiIdentifierPart(scalar: u21) ?bool {
    if (scalar == 0x2028 or scalar == 0x2029) return false;
    if (scalar >= 128) return null;
    const c: u8 = @intCast(scalar);
    return std.ascii.isAlphanumeric(c) or c == '$' or c == '_';
}

const Character = struct { scalar: u21, width: usize };

fn sourceCharacter(source: []const u8, at: usize) Error!Character {
    if (at >= source.len) return error.InvalidSourceCharacter;
    const width = std.unicode.utf8ByteSequenceLength(source[at]) catch return error.InvalidSourceCharacter;
    if (width > source.len - at) return error.InvalidSourceCharacter;
    const scalar = std.unicode.utf8Decode(source[at..][0..width]) catch return error.InvalidSourceCharacter;
    return .{ .scalar = scalar, .width = width };
}

fn nonTerminator(source: []const u8, at: usize) Error!Character {
    if (at >= source.len) return error.UnterminatedRegExp;
    const c = try sourceCharacter(source, at);
    return switch (c.scalar) {
        '\n', '\r', 0x2028, 0x2029 => error.UnterminatedRegExp,
        else => c,
    };
}

/// Call only at a slash in the selected ECMAScript lexical goal. Return null
/// without consuming anything when division, template tails, or comments
/// own this input. Raw flags are identified, not validated; unknown/duplicate
/// flags and pattern grammar are a later, independent static-semantics stage.
/// Unicode classifier null means its boundary is outside the owner's scope.
pub fn scan(
    source: []const u8,
    at: usize,
    goal: Goal,
    comptime identifierPart: fn (u21) ?bool,
) Error!?Literal {
    if (!goal.admitsRegExp() or at >= source.len or source[at] != '/') return null;
    const body_begin = at + 1;
    if (body_begin == source.len) return error.UnterminatedRegExp;
    // These are tokens of the shared JS comment grammar, not empty or
    // star-first RegExp literals. Leave them entirely with that owner.
    if (source[body_begin] == '/' or source[body_begin] == '*') return null;
    var cursor = body_begin;
    var in_class = false;
    while (cursor < source.len) {
        const here = cursor;
        const c = try nonTerminator(source, cursor);
        cursor += c.width;
        switch (c.scalar) {
            '\\' => {
                const escaped = try nonTerminator(source, cursor);
                cursor += escaped.width;
            },
            '[' => in_class = true,
            ']' => in_class = false,
            '/' => if (!in_class) {
                const flags_begin = cursor;
                while (cursor < source.len) {
                    const flag = try sourceCharacter(source, cursor);
                    if (!(identifierPart(flag.scalar) orelse return error.UnclassifiedFlagBoundary)) break;
                    cursor += flag.width;
                }
                return .{
                    .token = .{ .start = at, .end = cursor },
                    .body = .{ .start = body_begin, .end = here },
                    .flags = .{ .start = flags_begin, .end = cursor },
                };
            },
            else => {},
        }
    }
    return error.UnterminatedRegExp;
}

test {
    _ = @import("regexp_literal_test.zig");
}
