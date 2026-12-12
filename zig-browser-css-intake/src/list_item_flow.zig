//! List-item principal-flow lowering is independent of the marker painter.
//! The owner must prove that no marker image/content is in scope. A live
//! marker always requires its own retained geometry and ink contract.
const std = @import("std");
pub const Role = enum { ordinary_block, marker_free_list_item, active_marker };
pub fn role(list_item: bool, author_markerless: bool, has_marker_override: bool) Role {
    if (!list_item) return .ordinary_block;
    if (!author_markerless or has_marker_override) return .active_marker;
    return .marker_free_list_item;
}
test "active list markers never borrow marker-free block geometry" {
    try std.testing.expectEqual(Role.ordinary_block, role(false, false, false));
    try std.testing.expectEqual(Role.marker_free_list_item, role(true, true, false));
    for ([_][2]bool{ .{ false, false }, .{ true, true }, .{ false, true } }) |v|
        try std.testing.expectEqual(Role.active_marker, role(true, v[0], v[1]));
}
