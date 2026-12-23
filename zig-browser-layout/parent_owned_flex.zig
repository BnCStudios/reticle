//! Rebind a source-owned inner row to its used outer content width.
//! This is geometry-only. No CSS values, fetch, paint or action authority.
const std = @import("std");

pub const Error = error{ UnprovedAssignedFlex, StaleAssignedFlex };
pub const Source = struct {
    parent: u32,
    member: u32,

    pub fn init(parent: u32, member: u32) Error!Source {
        if (parent == 0 or member <= parent) return error.UnprovedAssignedFlex;
        return .{ .parent = parent, .member = member };
    }
};

pub const Basis = struct {
    source: Source,
    parent_content_64: u32,
    member_content_64: u32,

    pub fn bind(source: Source, actual_parent_px64: u32, actual_member_px64: u32, inset_px64: u32, cap_px64: u32) Error!Basis {
        _ = try Source.init(source.parent, source.member);
        if (actual_parent_px64 == 0 or actual_parent_px64 > cap_px64 or actual_member_px64 == 0 or
            @as(u64, actual_member_px64) + inset_px64 > actual_parent_px64)
            return error.UnprovedAssignedFlex;
        return .{ .source = source, .parent_content_64 = actual_parent_px64, .member_content_64 = actual_member_px64 };
    }

    pub fn retain(self: Basis, source: Source, final_parent_px64: u32, final_member_px64: u32) Error!void {
        if (!std.meta.eql(self.source, source) or self.parent_content_64 != final_parent_px64 or
            self.member_content_64 != final_member_px64)
            return error.StaleAssignedFlex;
    }
};

/// One native 1/64px resolution against an already definite content
/// width. It never supplies a percentage basis to an intrinsic trial.
pub fn percentBasis(definite_px64: u32, percent: u32, outer_inset_px64: u32, cap_px64: u32) Error!u32 {
    if (definite_px64 == 0 or definite_px64 > cap_px64 or percent > cap_px64 / 64)
        return error.UnprovedAssignedFlex;
    const result = (@as(u64, definite_px64) * percent) / 100;
    const inner = result -| outer_inset_px64;
    if (inner > cap_px64) return error.UnprovedAssignedFlex;
    return @intCast(inner);
}

test "the assigned row retains both real owners and a nonintegral percentage basis" {
    const s = try Source.init(4, 7);
    const w = try Basis.bind(s, 237 * 64, 177 * 64, 10 * 64, 32768 * 64);
    try w.retain(s, 237 * 64, 177 * 64);
    try std.testing.expectEqual(@as(u32, 88 * 64 + 32), try percentBasis(w.member_content_64, 50, 0, 32768 * 64));
    try std.testing.expectError(error.StaleAssignedFlex, w.retain(s, 238 * 64, 177 * 64));
    try std.testing.expectError(error.StaleAssignedFlex, w.retain(try Source.init(4, 8), 237 * 64, 177 * 64));
    try std.testing.expectError(error.UnprovedAssignedFlex, Basis.bind(s, 80 * 64, 72 * 64, 10 * 64, 32768 * 64));
}
