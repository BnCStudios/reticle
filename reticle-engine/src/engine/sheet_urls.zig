//! The addresses in a style sheet, which are relative to the file that they are in (CSS Values 4, 4.5.1).

const std = @import("std");
const css_mod = @import("css");
const render_mod = @import("render");
const data_url = @import("data_url.zig");
const loads_mod = @import("loads.zig");

const Allocator = std.mem.Allocator;

/// Whether a `url()` can be in the text.
pub fn mayBeIn(text: []const u8) bool {
    var from: usize = 0;
    while (std.mem.findScalarPos(u8, text, from, '(')) |at| : (from = at + 1) {
        if (at >= 3 and std.ascii.eqlIgnoreCase(text[at - 3 .. at], "url")) return true;
    }
    return false;
}

/// The text of a sheet from `base` with whole addresses in its rules, so that they stay the same wherever a
/// style goes. Those of `@import` and `@namespace` are outside of the blocks and stay as they are. Returns
/// `text` itself if there is nothing to change; all else is in the memory of `arena`.
pub fn absolute(arena: Allocator, text: []const u8, base: []const u8, limits: css_mod.Limits) Allocator.Error![]const u8 {
    if (base.len == 0 or !mayBeIn(text)) return text;
    var tokens = css_mod.Tokenizer.init(text, limits) catch return text;
    var out: std.ArrayList(u8) = .empty;
    var depth: usize = 0;
    var copied: usize = 0;
    while (true) {
        const token = tokens.next() catch return text;
        switch (token.kind) {
            .eof => break,
            .lbrace => depth += 1,
            .rbrace => depth -|= 1,
            .url => if (depth > 0) {
                const address = try render_mod.styleUrlText(arena, token.text);
                if (address.len == 0 or address[0] == '#' or data_url.isDataUrl(address)) continue;
                const full = loads_mod.resolveAgainst(arena, base, address) catch |err| {
                    if (err == error.OutOfMemory) return error.OutOfMemory;
                    continue;
                } orelse continue;
                try out.appendSlice(arena, text[copied..token.start]);
                try out.appendSlice(arena, "url(\"");
                for (full) |c| switch (c) {
                    '"', '\\' => try out.appendSlice(arena, &.{ '\\', c }),
                    '\n', '\r', '\x0c' => {},
                    else => try out.append(arena, c),
                };
                try out.appendSlice(arena, "\")");
                copied = token.end;
            },
            else => {},
        }
    }
    if (copied == 0) return text;
    try out.appendSlice(arena, text[copied..]);
    // Longer addresses must not cost the sheet all its rules.
    return if (out.items.len > limits.max_input_bytes) text else out.items;
}

const testing = std.testing;

fn expectAbsolute(expected: []const u8, text: []const u8) !void {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    try testing.expectEqualStrings(expected, try absolute(arena.allocator(), text, "https://cdn.example/css/a.css?v=1", .{}));
}

test "addresses in rules become whole, and nothing else changes" {
    try expectAbsolute(
        "@import url(b.css); a { background: RED url(\"https://cdn.example/img/x.png\") 0 0, url(\"https://cdn.example/css/y.png?q#f\") }",
        "@import url(b.css); a { background: RED url(../img/x.png) 0 0, url( 'y.png?q#f' ) }",
    );
    try expectAbsolute(
        "@media print { a { content: URL(#x) url() \"url(s)\" /* url(c) */ url(\"https://cdn.example/r.png\") } } b { c: url(data:,x) }",
        "@media print { a { content: URL(#x) url() \"url(s)\" /* url(c) */ uRl(\"/r\\2e png\") } } b { c: url(data:,x) }",
    );
    try expectAbsolute("a { b: url(\"https://other.example/x\") }", "a { b: url(//other.example/x) }");
    try expectAbsolute("a { b: curl(x) ", "a { b: curl(x) ");
}
