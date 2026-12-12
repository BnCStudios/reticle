//! A mixed preferred inline size is only a flex sizing input once the
//! layout pass can supply its own parent's *content box*. These terms do
//! not carry a computed width across a reflow or change selector authority.
const std = @import("std");

const scale = 64;
const max_inline_64 = 32768 * scale;
pub const Error = error{ UnprovedFlexInlineOwner, UnsupportedFlexInlineSize, StaleFlexReflow };

pub const Source = struct {
    parent: u32,
    member: u32,

    pub fn valid(self: Source) bool {
        return self.parent != 0 and self.member > self.parent;
    }
};

pub const Basis = struct {
    source: Source,
    // The host supplies a definite content width; neither its border box,
    // viewport nor a cyclic intrinsic trial can stand in for this value.
    content_inline_64: ?u32,
};

pub const Term = struct {
    px: f64,
    percent: f64,

    pub fn resolve(self: Term, content_inline_64: u32) Error!u32 {
        if (content_inline_64 > max_inline_64 or !std.math.isFinite(self.px) or
            !std.math.isFinite(self.percent) or @abs(self.px) > 32768 or @abs(self.percent) > 32768)
            return error.UnsupportedFlexInlineSize;
        const exact = self.px * scale + self.percent / 100 * @as(f64, @floatFromInt(content_inline_64));
        if (!std.math.isFinite(exact) or exact > max_inline_64) return error.UnsupportedFlexInlineSize;
        // Sizing properties are nonnegative. Quantization happens only after
        // addition, in the existing native 1/64 px layout coordinate space.
        return @intFromFloat(@floor(@max(0, exact)));
    }
};

pub const Constraint = union(enum) { auto, unbounded, term: Term };
pub const Sizing = enum { content_box, border_box };

pub const Recipe = struct {
    source: Source,
    preferred: Term,
    min: Constraint = .auto,
    max: Constraint = .unbounded,
    sizing: Sizing = .content_box,

    pub fn materialize(self: Recipe, basis: Basis, inline_decoration_64: u32) Error!Resolved {
        if (!self.source.valid() or !std.meta.eql(self.source, basis.source)) return error.UnprovedFlexInlineOwner;
        const containing = basis.content_inline_64 orelse return error.UnprovedFlexInlineOwner;
        if (inline_decoration_64 > max_inline_64) return error.UnsupportedFlexInlineSize;
        const inset = if (self.sizing == .border_box) inline_decoration_64 else 0;
        const preferred = (try self.preferred.resolve(containing)) -| inset;
        if (preferred > max_inline_64 - inline_decoration_64) return error.UnsupportedFlexInlineSize;
        return .{
            .source = self.source,
            .parent_content_inline_64 = containing,
            .preferred = preferred,
            .min = switch (self.min) {
                .term => |term| (try term.resolve(containing)) -| inset,
                .auto => null,
                .unbounded => return error.UnsupportedFlexInlineSize,
            },
            .max = switch (self.max) {
                .term => |term| (try term.resolve(containing)) -| inset,
                .unbounded => null,
                .auto => return error.UnsupportedFlexInlineSize,
            },
            .decoration = inline_decoration_64,
        };
    }
};

pub const Limits = struct { min: u32, max: u32 };

pub const Resolved = struct {
    source: Source,
    parent_content_inline_64: u32,
    preferred: u32,
    min: ?u32,
    max: ?u32,
    decoration: u32,

    /// The returned values are CSS content-box sizes. Keep the preferred
    /// size by itself as the flex base; apply min/max in the solver, not in
    /// CSS compute. A replaced caller must use its own AutoMinimum policy.
    pub fn nonReplacedLimits(self: Resolved, measured_min_content: ?u32) Error!Limits {
        const max = self.max orelse max_inline_64 - self.decoration;
        const min = if (self.min) |authored| authored else @min(max, @min(self.preferred, measured_min_content orelse return error.UnprovedFlexInlineOwner));
        if (min > max_inline_64 - self.decoration or max > max_inline_64 - self.decoration)
            return error.UnsupportedFlexInlineSize;
        return .{ .min = min, .max = @max(min, max) };
    }

    pub fn ownRemeasure(self: Resolved, material: Source, after_flex_content_inline_64: u32) Error!Reflow {
        if (!self.source.valid() or !std.meta.eql(self.source, material)) return error.UnprovedFlexInlineOwner;
        if (after_flex_content_inline_64 > max_inline_64 - self.decoration)
            return error.UnsupportedFlexInlineSize;
        return .{
            .source = material,
            .parent_content_inline_64 = self.parent_content_inline_64,
            .content_inline_64 = after_flex_content_inline_64,
        };
    }
};

pub const Reflow = struct {
    source: Source,
    parent_content_inline_64: u32,
    content_inline_64: u32,

    /// The post-reflow solve may change cross size, but it cannot retain
    /// stale line boxes, intrinsic images or hit geometry after an inline
    /// change. Recompute rather than publish that mixed generation.
    pub fn verify(self: Reflow, observed: Source, parent_after: u32, child_after: u32) Error!void {
        if (!std.meta.eql(self.source, observed) or self.parent_content_inline_64 != parent_after or
            self.content_inline_64 != child_after)
            return error.StaleFlexReflow;
    }
};

test "same real parent drives authored basis and retains separately solved child width" {
    const s: Source = .{ .parent = 6, .member = 8 };
    const sizing: Recipe = .{ .source = s, .preferred = .{ .px = -6, .percent = 50 } };
    const basis: Basis = .{ .source = s, .content_inline_64 = 1232 * scale };
    const real = try sizing.materialize(basis, 0);
    try std.testing.expectEqual(@as(u32, 610 * scale), real.preferred);
    try std.testing.expectEqual(@as(u32, 44 * scale), (try real.nonReplacedLimits(44 * scale)).min);
    try std.testing.expectError(error.UnprovedFlexInlineOwner, real.nonReplacedLimits(null));
    const reflow = try real.ownRemeasure(s, 590 * scale);
    try reflow.verify(s, 1232 * scale, 590 * scale);
    try std.testing.expectError(error.StaleFlexReflow, reflow.verify(s, 1232 * scale, 610 * scale));
    try std.testing.expectError(error.UnprovedFlexInlineOwner, sizing.materialize(.{ .source = s, .content_inline_64 = null }, 0));
    try std.testing.expectError(error.UnprovedFlexInlineOwner, sizing.materialize(.{ .source = .{ .parent = 6, .member = 9 }, .content_inline_64 = 1232 * scale }, 0));
}

test "measured min/max cannot be folded into flex base and width uses right box" {
    const s: Source = .{ .parent = 4, .member = 7 };
    const sizing: Recipe = .{
        .source = s,
        .preferred = .{ .px = -3, .percent = 50 },
        .min = .{ .term = .{ .px = 60, .percent = 0 } },
        .max = .{ .term = .{ .px = 51, .percent = 0 } },
        .sizing = .border_box,
    };
    const real = try sizing.materialize(.{ .source = s, .content_inline_64 = 111 * scale }, 10 * scale);
    try std.testing.expectEqual(@as(u32, 42 * scale + 32), real.preferred);
    try std.testing.expectEqual(Limits{ .min = 50 * scale, .max = 50 * scale }, try real.nonReplacedLimits(null));
    try std.testing.expectEqual(@as(u32, 0), try (Term{ .px = -3, .percent = 50 }).resolve(2 * scale));
    try std.testing.expectError(error.UnsupportedFlexInlineSize, (Term{ .px = -3, .percent = std.math.nan(f64) }).resolve(2 * scale));
}
