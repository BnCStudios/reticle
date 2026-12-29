//! Sine, cosine and tangent in plain arithmetic, so that a picture has the same
//! bytes on every target. `@sin` and its relatives call whichever libm is linked.
//!
//! Derived from musl (sinf.c, cosf.c, tanf.c, __rem_pio2f.c and their kernels) as
//! Zig's compiler-rt ports it, Copyright 2005-2020 Rich Felker, et al. and 1993,
//! 2004 Sun Microsystems, Inc.; see LICENSE.musl beside this file.
//!
//! Arguments of 2^28 * pi/2 and above are first reduced by the remainder of a
//! double turn, which is exact but not accurate.

const std = @import("std");

const pi = std.math.pi;

pub fn sin(x: f32) f32 {
    const ix = magnitude(x);
    const negative = std.math.signbit(x);
    const wide: f64 = x;
    if (ix <= 0x3f490fda) return if (ix < 0x39800000) x else sinKernel(wide); // |x| <= pi/4
    if (ix <= 0x407b53d1) { // |x| <= 5 pi/4
        if (ix <= 0x4016cbe3) return if (negative) -cosKernel(wide + pi / 2.0) else cosKernel(wide - pi / 2.0);
        return sinKernel(if (negative) -(wide + pi) else -(wide - pi));
    }
    if (ix <= 0x40e231d5) { // |x| <= 9 pi/4
        if (ix <= 0x40afeddf) return if (negative) cosKernel(wide + 3.0 * pi / 2.0) else -cosKernel(wide - 3.0 * pi / 2.0);
        return sinKernel(if (negative) wide + 2.0 * pi else wide - 2.0 * pi);
    }
    if (ix >= 0x7f800000) return std.math.nan(f32);
    const r = reduce(wide, ix);
    return switch (r.quadrant) {
        0 => sinKernel(r.rest),
        1 => cosKernel(r.rest),
        2 => sinKernel(-r.rest),
        3 => -cosKernel(r.rest),
    };
}

pub fn cos(x: f32) f32 {
    const ix = magnitude(x);
    const negative = std.math.signbit(x);
    const wide: f64 = x;
    if (ix <= 0x3f490fda) return if (ix < 0x39800000) 1.0 else cosKernel(wide); // |x| <= pi/4
    if (ix <= 0x407b53d1) { // |x| <= 5 pi/4
        if (ix > 0x4016cbe3) return -cosKernel(if (negative) wide + pi else wide - pi);
        return sinKernel(if (negative) wide + pi / 2.0 else pi / 2.0 - wide);
    }
    if (ix <= 0x40e231d5) { // |x| <= 9 pi/4
        if (ix > 0x40afeddf) return cosKernel(if (negative) wide + 2.0 * pi else wide - 2.0 * pi);
        return sinKernel(if (negative) -wide - 3.0 * pi / 2.0 else wide - 3.0 * pi / 2.0);
    }
    if (ix >= 0x7f800000) return std.math.nan(f32);
    const r = reduce(wide, ix);
    return switch (r.quadrant) {
        0 => cosKernel(r.rest),
        1 => sinKernel(-r.rest),
        2 => -cosKernel(r.rest),
        3 => sinKernel(r.rest),
    };
}

pub fn tan(x: f32) f32 {
    const ix = magnitude(x);
    const negative = std.math.signbit(x);
    const wide: f64 = x;
    if (ix <= 0x3f490fda) return if (ix < 0x39800000) x else tanKernel(wide, false); // |x| <= pi/4
    if (ix <= 0x407b53d1) { // |x| <= 5 pi/4
        if (ix <= 0x4016cbe3) return tanKernel(if (negative) wide + pi / 2.0 else wide - pi / 2.0, true);
        return tanKernel(if (negative) wide + pi else wide - pi, false);
    }
    if (ix <= 0x40e231d5) { // |x| <= 9 pi/4
        if (ix <= 0x40afeddf) return tanKernel(if (negative) wide + 3.0 * pi / 2.0 else wide - 3.0 * pi / 2.0, true);
        return tanKernel(if (negative) wide + 2.0 * pi else wide - 2.0 * pi, false);
    }
    if (ix >= 0x7f800000) return std.math.nan(f32);
    const r = reduce(wide, ix);
    return tanKernel(r.rest, r.quadrant & 1 != 0);
}

fn magnitude(x: f32) u32 {
    return @as(u32, @bitCast(x)) & 0x7fffffff;
}

const Reduced = struct { quadrant: u2, rest: f64 };

/// `x` as a number of quarter turns and a rest within pi/4 of zero.
fn reduce(x: f64, ix: u32) Reduced {
    const to_integer = 1.5 / std.math.floatEps(f64);
    const two_over_pi = 6.36619772367581382433e-01;
    const half_pi_high = 1.57079631090164184570e+00;
    const half_pi_low = 1.58932547735281966916e-08;

    const angle = if (ix < 0x4dc90fdb) x else @mod(x, 2.0 * pi);
    var turns = angle * two_over_pi + to_integer - to_integer;
    var rest = angle - turns * half_pi_high - turns * half_pi_low;
    if (rest < -@as(f64, 0x1.921fb6p-1)) {
        turns -= 1;
        rest = angle - turns * half_pi_high - turns * half_pi_low;
    } else if (rest > @as(f64, 0x1.921fb6p-1)) {
        turns += 1;
        rest = angle - turns * half_pi_high - turns * half_pi_low;
    }
    const whole: i32 = @intFromFloat(turns);
    return .{ .quadrant = @truncate(@as(u32, @bitCast(whole))), .rest = rest };
}

fn sinKernel(x: f64) f32 {
    const s1 = -0x15555554cbac77.0p-55;
    const s2 = 0x111110896efbb2.0p-59;
    const s3 = -0x1a00f9e2cae774.0p-65;
    const s4 = 0x16cd878c3b46a7.0p-71;

    const z = x * x;
    const w = z * z;
    const r = s3 + z * s4;
    const s = z * x;
    return @floatCast((x + s * (s1 + z * s2)) + s * w * r);
}

fn cosKernel(x: f64) f32 {
    const c0 = -0x1ffffffd0c5e81.0p-54;
    const c1 = 0x155553e1053a42.0p-57;
    const c2 = -0x16c087e80f1e27.0p-62;
    const c3 = 0x199342e0ee5069.0p-68;

    const z = x * x;
    const w = z * z;
    const r = c2 + z * c3;
    return @floatCast(((1.0 + z * c0) + w * c1) + (w * z) * r);
}

fn tanKernel(x: f64, odd: bool) f32 {
    const t0 = 0x15554d3418c99f.0p-54;
    const t1 = 0x1112fd38999f72.0p-55;
    const t2 = 0x1b54c91d865afe.0p-57;
    const t3 = 0x191df3908c33ce.0p-58;
    const t4 = 0x185dadfcecf44e.0p-61;
    const t5 = 0x1362b9bf971bcd.0p-59;

    const z = x * x;
    const r = t4 + z * t5;
    const t = t2 + z * t3;
    const w = z * z;
    const s = z * x;
    const u = t0 + z * t1;
    const value = (x + s * u) + (s * w) * (t + w * r);
    return @floatCast(if (odd) -1.0 / value else value);
}
