//! Paint-admission witness for one actual nested steps badge. This does not
//! collect a DOM, alter layout, synthesize source records or grant capacity.
const std = @import("std");
pub const Rect = struct { x: u32, y: u32, w: u32, h: u32 };
pub const Role = enum { owner, border, carrier, stripe, label };
pub const Source = struct { node: u32, parent: u32, box_index: usize };
pub const Proof = struct {
    generation: u32,
    sources: [5]Source, // owner, border, carrier, stripe, label in this order
};
pub const Input = struct {
    role: Role,
    source: u32,
    index: usize,
    rect: Rect,
};
pub const Text = struct { x: u32, top: u32, baseline: i64, advance: u32, height: u32 };
pub const Error = error{UnprovedBadgePaint};
pub fn geometry(proof: Proof, generation: u32, records: [5]Input, text: Text) Error!Rect {
    if (proof.generation == 0 or proof.generation != generation) return error.UnprovedBadgePaint;
    for (proof.sources, records, 0..) |decl, actual, i| {
        if (@backingInt(actual.role) != i or decl.node != actual.source or decl.box_index != actual.index)
            return error.UnprovedBadgePaint;
        if (i == 0) {
            if (decl.parent >= decl.node) return error.UnprovedBadgePaint;
        } else {
            if (decl.node <= proof.sources[i - 1].node or decl.box_index == proof.sources[i - 1].box_index)
                return error.UnprovedBadgePaint;
            const parent_slot: usize = switch (actual.role) {
                .border => 0,
                .carrier, .label => 1,
                .stripe => 2,
                .owner => unreachable,
            };
            if (decl.parent != proof.sources[parent_slot].node)
                return error.UnprovedBadgePaint;
        }
    }
    const owner = records[0].rect;
    const b = records[1].rect;
    const c = records[2].rect;
    const stripe = records[3].rect;
    const label = records[4].rect;
    if (owner.x != b.x or owner.y != b.y or b.w != 28 * 64 or b.h != 28 * 64 or owner.w < b.w or owner.w > b.w + 1 or owner.h < b.h or
        b.x > 32768 * 64 or b.y > 32768 * 64 or b.y % 64 != 0 or
        !std.meta.eql(c, Rect{ .x = b.x + 64, .y = b.y + 64, .w = 26 * 64, .h = 26 * 64 }) or !std.meta.eql(c, label) or
        !std.meta.eql(stripe, Rect{ .x = b.x + 4 * 64, .y = b.y, .w = 20 * 64, .h = b.h }) or
        text.advance == 0 or text.advance > stripe.w or text.height != b.h or text.top != b.y or
        text.x != label.x + (label.w - text.advance) / 2 or text.baseline <= text.top or text.baseline >= text.top + text.height)
        return error.UnprovedBadgePaint;
    return b;
}

test "source owner admits a full ordered badge and genuine stripe crossing both border edges" {
    const proof = Proof{ .generation = 42, .sources = .{
        .{ .node = 854, .parent = 853, .box_index = 10 }, .{ .node = 855, .parent = 854, .box_index = 11 },
        .{ .node = 856, .parent = 855, .box_index = 12 }, .{ .node = 857, .parent = 856, .box_index = 13 },
        .{ .node = 858, .parent = 855, .box_index = 14 },
    } };
    const x = 471 * 64 + 32;
    const y = 567 * 64;
    const nodes = [5]Input{
        .{ .role = .owner, .source = 854, .index = 10, .rect = .{ .x = x, .y = y, .w = 28 * 64 + 1, .h = 88 * 64 } },
        .{ .role = .border, .source = 855, .index = 11, .rect = .{ .x = x, .y = y, .w = 28 * 64, .h = 28 * 64 } },
        .{ .role = .carrier, .source = 856, .index = 12, .rect = .{ .x = x + 64, .y = y + 64, .w = 26 * 64, .h = 26 * 64 } },
        .{ .role = .stripe, .source = 857, .index = 13, .rect = .{ .x = x + 4 * 64, .y = y, .w = 20 * 64, .h = 28 * 64 } },
        .{ .role = .label, .source = 858, .index = 14, .rect = .{ .x = x + 64, .y = y + 64, .w = 26 * 64, .h = 26 * 64 } },
    };
    const text = Text{ .x = x + 446, .top = y, .baseline = y + 16 * 64, .advance = 899, .height = 28 * 64 };
    try std.testing.expectEqual(nodes[1].rect, try geometry(proof, 42, nodes, text));
    try std.testing.expectError(error.UnprovedBadgePaint, geometry(proof, 41, nodes, text));
    var malformed = proof;
    malformed.sources[3].parent = 854;
    try std.testing.expectError(error.UnprovedBadgePaint, geometry(malformed, 42, nodes, text));
    var wrong = nodes;
    wrong[3].rect.y += 64;
    wrong[3].rect.h -= 2 * 64;
    try std.testing.expectError(error.UnprovedBadgePaint, geometry(proof, 42, wrong, text));
    wrong = nodes;
    wrong[1].index = 14;
    try std.testing.expectError(error.UnprovedBadgePaint, geometry(proof, 42, wrong, text));
    var other = text;
    other.advance = 20 * 64 + 1;
    try std.testing.expectError(error.UnprovedBadgePaint, geometry(proof, 42, nodes, other));
}
