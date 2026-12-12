//! Track the real opaque substrate under one final integer SVG tile.
//! Unknown or overlapping later ink invalidates; only an actual,
//! unclipped opaque occluder may establish a new known backdrop.
const std = @import("std");
const witness = @import("backdrop_witness.zig");
const hold = error.UnprovedWideStrokeBackdrop;
pub const Rect = witness.Rect;
pub const RGB = witness.RGB;

fn ordered(r: Rect) bool {
    return r.left < r.right and r.top < r.bottom;
}
fn overlaps(a: Rect, b: Rect) bool {
    return a.left < b.right and b.left < a.right and a.top < b.bottom and b.top < a.bottom;
}
pub fn contains(a: Rect, b: Rect) bool {
    return a.left <= b.left and a.top <= b.top and a.right >= b.right and a.bottom >= b.bottom;
}

pub const State = struct {
    aperture: Rect,
    known: ?RGB,
    local_depth: u8 = 0,

    pub fn push(s: *State, nonlinear: bool) !void {
        s.local_depth = std.math.add(u8, s.local_depth, 1) catch return hold;
        if (nonlinear) s.known = null;
    }
    pub fn pop(s: *State) !void {
        if (s.local_depth == 0) return hold;
        s.local_depth -= 1;
    }
    pub fn unknown(s: *State, touched: ?Rect) void {
        if (touched) |r| {
            if (ordered(r) and !overlaps(s.aperture, r)) return;
        }
        s.known = null;
    }
    pub fn coverOpaque(s: *State, core: Rect, envelope: Rect, rgb: RGB) void {
        if (s.local_depth == 0 and ordered(core) and ordered(envelope) and contains(envelope, core) and contains(core, s.aperture)) {
            s.known = rgb;
        } else s.unknown(envelope);
    }
    pub fn finish(s: *const State) !RGB {
        return if (s.local_depth != 0 or !ordered(s.aperture)) hold else if (s.known) |rgb| rgb else hold;
    }
};

pub fn interior(x: f64, y: f64, width: f64, height: f64, insets: [4]f64) ?Rect {
    for ([_]f64{ x, y, width, height } ++ insets) |v| if (!std.math.isFinite(v) or @abs(v) > 8190) return null;
    const left = @ceil(x + insets[0]);
    const top = @ceil(y + insets[1]);
    const right = @floor(x + width - insets[2]);
    const bottom = @floor(y + height - insets[3]);
    if (right <= left or bottom <= top) return null;
    return .{ .left = @intFromFloat(left), .top = @intFromFloat(top), .right = @intFromFloat(right), .bottom = @intFromFloat(bottom) };
}

test "rounded center strip establishes real prior; intersecting late ink and clipped covers do not" {
    const target: Rect = .{ .left = 30, .top = 5, .right = 46, .bottom = 21 };
    const safe = interior(0.40625, 0, 57.59375, 40, .{ 12, 1, 12, 1 }).?;
    const envelope: Rect = .{ .left = 0, .top = 0, .right = 58, .bottom = 40 };
    const dark: RGB = .{ 7, 13, 23 };
    var state: State = .{ .aperture = target, .known = null };
    state.coverOpaque(safe, envelope, dark);
    const earlier_title: Rect = .{ .left = 8, .top = 8, .right = 22, .bottom = 18 };
    state.unknown(earlier_title);
    try std.testing.expectEqual(dark, try state.finish());
    state.unknown(.{ .left = 45, .top = 20, .right = 48, .bottom = 21 });
    try std.testing.expectError(hold, state.finish());
    try state.push(false);
    state.coverOpaque(safe, envelope, dark);
    try state.pop();
    try std.testing.expectError(hold, state.finish());
    state.coverOpaque(safe, envelope, dark);
    try std.testing.expectEqual(dark, try state.finish());
    try state.push(true);
    try state.pop();
    try std.testing.expectError(hold, state.finish());
}
