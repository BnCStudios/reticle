//! Unquantized SVG pigment bound to a finalized, source-owned paint event.
const std = @import("std");
const css = @import("cascade");
const geometry = @import("source_attachment.zig");

pub const Entry = struct {
    slot: u16,
    node: u32,
    box_id: u32,
    actual_rank: i64,
    visible_initial_ink: bool = false,
    rect: geometry.Rect64,
    ink: css.ColorCSSOM.WideInk,
};

pub const Store = struct {
    pub const max_owners = 6;
    data: [max_owners]Entry = undefined,
    count: usize = 0,

    pub fn add(self: *Store, e: Entry) !void {
        if (self.count == self.data.len or e.node == 0 or e.box_id == 0 or
            e.rect.width == 0 or e.rect.height == 0 or self.get(e.slot) != null or e.ink.opaqueSdrSourceOver() == null)
            return error.UnprovedWideStrokeOwner;
        for (self.data[0..self.count]) |current| {
            if (current.node == e.node or current.box_id == e.box_id)
                return error.UnprovedWideStrokeOwner;
        }
        self.data[self.count] = e;
        self.count += 1;
    }

    pub fn get(self: *const Store, slot: usize) ?*const Entry {
        for (self.data[0..self.count]) |*e| if (e.slot == slot) return e;
        return null;
    }
};

test "the same stable visual source or slot cannot mint repeated wide ink" {
    const ink = css.ColorCSSOM.resolveWideInk("oklab(1 0 0 / .5)", .{}).?;
    var store: Store = .{};
    const e: Entry = .{ .slot = 3, .node = 8, .box_id = 8, .actual_rank = 24, .rect = .{ .x = 64, .y = 64, .width = 128, .height = 128 }, .ink = ink };
    try store.add(e);
    try std.testing.expect(store.get(2) == null);
    try std.testing.expectEqual(e.ink.alpha, store.get(3).?.ink.alpha);
    try std.testing.expectError(error.UnprovedWideStrokeOwner, store.add(e));
    try std.testing.expectEqual(@as(usize, 1), store.count);
}
