//! Whole authored LTR Cyrillic source owner for an isolated face proof.
const std = @import("std");
const dom = @import("dom");

pub fn binds(doc: dom.Document, one_based_owner: usize, normalized: []const u8) bool {
    if (one_based_owner == 0 or one_based_owner >= doc.nodes.len or normalized.len != 2) return false;
    const owner = one_based_owner - 1;
    const parent = std.math.cast(u16, owner) orelse return false;
    const host = doc.nodes[owner];
    const text = doc.nodes[owner + 1];
    if (host.kind != .element or !dom.eq(host.value, "p") or
        text.kind != .text or text.parent != parent or !std.mem.eql(u8, text.value, normalized))
        return false;
    if (owner + 2 < doc.nodes.len and doc.nodes[owner + 2].parent == parent) return false;
    const cp = std.unicode.utf8Decode(normalized) catch return false;
    return cp == 0x401 or cp == 0x451 or (cp >= 0x410 and cp <= 0x44f);
}

test "one direct original Cyrl scalar owns the complete paragraph" {
    const nodes = [_]dom.Node{
        .{ .kind = .element, .parent = null, .value = "p" },
        .{ .kind = .text, .parent = 0, .value = "ж" },
        .{ .kind = .element, .parent = null, .value = "p" },
        .{ .kind = .text, .parent = 2, .value = "б" },
    };
    var rows = nodes;
    const doc: dom.Document = .{ .nodes = &rows };
    try std.testing.expect(binds(doc, 1, "ж"));
    try std.testing.expect(!binds(doc, 1, "б"));
    try std.testing.expect(!binds(doc, 0, "ж"));
    try std.testing.expect(!binds(doc, 1, "ж\u{0301}"));
    rows[2].parent = 0;
    try std.testing.expect(!binds(doc, 1, "ж"));
    rows[2].parent = null;
    rows[1].value = "&#x436;";
    try std.testing.expect(!binds(doc, 1, "ж"));
    rows[1].value = "é";
    try std.testing.expect(!binds(doc, 1, "é"));
}
