//! Focus traversal for a certified, ordered list of visible static link owners.
//! No event dispatch, navigation, I/O, viewport change, or persisted focus.
const std = @import("std");

pub const Profile = enum { flat, scrolling };

pub const Key = enum { tab, shift_tab, enter };

pub const State = union(enum) {
    body,
    link: u32,

    pub fn adjacent(self: State, ids: []const u32, reverse: bool) !State {
        if (ids.len == 0) return error.UnsupportedOwnedKeyboardRoster;
        return switch (self) {
            .body => .{ .link = ids[if (reverse) ids.len - 1 else 0] },
            .link => |id| step: {
                const at = std.mem.indexOfScalar(u32, ids, id) orelse return error.UnsupportedOwnedKeyboardRoster;
                // Crossing into browser chrome is outside this page session.
                if ((reverse and at == 0) or (!reverse and at + 1 == ids.len))
                    return error.UnsupportedKeyboardBoundary;
                break :step .{ .link = ids[if (reverse) at - 1 else at + 1] };
            },
        };
    }

    pub fn owner(self: State) ?u32 {
        return switch (self) {
            .body => null,
            .link => |id| id,
        };
    }
};

test "ordered source focus selects ends from BODY, steps reversibly and refuses page boundaries" {
    const ids: []const u32 = &.{ 3, 9, 12 };
    const initial: State = .body;
    const first = try initial.adjacent(ids, false);
    const last = try initial.adjacent(ids, true);
    const middle = try first.adjacent(ids, false);
    try std.testing.expectEqual(@as(?u32, 3), first.owner());
    try std.testing.expectEqual(@as(?u32, 12), last.owner());
    try std.testing.expectEqual(@as(?u32, 9), middle.owner());
    try std.testing.expectEqual(@as(?u32, 3), (try middle.adjacent(ids, true)).owner());
    try std.testing.expectError(error.UnsupportedKeyboardBoundary, first.adjacent(ids, true));
    try std.testing.expectError(error.UnsupportedKeyboardBoundary, last.adjacent(ids, false));
}
