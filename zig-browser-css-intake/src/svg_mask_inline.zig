//! Exhaustive narrow inline grammar for a separately owned SVG Mask node.
//! Not a CSSOM property admission or permission to skip any other effect.
const std = @import("std");
const mask = @import("svg_integral_mask.zig");
pub const Witness = struct {
    node: u16,
    raw: []const u8,
    mode: mask.Mode,

    pub fn isExactSlice(w: Witness, raw: []const u8) bool {
        return w.raw.ptr == raw.ptr and w.raw.len == raw.len;
    }
};
const held = error.UnprovedInlineSvgMask;
fn trim(raw: []const u8) []const u8 {
    return std.mem.trim(u8, raw, " \t\r\n\x0c");
}
pub fn keyword(raw: []const u8) ?mask.Mode {
    if (std.ascii.eqlIgnoreCase(raw, "alpha")) return .alpha;
    if (std.ascii.eqlIgnoreCase(raw, "luminance")) return .luminance;
    return null;
}
pub fn parse(raw: []const u8) !mask.Mode {
    if (raw.len == 0 or raw.len > 256) return held;
    // Within this finite unescaped grammar no comments/strings/functions
    // can hide punctuation. Do not project those values into this mode.
    for (raw) |ch| {
        if (!std.ascii.isAlphabetic(ch) and std.mem.indexOfScalar(u8, " \t\r\n\x0c:;-!", ch) == null) return held;
    }
    var entries = std.mem.splitScalar(u8, raw, ';');
    var winner: ?mask.Mode = null;
    var winner_important = false;
    var n: u8 = 0;
    while (entries.next()) |decl| {
        const token = trim(decl);
        if (token.len == 0) continue;
        if (n == 8) return held;
        n += 1;
        const i = std.mem.indexOfScalar(u8, token, ':') orelse return held;
        if (!std.ascii.eqlIgnoreCase(trim(token[0..i]), "mask-type")) return held;
        var raw_value = trim(token[i + 1 ..]);
        var important = false;
        if (std.mem.indexOfScalar(u8, raw_value, '!')) |bang| {
            if (!std.ascii.eqlIgnoreCase(trim(raw_value[bang + 1 ..]), "important")) return held;
            raw_value = trim(raw_value[0..bang]);
            important = true;
        }
        const next = keyword(raw_value) orelse return held;
        if (!winner_important or important) {
            winner = next;
            winner_important = important;
        }
    }
    return winner orelse held;
}
test "inline mask precedence is CSS priority then source order" {
    try std.testing.expectEqual(mask.Mode.luminance, try parse(" MASK-TYPE: LUMINANCE; "));
    try std.testing.expectEqual(mask.Mode.alpha, try parse("mask-type:luminance; mask-type:alpha"));
    try std.testing.expectEqual(mask.Mode.alpha, try parse("mask-type:alpha! IMPORTANT; mask-type:luminance"));
    try std.testing.expectEqual(mask.Mode.luminance, try parse("mask-type:alpha!important; mask-type:luminance !important;"));
}
test "anything except strict complete two-value mask family remains held" {
    for ([_][]const u8{
        "",                                                                                                                                                    ";;",                         "mask-type:initial",    "mask-type:inherit",     "mask-type:var(--ink)",      "mask-type:Alpha!important!important",
        "mask-type:luminance;fill:red",                                                                                                                        "mask-type:alpha!importantX", "mask-type:/*a*/alpha", "mask-type:lumin\\ance", "mask-type:luminance alpha", "mask-type:luminance:alpha",
        "mask-type:alpha;mask-type:alpha;mask-type:alpha;mask-type:alpha;mask-type:alpha;mask-type:alpha;mask-type:alpha;mask-type:alpha;mask-type:luminance",
    }) |raw| try std.testing.expectError(held, parse(raw));
}
test "certificate matching binds the exact immutable stored byte slice" {
    var bytes: [15]u8 = "mask-type:alpha".*;
    var copy = bytes;
    const w: Witness = .{ .node = 4, .raw = &bytes, .mode = .alpha };
    try std.testing.expect(w.isExactSlice(&bytes));
    try std.testing.expect(!w.isExactSlice(&copy));
    try std.testing.expect(!w.isExactSlice(bytes[0..6]));
}

// An author rule can outrank a normal inline declaration via !important;
// the 'all' shorthand also writes the mask-type slot. This lane does not
// infer selector absence or project author stylesheet competition.
pub fn stylesheetCompetitionPossible(source: []const u8) bool {
    if (std.ascii.findIgnoreCase(source, "mask-type") != null or
        std.mem.indexOfScalar(u8, source, '\\') != null or
        std.mem.indexOf(u8, source, "/*") != null) return true;
    var i: usize = 0;
    while (i + 3 <= source.len) : (i += 1) {
        if (!std.ascii.eqlIgnoreCase(source[i .. i + 3], "all")) continue;
        if (i != 0 and (std.ascii.isAlphanumeric(source[i - 1]) or source[i - 1] == '-' or source[i - 1] == '_')) continue;
        const tail = trim(source[i + 3 ..]);
        if (tail.len != 0 and tail[0] == ':') return true;
    }
    return false;
}
test "stylesheet importance and shorthand competition are held, not resolved out of order" {
    try std.testing.expect(stylesheetCompetitionPossible("mask { MASK-TYPE:alpha !important }"));
    try std.testing.expect(stylesheetCompetitionPossible("mask{AlL \t :inherit!important}"));
    try std.testing.expect(stylesheetCompetitionPossible("mask{\\6d ask-type:alpha}"));
    try std.testing.expect(stylesheetCompetitionPossible("mask{all/* comment */:inherit}"));
    try std.testing.expect(!stylesheetCompetitionPossible("svg{width:24px;overflow:hidden}.wall{color:blue}"));
}
