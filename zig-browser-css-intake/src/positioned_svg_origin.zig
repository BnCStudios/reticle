//! Bounded used geometry handoff at the already admitted parented absolute
//! SVG stage. Coordinates are separate inputs recorded before flattening,
//! not reconstructed from a later Box. No clipping/compositing authority.
const std = @import("std");
pub const Rect = struct { x: i32, y: i32, width: u32, height: u32 };
pub const Rect64 = struct { x: i64, y: i64, width: u32, height: u32 };

pub const Fact = struct {
    child_id: u32,
    parent_id: u32,
    parent_layout: [4]u32,
    parent_vertical_64: ?[2]u32 = null,
    padding_y_64: ?u32 = null,
    default_svg_clip: bool = false,
    padding_origin: [2]i32,
    used_inset: [2]i32,
    detached_origin: [2]i32,
    used_size: [2]u32,

    /// This is a signed *geometric* host aperture, not the effective clip.
    /// The consumer must still prove its ordinary rendered source, clip,
    /// ancestor transforms and effect scope before using it as paint.
    pub fn aperture(f: Fact, scroll_y: u32) ?Rect {
        if (f.padding_y_64 != null) return null;
        const x = @as(i64, f.padding_origin[0]) + f.used_inset[0] + f.detached_origin[0];
        const y = @as(i64, f.padding_origin[1]) + f.used_inset[1] + f.detached_origin[1] - scroll_y;
        return .{
            .x = std.math.cast(i32, x) orelse return null,
            .y = std.math.cast(i32, y) orelse return null,
            .width = f.used_size[0],
            .height = f.used_size[1],
        };
    }

    pub fn aperture64(f: Fact, scroll_y: u32) ?Rect64 {
        const x = @as(i64, f.padding_origin[0]) + f.used_inset[0] + f.detached_origin[0];
        const dy = @as(i64, f.used_inset[1]) + f.detached_origin[1] - scroll_y;
        return .{
            .x = x * 64,
            .y = (if (f.padding_y_64) |v| @as(i64, v) else @as(i64, f.padding_origin[1]) * 64) + dy * 64,
            .width = std.math.mul(u32, f.used_size[0], 64) catch return null,
            .height = std.math.mul(u32, f.used_size[1], 64) catch return null,
        };
    }

    pub fn agrees64(f: Fact, x: u32, y: u32, width: u32, height: u32) bool {
        const r = f.aperture64(0) orelse return false;
        return r.x == x and r.y == y and r.width == width and r.height == height;
    }

    pub fn agrees(f: Fact, x: u32, y: u32, width: u32, height: u32) bool {
        const r = f.aperture(0) orelse return false;
        return r.x == (std.math.cast(i32, x) orelse return false) and
            r.y == (std.math.cast(i32, y) orelse return false) and
            width == r.width and height == r.height;
    }
};

pub const Store = struct {
    items: [8]Fact = undefined,
    len: u8 = 0,
    unavailable: bool = false,

    pub fn put(s: *Store, f: Fact) void {
        if (s.unavailable) return;
        if (s.len == s.items.len or f.child_id == 0 or f.parent_id == 0 or f.parent_id >= f.child_id or
            f.used_size[0] == 0 or f.used_size[1] == 0)
        {
            s.unavailable = true;
            return;
        }
        for (s.items[0..s.len]) |old| if (old.child_id == f.child_id) {
            s.unavailable = true;
            return;
        };
        s.items[s.len] = f;
        s.len += 1;
    }

    pub fn find(s: *const Store, child_id: u32) ?Fact {
        if (s.unavailable) return null;
        for (s.items[0..s.len]) |f| if (f.child_id == child_id) return f;
        return null;
    }
};

test "retained signed local and detached origins are independent of host geometry" {
    const f: Fact = .{ .child_id = 7, .parent_id = 6, .parent_layout = .{ 10, 12, 40, 24 }, .padding_origin = .{ 10, 12 }, .used_inset = .{ 37, 21 }, .detached_origin = .{ 0, 0 }, .used_size = .{ 5, 5 } };
    try std.testing.expectEqual(Rect{ .x = 47, .y = -7, .width = 5, .height = 5 }, f.aperture(40).?);
    try std.testing.expect(f.agrees(47, 33, 5, 5));
    try std.testing.expect(!f.agrees(47, 34, 5, 5));
    var store: Store = .{};
    store.put(f);
    try std.testing.expectEqual(f, store.find(7).?);
    store.put(f);
    try std.testing.expect(store.find(7) == null);
}

test "fractional padding phase never falls through to integer aperture" {
    const f: Fact = .{
        .child_id = 7,
        .parent_id = 6,
        .parent_layout = .{ 10, 49, 40, 25 },
        .parent_vertical_64 = .{ 3194, 1536 },
        .padding_y_64 = 3194,
        .padding_origin = .{ 10, 49 },
        .used_inset = .{ 37, 21 },
        .detached_origin = .{ 0, 0 },
        .used_size = .{ 5, 5 },
    };
    try std.testing.expect(f.aperture(0) == null);
    try std.testing.expect(f.agrees64(3008, 4538, 320, 320));
    try std.testing.expect(!f.agrees64(3008, 4537, 320, 320));
    try std.testing.expectEqual(Rect64{ .x = 3008, .y = -6, .width = 320, .height = 320 }, f.aperture64(71).?);
}
