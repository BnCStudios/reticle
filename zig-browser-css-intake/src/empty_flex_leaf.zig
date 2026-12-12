//! Source-owned flex item whose own flex formatting context produces no
//! child boxes. The outer flex solver still measures its real principal box.
//! Never substitute display:block, hide a subtree, or invent a baseline.
const std = @import("std");
const cascade = @import("cascade");
const dom = @import("dom");

pub const Owned = struct {
    source: u32,
    owner_source: u32,
    authored_inline_px: u32,
    authored_block_px: u32,
    box_sizing: cascade.BoxSizing,

    /// The caller supplies the already-computed ordinary style and the real
    /// immediate flex owner. Structural elements, generated children and
    /// text capable of creating anonymous items are outside this proof.
    pub fn bind(doc: dom.Document, at: usize, owner_source: u32, style: *const cascade.Style, ws: cascade.WhiteSpace) ?Owned {
        if (at >= doc.nodes.len or owner_source == 0 or owner_source > at or
            doc.nodes[at].kind != .element or doc.nodes[owner_source - 1].kind != .element or
            doc.nodes[at].parent == null or doc.nodes[at].parent.? != owner_source - 1 or style.display != .flex)
            return null;
        const inline_size = style.width orelse return null;
        const block_size = style.height orelse return null;
        if (inline_size != .px or block_size != .px) return null;

        // This is the admitted parser's preorder tree. Its node names and
        // uncollapsed text stay available to selectors and ordinary intake.
        for (doc.nodes[at + 1 ..]) |child| {
            const parent = child.parent orelse break;
            if (parent < at) break;
            if (parent != at or child.kind != .text or !collapsesEntireText(child.value, ws)) return null;
        }
        return .{
            .source = @intCast(at + 1),
            .owner_source = owner_source,
            .authored_inline_px = inline_size.px,
            .authored_block_px = block_size.px,
            .box_sizing = style.box_sizing orelse .content_box,
        };
    }

    /// Check the same principal box before it enters layout. The supplied
    /// dimensions are authored preferred sizes, not a claimed used size;
    /// padding, borders, flex sizing and alignment still run in layout.
    pub fn matches(self: Owned, current_source: u32, current_owner: u32, style: *const cascade.Style, text: []const u8) bool {
        return text.len == 0 and current_source == self.source and current_owner == self.owner_source and
            style.display == .flex and (style.box_sizing orelse .content_box) == self.box_sizing and
            style.width != null and style.width.? == .px and style.width.?.px == self.authored_inline_px and
            style.height != null and style.height.? == .px and style.height.?.px == self.authored_block_px;
    }
};

fn collapsesEntireText(text: []const u8, ws: cascade.WhiteSpace) bool {
    if (text.len == 0) return true;
    // Raw character references are not whitespace proof. Do not classify
    // NBSP, preserved tabs/newlines, or other unproved characters as empty.
    if (ws != .normal and ws != .nowrap) return false;
    for (text) |byte| switch (byte) {
        ' ', '\t', '\r', '\n' => {},
        else => return false,
    };
    return true;
}

test "empty inner flex preserves source/outer ownership, author dimensions and box sizing" {
    const a = std.testing.allocator;
    const raw = "<main><div> \t\r\n </div><div></div></main>";
    const doc = try dom.parse(a, raw, .{});
    defer doc.deinit(a);
    var style: cascade.Style = .{ .display = .flex, .width = .{ .px = 34 }, .height = .{ .px = 17 }, .box_sizing = .border_box };
    const proof = Owned.bind(doc, 1, 1, &style, .normal).?;
    try std.testing.expect(proof.matches(2, 1, &style, ""));
    try std.testing.expect(!proof.matches(2, 1, &style, "x"));
    try std.testing.expect(!proof.matches(2, 0, &style, ""));
    try std.testing.expect(Owned.bind(doc, 1, 1, &style, .pre) == null);
    style.box_sizing = .content_box;
    try std.testing.expect(!proof.matches(2, 1, &style, ""));
    style.display = .block;
    try std.testing.expect(Owned.bind(doc, 1, 1, &style, .normal) == null);
}

test "no nested element or unknown whitespace is silently suppressed" {
    const a = std.testing.allocator;
    const style: cascade.Style = .{ .display = .flex, .width = .{ .px = 3 }, .height = .{ .px = 7 } };
    for ([_][]const u8{
        "<main><div><i></i></div></main>",
        "<main><div><i style='display:none'></i></div></main>",
        "<main><div>x</div></main>",
        "<main><div>&nbsp;</div></main>",
        "<main><div>\xc2\xa0</div></main>",
    }) |raw| {
        const doc = try dom.parse(a, raw, .{});
        defer doc.deinit(a);
        try std.testing.expect(Owned.bind(doc, 1, 1, &style, .normal) == null);
    }
}
