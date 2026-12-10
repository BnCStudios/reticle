//! One-level CSS nesting for an unambiguous single parent compound and
//! descendant/child-selector leaves. CSS nesting specificity equals the
//! actual parent specificity here; multi-selector parents need :is() rules.
const std = @import("std");
const spaces = " \t\r\n\x0c";

fn ident(raw: []const u8) bool {
    if (raw.len == 0 or !(std.ascii.isAlphabetic(raw[0]) or raw[0] == '_')) return false;
    for (raw[1..]) |c| if (!(std.ascii.isAlphanumeric(c) or c == '-' or c == '_')) return false;
    return true;
}
pub fn compound(raw: []const u8) bool {
    if (raw.len == 0 or raw.len > 64) return false;
    var i: usize = 0;
    while (i < raw.len and raw[i] != '.' and raw[i] != '#') : (i += 1) {}
    if (i != 0 and !ident(raw[0..i])) return false;
    var k: usize = 0;
    while (i < raw.len) {
        if (k == 4) return false;
        const begin = i + 1;
        i = begin;
        while (i < raw.len and raw[i] != '.' and raw[i] != '#') : (i += 1) {}
        if (!ident(raw[begin..i])) return false;
        k += 1;
    }
    return true;
}

pub const Tail = struct { spelling: []const u8, space_before: bool };

/// Parse one ordinary simple chain. Relative selectors with an explicit
/// leading & may append to the same compound; implicit ones always start
/// at descendants. Unsupported alternatives remain atomic refusals.
pub fn tail(input: []const u8) ?Tail {
    const raw = std.mem.trim(u8, input, spaces);
    if (raw.len == 0 or raw.len > 153) return null;
    const explicit = raw[0] == '&';
    const attached = explicit and raw.len > 1 and (raw[1] == '.' or raw[1] == '#');
    var remainder = if (explicit) std.mem.trimStart(u8, raw[1..], spaces) else raw;
    if (explicit and remainder.len == 0) return .{ .spelling = "", .space_before = false };
    if (remainder.len == 0) return null;
    const authored = remainder;
    var after_combinator = false;
    while (remainder.len != 0) {
        if (remainder[0] == '>') {
            if (after_combinator) return null;
            after_combinator = true;
            remainder = std.mem.trimStart(u8, remainder[1..], spaces);
            continue;
        }
        var exit: usize = 0;
        while (exit < remainder.len and remainder[exit] != '>' and std.mem.indexOfScalar(u8, spaces, remainder[exit]) == null) : (exit += 1) {}
        if (!compound(remainder[0..exit])) return null;
        remainder = std.mem.trimStart(u8, remainder[exit..], spaces);
        after_combinator = false;
    }
    if (after_combinator or (explicit and !attached and !std.ascii.isWhitespace(raw[1]) and raw[1] != '>')) return null;
    return .{ .spelling = authored, .space_before = !attached };
}

test "strict nesting suffixes preserve explicit and implicit context" {
    try std.testing.expect(tail("table td").?.space_before);
    try std.testing.expect(tail("& > .x").?.space_before);
    try std.testing.expect(!tail("&.seen").?.space_before);
    try std.testing.expectEqualStrings("", tail("&").?.spelling);
    for ([_][]const u8{ "foo &", "@media", "span:has(.x)", "div,,span", "color:red", "div>", "> > p" }) |v|
        try std.testing.expect(tail(v) == null);
    try std.testing.expect(!compound("h1, h2"));
    try std.testing.expect(compound("html.dark"));
}
