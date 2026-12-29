const std = @import("std");
const source_text = @import("../source_text.zig");
const tokenizer = @import("../tokenizer.zig");
const length_value = @import("../length_value.zig");
const color_mod = @import("../color.zig");

const isWhitespace = tokenizer.isWhitespace;
const matchesAnyIgnoreCase = source_text.matchesAnyIgnoreCase;
const parseLength = length_value.parseLength;

pub const PropertyDecl = struct {
    property: []const u8,
    value: []const u8,
    /// A second component, written after a space.
    second: ?[]const u8 = null,

    /// The whole value, which is a copy unless there is only one component.
    pub fn text(self: PropertyDecl, allocator: std.mem.Allocator) std.mem.Allocator.Error![]const u8 {
        const second = self.second orelse return self.value;
        return std.mem.concat(allocator, u8, &.{ self.value, " ", second });
    }
};

/// How the computed value of a longhand is written.
pub const Kind = enum {
    /// As authored, with single spaces.
    text,
    /// The same in lower case.
    keyword,
    number,
    /// An integer, or a keyword such as `auto`.
    integer,
    opacity,
    length,
    /// `thin`, `medium`, `thick` or a length in whole pixels.
    line_width,
    line_height,
    /// One or two lengths, the second only when it differs.
    length_pair,
    /// Always two lengths.
    color,
    /// A colour, or something else as authored.
    paint,
    alignment,
    shadow,
    /// `translate`, `rotate` and `scale`.
    individual_transform,
    decoration_line,
    /// `none`, a URL or a gradient, or a list of them.
    image,
    background_keyword,
    background_position,
    background_size,
    background_repeat,
    font_family,
};

/// How a shorthand is written from its longhands.
pub const Join = enum {
    /// Not written.
    none,
    /// Four sides, without the ones that repeat.
    box,
    /// Two values, one when they are equal.
    pair,
    list,
    /// Like `list` with ` / ` in between and without what `auto` implies.
    lines,
    /// Every side in turn, when all are the same.
    border,
    /// Colour, style and width.
    outline,
    /// The horizontal radii as `box`, and after a slash the vertical ones when they differ.
    radii,
    /// Only what is not initial.
    decoration,
    /// The name, and after a slash the type unless it is `normal`.
    container,
    background,
    font,
};

/// What the engine knows about one property.
pub const Property = struct {
    name: []const u8,
    kind: Kind = .text,
    /// The longhands that a shorthand sets.
    longhands: []const []const u8 = &.{},
    join: Join = .none,
    /// Whether `@supports (name: value)` holds. Null: `@supports` rejects the property.
    supports: ?*const fn (val: []const u8) bool = null,
    /// Splits a shorthand value into longhands. A null result leaves the declaration as it is.
    expand: ?*const fn (allocator: std.mem.Allocator, value: []const u8) std.mem.Allocator.Error!?[]PropertyDecl = null,
    inherited: bool = false,
    initial: ?[]const u8 = null,
};

pub fn anyValue(_: []const u8) bool {
    return true;
}

/// Accepts the listed keywords, a CSS-wide keyword or `var()`.
pub fn keywords(comptime choices: []const []const u8) *const fn ([]const u8) bool {
    return &struct {
        fn supports(val: []const u8) bool {
            return isCssWideKeyword(val) or isVarRef(val) or matchesAnyIgnoreCase(val, choices);
        }
    }.supports;
}

/// Accepts the listed keywords and what `other` accepts.
pub fn keywordOr(comptime choices: []const []const u8, comptime other: *const fn ([]const u8) bool) *const fn ([]const u8) bool {
    return &struct {
        fn supports(val: []const u8) bool {
            return matchesAnyIgnoreCase(val, choices) or other(val);
        }
    }.supports;
}

pub fn colorValue(val: []const u8) bool {
    return isCssWideKeyword(val) or isVarRef(val) or color_mod.parseColor(val) != null;
}

pub fn lengthValue(val: []const u8) bool {
    return isCssWideKeyword(val) or isVarRef(val) or
        matchesAnyIgnoreCase(val, &.{ "auto", "none", "normal", "min-content", "max-content", "fit-content" }) or
        parseLength(val) != null;
}

pub fn lengthsValue(val: []const u8) bool {
    return isCssWideKeyword(val) or isVarRef(val) or isMultiLengthValue(val);
}

pub fn numberValue(val: []const u8) bool {
    if (isCssWideKeyword(val) or isVarRef(val)) return true;
    if (matchesAnyIgnoreCase(val, &.{ "auto", "normal" })) return true;
    if (parseLength(val) != null) return true;
    const n = std.fmt.parseFloat(f32, val) catch return false;
    return std.math.isFinite(n);
}

