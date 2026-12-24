//! Coverage of the part of a pixel row between two straight edges, with Skia's
//! fixed-point rounding.
//!
//! Derived from Skia (SkScan_AAAPath.cpp), Copyright 2016 The Android Open
//! Source Project; see LICENSE.skia beside this package's sources.

const std = @import("std");
const aa_edge = @import("aa_edge.zig");

const Fixed = aa_edge.Fixed;
const one = aa_edge.one;
const mul = aa_edge.mul;
const floorInt = aa_edge.floorInt;
const ceilInt = aa_edge.ceilInt;
const fromInt = aa_edge.fromInt;

/// The widest row, in pixels.
pub const max_width = aa_edge.max_coordinate / 2 + 4;

pub const Trapezoid = struct {
    /// Where the edges meet the top (`u`) and the bottom (`l`) of the part.
    ul: Fixed,
    ur: Fixed,
    ll: Fixed,
    lr: Fixed,
    left_dy: Fixed,
    right_dy: Fixed,
    /// Coverage of a pixel that is inside for the height of this part.
    full: u8,
};

/// Hands the coverage to `out`:
/// - `single(x, alpha, full)`: one pixel, cut by one edge; still to be scaled by `full`.
/// - `pair(x, a, b, full)`: two pixels under an edge that crosses both.
/// - `covered(x0, x1, full)`: pixels that no edge cuts.
/// - `cells(x, alphas, full)`: pixels that any edge may cut.
pub fn draw(out: anytype, shape: Trapezoid) void {
    var t = shape;
    if (t.ul > t.ur) return;
    if (t.ll > t.lr) {
        t.ll = @divTrunc(@max(@min(t.ul, t.ll), @min(t.ur, t.lr)) +| @min(@max(t.ul, t.ll), @max(t.ur, t.lr)), 2);
        t.lr = t.ll;
    }
    if (t.ul == t.ur and t.ll == t.lr) return;
    if (t.ul > t.ll) std.mem.swap(Fixed, &t.ul, &t.ll);
    if (t.ur > t.lr) std.mem.swap(Fixed, &t.ur, &t.lr);

    const join_left = aa_edge.ceilFixed(t.ll);
    const join_right = aa_edge.floorFixed(t.ur);
    if (join_left > join_right) return wide(out, t);
    if (t.ul < join_left) switch (ceilInt(join_left - t.ul)) {
        1 => out.single(floorInt(t.ul), trapezoidAlpha(join_left - t.ul, join_left - t.ll), t.full),
        2 => {
            const first = join_left - one - t.ul;
            out.pair(floorInt(t.ul), triangleAlpha(first, t.left_dy), t.full -% triangleAlpha(t.ll - t.ul - first, t.left_dy), t.full);
        },
        else => {
            var side = t;
            side.ur = join_left;
            side.lr = join_left;
            side.right_dy = aa_edge.max_fixed;
            wide(out, side);
        },
    };
    if (join_left < join_right) out.covered(floorInt(join_left), floorInt(join_right), t.full);
    if (t.lr > join_right) switch (ceilInt(t.lr - join_right)) {
        1 => out.single(floorInt(join_right), trapezoidAlpha(t.ur - join_right, t.lr - join_right), t.full),
        2 => {
            const first = join_right + one - t.ur;
            out.pair(floorInt(join_right), t.full -% triangleAlpha(first, t.right_dy), triangleAlpha(t.lr - t.ur - first, t.right_dy), t.full);
        },
        else => {
            var side = t;
            side.ul = join_right;
            side.ll = join_right;
            side.left_dy = aa_edge.max_fixed;
            wide(out, side);
        },
    };
}

