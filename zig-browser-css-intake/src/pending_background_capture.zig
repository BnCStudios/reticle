//! Complete capture-local set of winning unresolved background consumers.
//! Scoped to one ordinary planner invocation, with no reusable result cache.
const std = @import("std");
const cascade = @import("cascade");
const witness = @import("background_placement_witness.zig");
const generated = @import("generated_background_debt.zig");
pub const Bound = witness.Rect64;
pub const GeneratedSlot = generated.Slot;
pub const GeneratedGeometry = generated.Geometry;

pub const Census = struct {
    const capacity = 24;
    const Slot = enum(u16) { principal, before, after };

    fn slotOf(slot: generated.Slot) Slot {
        return switch (slot) {
            .before => .before,
            .after => .after,
        };
    }

    const Row = struct {
        source: u16,
        slot: Slot,
        path_bytes: [512]u8 = undefined,
        path_len: u16,
        bound: ?Bound = null,
        generated_geometry: ?generated.Geometry = null,

        fn path(self: *const Row) []const u8 {
            return self.path_bytes[0..self.path_len];
        }
    };
    rows: [capacity]Row = undefined,
    count: usize = 0,
    certified: bool = false,

    fn enroll(raw: *anyopaque, source: u16, path: []const u8) bool {
        const self: *Census = @ptrCast(@alignCast(raw));
        return self.attach(source, .principal, path);
    }

    fn enrollGenerated(self: *Census, source: u16, slot: generated.Slot, path: []const u8) bool {
        return self.attach(source, slotOf(slot), path);
    }

    pub fn recordGenerated(self: *Census, source: u16, slot: GeneratedSlot, style: *const cascade.Style) !GeneratedGeometry {
        const decl = try generated.declaration(style);
        if (!self.enrollGenerated(source, slot, decl.path)) return error.UnprovedBackgroundImageRoute;
        for (self.rows[0..self.count]) |*row| {
            if (row.source != source or row.slot != slotOf(slot)) continue;
            if (row.generated_geometry) |known| {
                if (!std.meta.eql(known, decl.geometry)) return error.UnprovedBackgroundImageRoute;
            }
            row.generated_geometry = decl.geometry;
            return decl.geometry;
        }
        return error.UnprovedBackgroundImageRoute;
    }

    pub const Generated = struct { source: u16, slot: GeneratedSlot, declaration: generated.Declaration };

    pub fn generatedAt(self: *const Census, at: usize) ?Generated {
        if (self.certified or at >= self.count) return null;
        const row = &self.rows[at];
        const slot: GeneratedSlot = switch (row.slot) {
            .principal => return null,
            .before => .before,
            .after => .after,
        };
        return .{ .source = row.source, .slot = slot, .declaration = .{
            .path = row.path(),
            .geometry = row.generated_geometry orelse return null,
        } };
    }

    fn attach(self: *Census, source: u16, slot: Slot, path: []const u8) bool {
        if (self.certified or path.len > 512 or !cascade.StaticBackground.rootResourcePath(path)) return false;
        var at: usize = 0;
        while (at < self.count) : (at += 1) {
            const row = &self.rows[at];
            if (row.source > source or (row.source == source and @backingInt(row.slot) >= @backingInt(slot))) break;
        }
        if (at < self.count and self.rows[at].source == source and self.rows[at].slot == slot)
            return std.mem.eql(u8, self.rows[at].path(), path);
        if (self.count == capacity) return false;
        std.mem.copyBackwards(Row, self.rows[at + 1 .. self.count + 1], self.rows[at..self.count]);
        self.rows[at] = .{ .source = source, .slot = slot, .path_len = @intCast(path.len) };
        @memcpy(self.rows[at].path_bytes[0..path.len], path);
        self.count += 1;
        return true;
    }

    pub fn sink(self: *Census) cascade.PendingBackgroundSink {
        return .{ .ctx = self, .enroll = enroll };
    }

    /// Reconfirm a specialized native consumer's immediate paint rectangle
    /// belongs to the same final certified source and pseudo slot.
    pub fn provesGeneratedBound(self: *const Census, source: u16, slot: GeneratedSlot, paint: Bound) bool {
        if (!self.certified or paint.left >= paint.right or paint.top >= paint.bottom) return false;
        for (self.rows[0..self.count]) |*row| {
            if (row.source != source or row.slot != slotOf(slot) or row.generated_geometry == null) continue;
            const b = row.bound orelse return false;
            return b.left <= paint.left and b.top <= paint.top and b.right >= paint.right and b.bottom >= paint.bottom;
        }
        return false;
    }

    pub fn place(self: *Census, source: u16, path: []const u8, bound: Bound) bool {
        return self.placeFor(source, .principal, path, bound);
    }

    pub fn placeGenerated(self: *Census, result: generated.Result) bool {
        return self.placeFor(result.source, slotOf(result.slot), result.path, result.clipped_border);
    }

    fn placeFor(self: *Census, source: u16, slot: Slot, path: []const u8, bound: Bound) bool {
        if (self.certified) return false;
        for (self.rows[0..self.count]) |*row| if (row.source == source and row.slot == slot) {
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
        if (self.certified or at >= self.count or self.rows[at].slot != .principal or self.rows[at].bound != null) return null;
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
                const key: witness.Key = .{ .source = @fromBackingInt(@as(u32, other.source)), .fragment = @backingInt(other.slot), .layer = 0 };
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

test "a generated slot is distinct from its host, and one visible reuse still holds the route" {
    const outside: Bound = .{ .left = 0, .top = 900 * 64, .right = 50 * 64, .bottom = 960 * 64 };
    const inside: Bound = .{ .left = 0, .top = 20 * 64, .right = 50 * 64, .bottom = 70 * 64 };
    const viewport: Bound = .{ .left = 0, .top = 0, .right = 1280 * 64, .bottom = 800 * 64 };
    const route = "/art/icon.svg";
    var census: Census = .{};
    try std.testing.expect(census.enrollGenerated(32, .after, route));
    const hook = census.sink();
    try std.testing.expect(hook.enroll(hook.ctx, 32, route));
    try std.testing.expect(census.enrollGenerated(32, .before, route));
    try std.testing.expect(!census.enrollGenerated(32, .before, "/art/another.svg"));
    try std.testing.expect(census.unplaced(1) == null and census.unplaced(2) == null);
    try std.testing.expect(census.place(32, route, outside));
    try std.testing.expect(census.placeGenerated(.{ .source = 32, .slot = .before, .path = route, .clipped_border = outside }));
    try std.testing.expect(!census.certify(viewport));
    try std.testing.expect(census.placeGenerated(.{ .source = 32, .slot = .after, .path = route, .clipped_border = inside }));
    try std.testing.expect(!census.certify(viewport));
    var good: Census = .{};
    try std.testing.expect(good.enrollGenerated(32, .before, route));
    try std.testing.expect(good.enrollGenerated(32, .after, route));
    try std.testing.expect(good.placeGenerated(.{ .source = 32, .slot = .before, .path = route, .clipped_border = outside }));
    try std.testing.expect(good.placeGenerated(.{ .source = 32, .slot = .after, .path = route, .clipped_border = outside }));
    try std.testing.expect(good.certify(viewport));
    try std.testing.expect(!good.certify(viewport));
}
