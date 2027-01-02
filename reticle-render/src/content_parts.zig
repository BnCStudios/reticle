//! The images in `content`, and the text between them.

const std = @import("std");
const css_mod = @import("css");
const background_image = @import("background_image.zig");

const Allocator = std.mem.Allocator;
const generated_content = css_mod.generated_content;

pub const Part = union(enum) {
    items: []const generated_content.Item,
    /// The address of an image.
    image: []const u8,
};

/// The parts of a computed value. Null when there is no pseudo-element.
pub fn of(a: Allocator, value: []const u8) Allocator.Error!?[]const Part {
    var parts: std.ArrayList(Part) = .empty;
    var tokens = css_mod.Tokenizer.init(value, .{}) catch return null;
    var depth: usize = 0;
    var start: usize = 0;
    const end = while (true) {
        const token = tokens.next() catch return null;
        switch (token.kind) {
            .eof => break token.start,
            .function, .lparen, .lbracket, .lbrace => depth += 1,
            .rparen, .rbracket, .rbrace => depth -|= 1,
            // What follows is read out instead.
            .delim => if (depth == 0 and token.text[0] == '/') break token.start,
            .url => if (depth == 0) {
                try addItems(a, &parts, value[start..token.start]);
                try parts.append(a, .{ .image = try background_image.textOf(a, token.text) });
                start = token.end;
            },
            else => {},
        }
    };
    if (parts.items.len == 0) {
        const items = try generated_content.itemsOf(a, value) orelse return null;
        return try a.dupe(Part, &.{.{ .items = items }});
    }
    try addItems(a, &parts, value[start..end]);
    return parts.items;
}

fn addItems(a: Allocator, parts: *std.ArrayList(Part), text: []const u8) Allocator.Error!void {
    const items = try generated_content.itemsOf(a, text) orelse return;
    if (items.len > 0) try parts.append(a, .{ .items = items });
}

/// The address when the value is one image and nothing else, which then takes the place of an element.
pub fn onlyImage(a: Allocator, value: []const u8) Allocator.Error!?[]const u8 {
    if (std.ascii.findIgnoreCase(value, "url(") == null) return null;
    const parts = try of(a, value) orelse return null;
    return if (parts.len == 1 and parts[0] == .image) parts[0].image else null;
}
