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

/// `value` with `text` for each `currentcolor` that is an argument of a colour. One that stands alone stays.
pub fn replaced(a: Allocator, value: []const u8, text: []const u8) Allocator.Error![]const u8 {
    var tokens = tokenizer.Tokenizer.init(value, .{}) catch return value;
    var out: std.ArrayList(u8) = .empty;
    // Whether each open bracket is that of a colour.
    var open: std.ArrayList(bool) = .empty;
    while (true) {
        const token = tokens.next() catch return value;
        switch (token.kind) {
            .eof => return out.items,
            .function => try open.append(a, source_text.matchesAnyIgnoreCase(token.text, &functions)),
            .lparen => try open.append(a, false),
            .rparen => _ = open.pop(),
            .ident => if (std.ascii.eqlIgnoreCase(token.text, keyword) and open.items.len > 0 and open.items[open.items.len - 1]) {
                try out.appendSlice(a, text);
                continue;
            },
            else => {},
        }
        try out.appendSlice(a, token.text);
    }
}

/// The colour that `value` is, in a form that does not grow when descendants build theirs from it.
pub fn plain(a: Allocator, value: []const u8, scheme: media_query.ColorScheme) Allocator.Error![]const u8 {
    if (std.ascii.findIgnoreCase(value, "light-dark(") != null and value.len < 1024) return value;
    const parsed = color.parseColorWithScheme(value, scheme) orelse return value;
    if (parsed != .rgba) return value;
    const c = parsed.rgba;
    return std.fmt.allocPrint(a, "#{x:0>2}{x:0>2}{x:0>2}{x:0>2}", .{ c.r, c.g, c.b, c.a });
}
