//! `currentcolor` inside of other colours, such as `color-mix(in oklab, currentcolor 50%, transparent)`.

const std = @import("std");
const color = @import("color.zig");
const media_query = @import("media_query.zig");
const source_text = @import("source_text.zig");
const tokenizer = @import("tokenizer.zig");

const Allocator = std.mem.Allocator;
const keyword = "currentcolor";

const functions = [_][]const u8{ "color-mix(", "light-dark(", "contrast-color(", "color(", "rgb(", "rgba(", "hsl(", "hsla(", "hwb(", "lab(", "lch(", "oklab(", "oklch(" };

pub fn mayBeIn(value: []const u8) bool {
    return value.len > keyword.len and std.ascii.findIgnoreCase(value, keyword) != null;
}

/// How much longer than `value` the colours in it can make it.
const max_growth = 64 << 10;

/// `value` with `text` for each `currentcolor` that is an argument of a colour. One that stands alone stays.
/// Null when that is too long.
pub fn replaced(a: Allocator, value: []const u8, text: []const u8) Allocator.Error!?[]const u8 {
    const limit = value.len +| max_growth;
    var tokens = tokenizer.Tokenizer.init(value, .{}) catch return value;
    var out: std.ArrayList(u8) = .empty;
    // Whether each open bracket is that of a colour.
    var open: std.ArrayList(bool) = .empty;
    while (true) {
        const token = tokens.next() catch return value;
        var new = token.text;
        switch (token.kind) {
            .eof => return out.items,
            .function => try open.append(a, source_text.matchesAnyIgnoreCase(token.text, &functions)),
            .lparen => try open.append(a, false),
            .rparen => _ = open.pop(),
            .ident => if (std.ascii.eqlIgnoreCase(token.text, keyword) and open.items.len > 0 and open.items[open.items.len - 1]) {
                new = text;
            },
            else => {},
        }
        if (new.len > limit - out.items.len) return null;
        try out.appendSlice(a, new);
    }
}

/// The colour that `value` is in each scheme, in a few bytes whatever it is made of. Null when it is none.
pub fn computed(a: Allocator, value: []const u8) Allocator.Error!?[]const u8 {
    var texts: [2][]const u8 = undefined;
    for (&texts, [_]media_query.ColorScheme{ .light, .dark }) |*text, scheme| {
        text.* = try color.exactText(a, color.parseExact(value, scheme) orelse return null);
    }
    if (std.mem.eql(u8, texts[0], texts[1])) return texts[0];
    return try std.fmt.allocPrint(a, "light-dark({s}, {s})", .{ texts[0], texts[1] });
}
