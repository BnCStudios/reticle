//! Native snapping for one filled SVG orthogonal contour at a unit device
//! transform. Nothing here admits general SVG paths, non-unit scaling,
//! strokes, rounded clips, or rendered CSS geometry.
const std = @import("std");
pub const Box = struct { left: i32, top: i32, right: i32, bottom: i32 };
pub const Edges = struct { x: f64, y: f64, dx: f64, dy: f64 };

fn snap(n: f64) ?i32 {
    if (!std.math.isFinite(n) or @abs(n) > 65536) return null;
    return @intFromFloat(@floor(n + 0.5));
}

pub fn snapped(input: Edges, clip: Box) ?Box {
    if (clip.left >= clip.right or clip.top >= clip.bottom) return null;
    const ax = snap(input.x) orelse return null;
    const bx = snap(input.x + input.dx) orelse return null;
    const ay = snap(input.y) orelse return null;
    const by = snap(input.y + input.dy) orelse return null;
    return .{
        .left = std.math.clamp(@min(ax, bx), clip.left, clip.right),
        .right = std.math.clamp(@max(ax, bx), clip.left, clip.right),
        .top = std.math.clamp(@min(ay, by), clip.top, clip.bottom),
        .bottom = std.math.clamp(@max(ay, by), clip.top, clip.bottom),
    };
}

pub fn closedRectangle(segments: anytype) ?Edges {
    if (segments.len != 5 or segments[0].command != .move or
        segments[1].command != .horizontal_relative or segments[2].command != .vertical_relative or
        segments[3].command != .horizontal_relative or
        (segments[4].command != .close and segments[4].command != .close_relative))
        return null;
    const x = segments[0].operands()[0];
    const y = segments[0].operands()[1];
    const w = segments[1].operands()[0];
    const h = segments[2].operands()[0];
    if (segments[3].operands()[0] != -w or w == 0 or h == 0) return null;
    return .{ .x = x, .y = y, .dx = w, .dy = h };
}

test "crisp edge snapping keeps signed partial visibility and stable half ties" {
    const clip: Box = .{ .left = 0, .top = 0, .right = 8, .bottom = 8 };
    try std.testing.expectEqual(Box{ .left = 0, .top = 2, .right = 3, .bottom = 8 }, snapped(.{ .x = -0.5, .y = 1.5, .dx = 3, .dy = 9 }, clip).?);
    try std.testing.expectEqual(Box{ .left = 0, .top = 2, .right = 3, .bottom = 8 }, snapped(.{ .x = 2.5, .y = 10.5, .dx = -3, .dy = -9 }, clip).?);
    try std.testing.expect(snapped(.{ .x = std.math.inf(f64), .y = 0, .dx = 3, .dy = 9 }, clip) == null);
}
