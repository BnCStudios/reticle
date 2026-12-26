const std = @import("std");
const grammar = @import("grammar.zig");
const source_text = @import("../source_text.zig");

const Property = grammar.Property;

const parseLength = @import("../length_value.zig").parseLength;
const matchesAny = source_text.matchesAnyIgnoreCase;

const gaps = [2][]const u8{ "row-gap", "column-gap" };
const contents = [2][]const u8{ "align-content", "justify-content" };
const items = [2][]const u8{ "align-items", "justify-items" };
const selves = [2][]const u8{ "align-self", "justify-self" };

pub const properties = [_]Property{
    .{ .name = "justify-content", .supports = supports(&.{justify_content}), .kind = .alignment, .initial = "normal" },
    .{ .name = "align-items", .supports = supports(&.{align_items}), .kind = .alignment, .initial = "normal" },
    .{ .name = "align-content", .supports = supports(&.{align_content}), .kind = .alignment, .initial = "normal" },
    .{ .name = "align-self", .supports = supports(&.{align_self}), .kind = .alignment, .initial = "auto" },
    .{ .name = "justify-items", .supports = supports(&.{justify_items}), .kind = .alignment, .initial = "normal" },
    .{ .name = "justify-self", .supports = supports(&.{justify_self}), .kind = .alignment, .initial = "auto" },
    .{ .name = "place-items", .supports = supports(&.{ align_items, justify_items }), .expand = expandPlace(&items, align_items, justify_items), .longhands = &items, .join = .pair },
    .{ .name = "place-content", .supports = supports(&.{ align_content, justify_content }), .expand = expandPlace(&contents, align_content, justify_content), .longhands = &contents, .join = .pair },
    .{ .name = "place-self", .supports = supports(&.{ align_self, justify_self }), .expand = expandPlace(&selves, align_self, justify_self), .longhands = &selves, .join = .pair },
    .{ .name = "gap", .supports = supportsGap, .expand = grammar.expandPair(gaps), .longhands = &gaps, .join = .pair },
    .{ .name = "row-gap", .supports = grammar.lengthValue, .kind = .length, .initial = "normal" },
    .{ .name = "column-gap", .supports = grammar.lengthValue, .kind = .length, .initial = "normal" },
};

fn supportsGap(value: []const u8) bool {
    const eql = std.ascii.eqlIgnoreCase;
    if (grammar.lengthsValue(value) or eql(value, "normal")) return true;
    const normal = "normal".len;
    if (value.len <= normal) return false;
    // `normal` beside a length, or twice.
    for ([_][2][]const u8{ .{ value[0..normal], value[normal..] }, .{ value[value.len - normal ..], value[0 .. value.len - normal] } }) |parts| {
        const other = source_text.trimCss(parts[1]);
        if (eql(parts[0], "normal") and other.len < parts[1].len and (eql(other, "normal") or parseLength(other) != null)) return true;
    }
    return false;
}

/// What one property aligns with, besides `normal` and `stretch`.
const Grammar = struct {
    /// Boxes in a container, or else the content of one.
    of_items: bool = true,
    inline_axis: bool = false,
    auto: bool = false,
};
const align_items: Grammar = .{};
const justify_items: Grammar = .{ .inline_axis = true };
const align_self: Grammar = .{ .auto = true };
const justify_self: Grammar = .{ .auto = true, .inline_axis = true };
const align_content: Grammar = .{ .of_items = false };
const justify_content: Grammar = .{ .of_items = false, .inline_axis = true };

const Words = std.mem.TokenIterator(u8, .any);

fn wordsOf(value: []const u8) Words {
    return std.mem.tokenizeAny(u8, value, " \t\r\n\x0c");
}

/// The value at the start of `words`, which may be two words. Null when there is none.
fn take(words: *Words, comptime g: Grammar) ?[]const u8 {
    const first = words.next() orelse return null;
    const start = words.index - first.len;
    if (matchesAny(first, &.{ "first", "last", "safe", "unsafe" })) {
        const second = words.next() orelse return null;
        const known = if (matchesAny(first, &.{ "first", "last" }))
            std.ascii.eqlIgnoreCase(second, "baseline") and (g.of_items or !g.inline_axis)
        else
            isPosition(second, g);
        return if (known) words.buffer[start..words.index] else null;
    }
    const known = matchesAny(first, &.{ "normal", "stretch" }) or isPosition(first, g) or
        (g.auto and matchesAny(first, &.{ "auto", "anchor-center" })) or
        (std.ascii.eqlIgnoreCase(first, "baseline") and (g.of_items or !g.inline_axis)) or
        (!g.of_items and matchesAny(first, &.{ "space-between", "space-around", "space-evenly" }));
    return if (known) first else null;
}

fn isPosition(word: []const u8, comptime g: Grammar) bool {
    return matchesAny(word, &.{ "center", "start", "end", "flex-start", "flex-end" }) or
        (g.of_items and matchesAny(word, &.{ "self-start", "self-end" })) or
        (g.inline_axis and matchesAny(word, &.{ "left", "right" }));
}

/// Accepts one value for each of the grammars, or a single one for all of them.
fn supports(comptime grammars: []const Grammar) *const fn ([]const u8) bool {
    return &struct {
        fn supports(value: []const u8) bool {
            if (grammar.isCssWideKeyword(value) or grammar.isVarRef(value)) return true;
            if (grammars.len == 2) return pairOf(value, grammars[0], grammars[1]) != null;
            var words = wordsOf(value);
            return take(&words, grammars[0]) != null and words.next() == null;
        }
    }.supports;
}

fn expandPlace(comptime longhands: *const [2][]const u8, comptime block: Grammar, comptime in_line: Grammar) *const fn (std.mem.Allocator, []const u8) std.mem.Allocator.Error!?[]grammar.PropertyDecl {
    return &struct {
        fn expand(allocator: std.mem.Allocator, value: []const u8) std.mem.Allocator.Error!?[]grammar.PropertyDecl {
            return grammar.assign(allocator, longhands, &(pairOf(value, block, in_line) orelse return null));
        }
    }.expand;
}

fn pairOf(value: []const u8, comptime block: Grammar, comptime in_line: Grammar) ?[2][]const u8 {
    var words = wordsOf(value);
    const first = take(&words, block) orelse return null;
    const baseline = std.ascii.endsWithIgnoreCase(first, "baseline");
    // Content has a last baseline only in `align-content` itself.
    if (baseline and !block.of_items and std.ascii.startsWithIgnoreCase(first, "last")) return null;
    if (words.peek() == null) return .{ first, if (baseline and !in_line.of_items) "start" else first };
    const second = take(&words, in_line) orelse return null;
    return if (words.next() == null) .{ first, second } else null;
}
