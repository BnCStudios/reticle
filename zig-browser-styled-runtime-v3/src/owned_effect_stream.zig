//! Same-frame pairing of real ordinary painter scopes. This records scope
//! order and ownership only; it does not admit filters or guess paint bounds.
const std = @import("std");
pub const Kind = enum { opacity, rounded_svg, glyph_clip };
pub const Owner = struct {
    kind: Kind,
    slot: usize,
    source_node: u32,
    geometry_id: u32,
};
pub const Step = union(enum) { ordinary, begin: Kind, end: ?Kind };
pub const Closed = struct {
    owner: Owner,
    begin_event: usize,
    restore_event: usize,
    first_rect: usize,
    last_rect: usize,
};
const Open = struct { owner: Owner, event: usize, rect: usize };
pub const Cursor = struct {
    active: ?Open = null,
    next: usize = 0,
    prev_rect: usize = 0,

    pub fn visit(c: *Cursor, event: usize, anchor: usize, rect_count: usize, step: Step, owner: ?Owner) !?Closed {
        if (event != c.next or anchor < c.prev_rect or anchor > rect_count) return error.UnprovedPaintScopeOrder;
        const result = switch (step) {
            .ordinary => result: {
                if (owner != null) return error.UnprovedPaintScopeOrder;
                break :result null;
            },
            .begin => |kind| result: {
                const actual = owner orelse return error.UnprovedPaintScopeOwner;
                if (c.active != null or actual.kind != kind) return error.UnprovedPaintScopeOwner;
                c.active = .{ .owner = actual, .event = event, .rect = anchor };
                break :result null;
            },
            .end => |expect| result: {
                const actual = owner orelse return error.UnprovedPaintScopeOwner;
                const open = c.active orelse return error.UnprovedPaintScopeOwner;
                if ((expect != null and expect.? != actual.kind) or !std.meta.eql(actual, open.owner))
                    return error.UnprovedPaintScopeOwner;
                // Scroll glyph path never encloses an Instance rectangle.
                if (actual.kind == .glyph_clip and anchor != open.rect) return error.UnprovedPaintScopeOrder;
                c.active = null;
                break :result Closed{ .owner = actual, .begin_event = open.event, .restore_event = event, .first_rect = open.rect, .last_rect = anchor };
            },
        };
        c.next += 1;
        c.prev_rect = anchor;
        return result;
    }

    pub fn finish(c: Cursor, count: usize) !void {
        if (c.next != count or c.active != null) return error.UnprovedPaintScopeOrder;
    }
};

test "paired ordinary streams retain the actual kind, owner, rect anchors and restore" {
    var cur: Cursor = .{};
    const owner: Owner = .{ .kind = .rounded_svg, .slot = 4, .source_node = 9, .geometry_id = 9 };
    try std.testing.expect(try cur.visit(0, 1, 5, .{ .begin = .rounded_svg }, owner) == null);
    try std.testing.expect(try cur.visit(1, 1, 5, .ordinary, null) == null);
    const close = (try cur.visit(2, 3, 5, .{ .end = null }, owner)).?;
    try std.testing.expectEqual(Closed{ .owner = owner, .begin_event = 0, .restore_event = 2, .first_rect = 1, .last_rect = 3 }, close);
    try std.testing.expect(try cur.visit(3, 5, 5, .ordinary, null) == null);
    try cur.finish(4);
}

test "unowned restore, related source with wrong slot, kind mismatch, overlaps and suffix fail" {
    var cur: Cursor = .{};
    const owner: Owner = .{ .kind = .opacity, .slot = 0, .source_node = 2, .geometry_id = 2 };
    try std.testing.expectError(error.UnprovedPaintScopeOwner, cur.visit(0, 0, 3, .{ .end = null }, owner));
    _ = try cur.visit(0, 0, 3, .{ .begin = .opacity }, owner);
    var wrong = owner;
    wrong.slot = 1;
    try std.testing.expectError(error.UnprovedPaintScopeOwner, cur.visit(1, 0, 3, .{ .end = null }, wrong));
    try std.testing.expectError(error.UnprovedPaintScopeOwner, cur.visit(1, 0, 3, .{ .end = .rounded_svg }, owner));
    try std.testing.expectError(error.UnprovedPaintScopeOwner, cur.visit(1, 0, 3, .{ .begin = .opacity }, owner));
    try std.testing.expectError(error.UnprovedPaintScopeOrder, cur.finish(1));
    _ = try cur.visit(1, 2, 3, .{ .end = null }, owner);
    try std.testing.expectError(error.UnprovedPaintScopeOrder, cur.visit(3, 2, 3, .ordinary, null));
    try std.testing.expectError(error.UnprovedPaintScopeOrder, cur.visit(2, 1, 3, .ordinary, null));
    try std.testing.expectError(error.UnprovedPaintScopeOrder, cur.visit(2, 4, 3, .ordinary, null));
}

test "glyph clip ownership never silently wraps an unrelated Instance range" {
    var cur: Cursor = .{};
    const owner: Owner = .{ .kind = .glyph_clip, .slot = 2, .source_node = 5, .geometry_id = 5 };
    _ = try cur.visit(0, 1, 3, .{ .begin = .glyph_clip }, owner);
    try std.testing.expectError(error.UnprovedPaintScopeOrder, cur.visit(1, 2, 3, .{ .end = .glyph_clip }, owner));
    _ = try cur.visit(1, 1, 3, .{ .end = .glyph_clip }, owner);
    try cur.finish(2);
}