/// A part in which every pixel may be cut by an edge.
fn wide(out: anytype, t: Trapezoid) void {
    const start = floorInt(t.ul);
    const len: usize = @intCast(@max(0, ceilInt(t.lr) - start));
    if (len == 0) return;
    if (len == 1) return out.single(start, trapezoidAlpha(t.ur - t.ul, t.lr - t.ll), t.full);
    if (len > max_width) return;

    var buffer: [max_width]u8 = undefined;
    const alphas = buffer[0..len];
    @memset(alphas, t.full);

    const ul = floorInt(t.ul);
    const ll = ceilInt(t.ll);
    if (ul + 2 == ll) {
        const first = fromInt(ul) + one - t.ul;
        alphas[0] -|= t.full -% triangleAlpha(first, t.left_dy);
        alphas[1] -|= triangleAlpha(t.ll - t.ul - first, t.left_dy);
    } else if (ul < ll) {
        cutBelow(alphas[@intCast(ul - start)..], t.ul - fromInt(ul), t.ll - fromInt(ul), t.left_dy, t.full);
    }
    const ur = floorInt(t.ur);
    const lr = ceilInt(t.lr);
    if (ur + 2 == lr) {
        const first = fromInt(ur) + one - t.ur;
        alphas[len - 2] -|= triangleAlpha(first, t.right_dy);
        alphas[len - 1] -|= t.full -% triangleAlpha(t.lr - t.ur - first, t.right_dy);
    } else if (ur < lr) {
        cutAbove(alphas[@intCast(ur - start)..], t.ur - fromInt(ur), t.lr - fromInt(ur), t.right_dy, t.full);
    }
    out.cells(start, alphas, t.full);
}

fn low8(v: anytype) u8 {
    return @truncate(@as(u32, @bitCast(@as(i32, v))));
}

/// Coverage of a pixel row of height one between two widths.
fn trapezoidAlpha(l1: Fixed, l2: Fixed) u8 {
    return low8(@divTrunc(l1 +| l2, 2) >> 8);
}

/// Coverage of the right triangle with base `a` and height `a * b`.
fn triangleAlpha(a: Fixed, b: Fixed) u8 {
    return low8(((a >> 11) *% (a >> 11) *% (b >> 11)) >> 8);
}

/// `alpha` for a part of the row `height` high.
pub fn partOf(alpha: u8, height: Fixed) u8 {
    return low8((@as(i32, alpha) *% height +% one / 2) >> 16);
}

pub fn scaledBy(alpha: u8, full: u8) u8 {
    return @intCast((@as(u16, alpha) * full) >> 8);
}

/// Takes away what lies right of the line from (l, top) to (r, bottom).
fn cutAbove(alphas: []u8, l: Fixed, r: Fixed, dy: Fixed, full: u8) void {
    const n: usize = @intCast(@max(0, ceilInt(r)));
    if (n == 0 or n > alphas.len) return;
    if (n == 1) {
        alphas[0] -|= scaledBy(low8((2 * one - l - r) >> 9), full);
        return;
    }
    const first = one - l;
    const last = r - fromInt(@intCast(n - 1));
    const first_height = mul(first, dy);
    alphas[0] -|= low8(mul(first, first_height) >> 9);
    var height = first_height +| (dy >> 1);
    for (alphas[1 .. n - 1]) |*a| {
        a.* -|= low8(height >> 8);
        height +|= dy;
    }
    alphas[n - 1] -|= full -% triangleAlpha(last, dy);
}

/// Takes away what lies left of the line from (l, top) to (r, bottom).
fn cutBelow(alphas: []u8, l: Fixed, r: Fixed, dy: Fixed, full: u8) void {
    const n: usize = @intCast(@max(0, ceilInt(r)));
    if (n == 0 or n > alphas.len) return;
    if (n == 1) {
        alphas[0] -|= scaledBy(trapezoidAlpha(l, r), full);
        return;
    }
    const first = one - l;
    const last = r - fromInt(@intCast(n - 1));
    const last_height = mul(last, dy);
    alphas[n - 1] -|= low8(mul(last, last_height) >> 9);
    var height = last_height +| (dy >> 1);
    var i = n - 2;
    while (i > 0) : (i -= 1) {
        alphas[i] -|= low8(height >> 8);
        height +|= dy;
    }
    alphas[0] -|= full -% triangleAlpha(first, dy);
}
