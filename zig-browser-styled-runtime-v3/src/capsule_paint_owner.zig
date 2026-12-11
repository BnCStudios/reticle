//! Recognition of one actual ordinary rounded fill at its paint-event seam.
//! The certificate is about opaque interior only, never exterior AA or
//! shadow paint, masks, device snaps, or the final framebuffer.
const std = @import("std");

pub const Rect = struct {
    l: i32,
    t: i32,
    r: i32,
    b: i32,
    fn valid(r: Rect) bool {
        return r.l < r.r and r.t < r.b;
    }
    fn contains(a: Rect, b: Rect) bool {
        return a.valid() and b.valid() and a.l <= b.l and a.t <= b.t and a.r >= b.r and a.b >= b.b;
    }
};

pub const Identity = struct {
    node: u32,
    box_id: u32,
};

pub const Candidate = struct {
    source: Identity,
    contour: Rect,
    radius: i32,

    /// Called at an actual authored no-hole ordinary rounded fill event.
    /// The inputs are the same used contour and color sent to the writer.
    pub fn capture(source: Identity, xywh: [4]f64, radii: [4][2]f64, rgba: [4]f32, ordinary: bool) ?Candidate {
        if (!ordinary or source.node == 0 or source.box_id != source.node or
            !std.meta.eql(rgba, [4]f32{ 1, 1, 1, 1 })) return null;
        for (xywh) |v| {
            if (!std.math.isFinite(v) or @abs(v) > 32768 or @trunc(v) != v) return null;
        }
        const x, const y, const w, const h = xywh;
        if (h < 4 or w < h or @mod(h, 2) != 0) return null;
        const r = h / 2;
        for (radii) |p| if (p[0] != r or p[1] != r) return null;
        return .{ .source = source, .radius = @intFromFloat(r), .contour = .{ .l = @intFromFloat(x), .t = @intFromFloat(y), .r = @intFromFloat(x + w), .b = @intFromFloat(y + h) } };
    }

    /// Clip is the actual serialized viewport clip in this scope, not
    /// computed from item dimensions. Root writers must prove no live group
    /// or independent clip and full cell coverage; this only proves interior.
    pub fn covers(c: Candidate, exact_root_clip: Rect, query: Rect) bool {
        if (!exact_root_clip.contains(query)) return false;
        const r: i64 = c.radius;
        const lo = @as(i64, c.contour.l) + r;
        const hi = @as(i64, c.contour.r) - r;
        const cy = @as(i64, c.contour.t) + r;
        for ([_]i64{ @as(i64, query.l) - 1, @as(i64, query.r) + 1 }) |x| for ([_]i64{ @as(i64, query.t) - 1, @as(i64, query.b) + 1 }) |y| {
            const dx = x - std.math.clamp(x, lo, hi);
            const dy = y - cy;
            // Keep squared distance in bounded coordinates, including
            // pathological query edges not encountered by normal layout.
            if (@abs(dx) >= r or @abs(dy) >= r or dx * dx + dy * dy >= r * r) return false;
        };
        return true;
    }
};

pub const ScopeTransition = enum { none, begin_group, end_group, begin_clip, end_clip };
pub const Cursor = struct {
    group: bool = false,
    clip: bool = false,
    previous: usize = 0,

    /// Follow exact event anchors; this accepts tied order as emitted and
    /// never sorts or repairs the stream. Pass actual native tags.
    pub fn visit(c: *Cursor, before_rect: usize, rect_count: usize, event: ScopeTransition) error{UnprovedCapsuleOwner}!void {
        if (before_rect < c.previous or before_rect > rect_count) return error.UnprovedCapsuleOwner;
        c.previous = before_rect;
        switch (event) {
            .none => {},
            .begin_group => {
                if (c.group or c.clip) return error.UnprovedCapsuleOwner;
                c.group = true;
            },
            .end_group => {
                if (!c.group or c.clip) return error.UnprovedCapsuleOwner;
                c.group = false;
            },
            .begin_clip => {
                if (c.clip or c.group) return error.UnprovedCapsuleOwner;
                c.clip = true;
            },
            .end_clip => {
                if (!c.clip or c.group) return error.UnprovedCapsuleOwner;
                c.clip = false;
            },
        }
    }

    pub fn root(c: Cursor) bool {
        return !c.group and !c.clip;
    }
};

test "ordinary authored capsule preserves used contour and exact source identity" {
    const radii: [4][2]f64 = @splat(.{ 20, 20 });
    const contour = [4]f64{ 583, 253, 241, 40 };
    const source: Identity = .{ .node = 932, .box_id = 932 };
    const white: [4]f32 = @splat(1);
    const candidate = Candidate.capture(source, contour, radii, white, true) orelse return error.ExpectedCandidate;
    try std.testing.expectEqual(source, candidate.source);
    try std.testing.expectEqual(Rect{ .l = 583, .t = 253, .r = 824, .b = 293 }, candidate.contour);
    const clip: Rect = .{ .l = 0, .t = 0, .r = 1280, .b = 800 };
    const query: Rect = .{ .l = 590, .t = 260, .r = 648, .b = 286 };
    try std.testing.expect(candidate.covers(clip, query));
    var narrow = clip;
    narrow.r = 647;
    try std.testing.expect(!candidate.covers(narrow, query));
    var shifted = query;
    shifted.l -= 5;
    try std.testing.expect(!candidate.covers(clip, shifted));
    try std.testing.expect(Candidate.capture(source, contour, radii, white, false) == null);
    try std.testing.expect(Candidate.capture(source, .{ 583, 253.5, 241, 40 }, radii, white, true) == null);
    try std.testing.expect(Candidate.capture(.{ .node = 932, .box_id = 934 }, contour, radii, white, true) == null);
    try std.testing.expect(Candidate.capture(source, contour, radii, .{ 1, 1, 1, 0.99 }, true) == null);
    var smaller = radii;
    smaller[1][0] = 19;
    try std.testing.expect(Candidate.capture(source, contour, smaller, white, true) == null);
}

test "cursor does not launder clips, group membership or reordered suffix anchors" {
    var order: Cursor = .{};
    try order.visit(0, 3, .none);
    try std.testing.expect(order.root());
    try order.visit(1, 3, .begin_group);
    try std.testing.expect(!order.root());
    try std.testing.expectError(error.UnprovedCapsuleOwner, order.visit(1, 3, .begin_clip));
    try order.visit(1, 3, .end_group);
    try order.visit(2, 3, .begin_clip);
    try std.testing.expect(!order.root());
    try order.visit(2, 3, .end_clip);
    try std.testing.expect(order.root());
    try std.testing.expectError(error.UnprovedCapsuleOwner, order.visit(1, 3, .none));
    try std.testing.expectError(error.UnprovedCapsuleOwner, order.visit(4, 3, .none));
    try std.testing.expectError(error.UnprovedCapsuleOwner, order.visit(2, 3, .end_group));
}