pub fn isCssWideKeyword(val: []const u8) bool {
    return matchesAnyIgnoreCase(val, &.{ "inherit", "initial", "unset", "revert", "revert-layer" });
}

pub fn isVarRef(val: []const u8) bool {
    return std.ascii.startsWithIgnoreCase(val, "var(") and val[val.len - 1] == ')';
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
        if (!std.ascii.eqlIgnoreCase(tok_slice, "auto") and parseLength(tok_slice) == null) {
            return false;
        }
        count += 1;
        if (count > 4) return false;
    }
    return count > 0;
}

pub fn splitValueTokens(allocator: std.mem.Allocator, raw: []const u8) std.mem.Allocator.Error![][]const u8 {
    var tokens: std.ArrayList([]const u8) = .empty;
    errdefer tokens.deinit(allocator);

    var i: usize = 0;
    while (i < raw.len) {
        while (i < raw.len and isWhitespace(raw[i])) : (i += 1) {}
        if (i >= raw.len) break;
        const start = i;
        var paren_depth: usize = 0;
        var quote: u8 = 0;
        while (i < raw.len) {
            const c = raw[i];
            if (quote != 0) {
                if (c == '\\' and i + 1 < raw.len) {
                    i += 2;
                    continue;
                }
                if (c == quote) quote = 0;
                i += 1;
                continue;
            }
            if (c == '"' or c == '\'') {
                quote = c;
                i += 1;
                continue;
            }
            if (c == '(') {
                paren_depth += 1;
                i += 1;
                continue;
            }
            if (c == ')' and paren_depth > 0) {
                paren_depth -= 1;
                i += 1;
                continue;
            }
            if (isWhitespace(c) and paren_depth == 0) break;
            i += 1;
        }
        if (i > start) try tokens.append(allocator, raw[start..i]);
    }
    return tokens.toOwnedSlice(allocator);
}

/// Sets `longhands` to `values`, which has the same length.
pub fn assign(allocator: std.mem.Allocator, longhands: []const []const u8, values: []const []const u8) std.mem.Allocator.Error!?[]PropertyDecl {
    const out = try allocator.alloc(PropertyDecl, longhands.len);
    for (out, longhands, values) |*o, name, value| o.* = .{ .property = name, .value = value };
    return out;
}

/// The expansion of a shorthand with one value for each of its two longhands, or one for both.
pub fn expandPair(comptime longhands: [2][]const u8) *const fn (std.mem.Allocator, []const u8) std.mem.Allocator.Error!?[]PropertyDecl {
    return &struct {
        fn expand(allocator: std.mem.Allocator, value: []const u8) std.mem.Allocator.Error!?[]PropertyDecl {
            const toks = try splitValueTokens(allocator, value);
            defer allocator.free(toks);
            if (toks.len == 0 or toks.len > 2) return null;
            return assign(allocator, &longhands, &.{ toks[0], toks[toks.len - 1] });
        }
    }.expand;
}

/// The expansion of a shorthand with values for the top, right, bottom and left.
pub fn expandSides(comptime longhands: [4][]const u8) *const fn (std.mem.Allocator, []const u8) std.mem.Allocator.Error!?[]PropertyDecl {
    return &struct {
        fn expand(allocator: std.mem.Allocator, value: []const u8) std.mem.Allocator.Error!?[]PropertyDecl {
            return expandBox4(allocator, value, longhands[0], longhands[1], longhands[2], longhands[3]);
        }
    }.expand;
}

pub fn expandBox4(
    allocator: std.mem.Allocator,
    value: []const u8,
    p0: []const u8,
    p1: []const u8,
    p2: []const u8,
    p3: []const u8,
) std.mem.Allocator.Error!?[]PropertyDecl {
    const toks = try splitValueTokens(allocator, value);
    defer allocator.free(toks);
    if (toks.len == 0 or toks.len > 4) return null;

    const v0 = toks[0];
    const v1 = if (toks.len >= 2) toks[1] else v0;
    const v2 = if (toks.len >= 3) toks[2] else v0;
    const v3 = if (toks.len == 4) toks[3] else v1;

    const out = try allocator.alloc(PropertyDecl, 4);
    out[0] = .{ .property = p0, .value = v0 };
    out[1] = .{ .property = p1, .value = v1 };
    out[2] = .{ .property = p2, .value = v2 };
    out[3] = .{ .property = p3, .value = v3 };
    return out;
}
