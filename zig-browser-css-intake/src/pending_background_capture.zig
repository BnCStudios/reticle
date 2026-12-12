//! Complete capture-local set of winning unresolved background consumers.
//! Scoped to one ordinary planner invocation, with no reusable result cache.
const std = @import("std");
const cascade = @import("cascade");
const witness = @import("background_placement_witness.zig");
pub const Bound = witness.Rect64;

pub const Census = struct {
    const capacity = 24;
    const Row = struct {
        source: u16,
        path_bytes: [512]u8 = undefined,
        path_len: u16,
        bound: ?Bound = null,

        fn path(self: *const Row) []const u8 {
            return self.path_bytes[0..self.path_len];
        }
    };
    rows: [capacity]Row = undefined,
    count: usize = 0,
    certified: bool = false,

    fn enroll(raw: *anyopaque, source: u16, path: []const u8) bool {
        const self: *Census = @ptrCast(@alignCast(raw));
        if (self.certified or !cascade.StaticBackground.rootResourcePath(path)) return false;
        var at: usize = 0;
        while (at < self.count and self.rows[at].source < source) : (at += 1) {}
        if (at < self.count and self.rows[at].source == source)
            return std.mem.eql(u8, self.rows[at].path(), path);
        if (self.count == capacity) return false;
        std.mem.copyBackwards(Row, self.rows[at + 1 .. self.count + 1], self.rows[at..self.count]);
        self.rows[at] = .{ .source = source, .path_len = @intCast(path.len) };
        @memcpy(self.rows[at].path_bytes[0..path.len], path);
        self.count += 1;
        return true;
    }

    pub fn sink(self: *Census) cascade.PendingBackgroundSink {
        return .{ .ctx = self, .enroll = enroll };
    }

    pub fn place(self: *Census, source: u16, path: []const u8, bound: Bound) bool {
        if (self.certified) return false;
        for (self.rows[0..self.count]) |*row| if (row.source == source) {
            if (row.bound != null or !std.mem.eql(u8, row.path(), path)) return false;
            row.bound = bound;
            return true;
        };
        return false;
    }

    // A source-owned subtree can place a real winning consumer without
    // creating an extra ordinary plan. This only reports original unplaced
    // census rows; it adds neither a route nor a new resource answer.
    pub fn unplaced(self: *const Census, at: usize) ?struct { source: u16, path: []const u8 } {
        if (self.certified or at >= self.count or self.rows[at].bound != null) return null;
        return .{ .source = self.rows[at].source, .path = self.rows[at].path() };
    }

    pub fn certify(self: *Census, viewport: Bound) bool {
        if (self.certified) return false;
        const frame: witness.Frame = .{ .revision = @fromBackingInt(@as(u64, 1)), .mode = .initial_unscrolled, .viewport = viewport };
        var used: [capacity]bool = @splat(false);
        var expected: [capacity]witness.Key = undefined;
        var placed: [capacity]witness.Placement = undefined;
        for (self.rows[0..self.count], 0..) |*root, ri| {
            if (used[ri]) continue;
            const route: witness.Route = @fromBackingInt(@as(u32, @intCast(ri + 1)));
            var n: usize = 0;
            for (self.rows[ri..self.count], ri..) |*other, oi| {
                if (!std.mem.eql(u8, root.path(), other.path())) continue;
                const key: witness.Key = .{ .source = @fromBackingInt(@as(u32, other.source)), .fragment = 0, .layer = 0 };
                expected[n] = key;
                placed[n] = .{ .frame = frame, .route = route, .consumer = key, .extent = .{ .ordinary_clipped_border_upper_bound = other.bound orelse return false } };
                n += 1;
                used[oi] = true;
            }
            _ = witness.prove(.{ .frame = frame, .route = route, .expected = expected[0..n], .final = placed[0..n] }) catch return false;
        }
        self.certified = true;
        return true;
    }
};

pub fn safeChainStyle(style: cascade.Style) bool {
    return (style.position orelse .static) == .static and style.transform == null and style.translate == null and
        (style.overflow_x orelse .visible) == .visible and (style.overflow_y orelse .visible) == .visible and
        (style.filter == null or style.filter.? == .none) and
        (style.backdrop_filter == null or style.backdrop_filter.? == .none) and
        (style.mix_blend_mode orelse .normal) == .normal and (style.isolation orelse .auto) == .auto and
        (style.opacity orelse 1) == 1 and style.clip == null and style.clip_path == null and
        !style.hasColumns() and style.contain == null and style.content_visibility == null and style.animation_effect == null;
}
