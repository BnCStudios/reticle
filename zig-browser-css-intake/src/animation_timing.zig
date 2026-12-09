//! Stateless linear timing for one CSS animation effect on a forward clock.
//! Implements the relevant subset of Web Animations Level 1 §§ 4.5, 4.8,
//! 4.9: iteration start and end delay are zero, rate is +1. Time units are
//! caller-defined and must agree. No CSS parsing, easing beyond linear,
//! property interpolation, ticking, events, compositing or Web Animations API.
const std = @import("std");

pub const Phase = enum { before, active, after };
pub const Fill = enum { none, forwards, backwards, both };
pub const Direction = enum { normal, reverse, alternate, alternate_reverse };
pub const Iterations = union(enum) { finite: f64, infinite };
pub const Iteration = union(enum) { index: u64, infinite };
pub const Error = error{ InvalidTiming, TimingLimit };

pub const Options = struct {
    duration: f64,
    delay: f64 = 0,
    iterations: Iterations = .{ .finite = 1 },
    fill: Fill = .none,
    direction: Direction = .normal,
};

pub const Effect = struct {
    /// Zero-based iteration. The zero-duration infinite after-fill has an
    /// infinite iteration, for which alternating directions go forwards.
    iteration: Iteration,
    /// Directed linear progress in [0,1].
    progress: f64,
};

pub const Sample = struct {
    phase: Phase,
    effect: ?Effect = null,
};

/// Reject iteration numbers beyond binary64's exact parity rather than
/// silently giving an alternating animation the wrong direction.
const max_exact_index: f64 = 9_007_199_254_740_991;

pub fn sample(options: Options, local_time: f64) Error!Sample {
    if (!std.math.isFinite(local_time) or !std.math.isFinite(options.duration) or
        !std.math.isFinite(options.delay) or options.duration < 0) return error.InvalidTiming;
    const count: ?f64 = switch (options.iterations) {
        .finite => |n| n,
        .infinite => null,
    };
    if (count) |n| {
        if (!std.math.isFinite(n) or n < 0) return error.InvalidTiming;
    }
    const active_duration: ?f64 = if (options.duration == 0)
        0
    else if (count) |n|
        options.duration * n
    else
        null;
    const raw_end: ?f64 = if (active_duration) |duration| end: {
        if (!std.math.isFinite(duration)) return error.TimingLimit;
        const end = options.delay + duration;
        if (!std.math.isFinite(end)) return error.TimingLimit;
        break :end end;
    } else null;

    // For a forward clock the finite effect's start/end boundaries are
    // never below zero. In particular, a negative delay may put the effect
    // partway through its first iteration at local time zero.
    const phase: Phase = if (local_time < @max(0, options.delay))
        .before
    else if (raw_end != null and local_time >= @max(0, raw_end.?))
        .after
    else
        .active;
    const fills = switch (phase) {
        .before => options.fill == .backwards or options.fill == .both,
        .active => true,
        .after => options.fill == .forwards or options.fill == .both,
    };
    if (!fills) return .{ .phase = phase };

    const overall: ?f64 = if (phase == .after)
        // Derive the end directly from the authored count rather than
        // multiply and divide a fractional count at the same boundary.
        count
    else if (options.duration == 0 or local_time <= options.delay)
        0
    else
        (@max(0, local_time - options.delay) / options.duration);
    const effect: Effect = if (overall) |progress| e: {
        if (!std.math.isFinite(progress) or progress > max_exact_index) return error.TimingLimit;
        const whole = @floor(progress);
        var fraction = progress - whole;
        var iteration: u64 = @intFromFloat(whole);
        if (phase == .after and fraction == 0 and iteration != 0) {
            // Hold the preceding iteration's endpoint at the exact finite
            // active end. An internal boundary starts the next iteration.
            iteration -= 1;
            fraction = 1;
        }
        break :e .{ .iteration = .{ .index = iteration }, .progress = directed(options.direction, iteration, fraction) };
    } else .{
        // Only zero-duration infinite effects have a finite after phase.
        // Web Animations §4.9.1 explicitly chooses forwards for an infinite
        // iteration under either alternating direction. Chromium 158 returns
        // progress 0 for alternate-reverse in this case instead of 1.
        .iteration = .infinite,
        .progress = if (options.direction == .reverse) 0 else 1,
    };
    return .{ .phase = phase, .effect = effect };
}

fn directed(direction: Direction, iteration: u64, progress: f64) f64 {
    const reversed = switch (direction) {
        .normal => false,
        .reverse => true,
        .alternate => (iteration & 1) != 0,
        .alternate_reverse => (iteration & 1) == 0,
    };
    return if (reversed) 1 - progress else progress;
}

fn expectSample(actual: Sample, phase: Phase, iteration: u64, progress: f64) !void {
    try std.testing.expectEqual(phase, actual.phase);
    try std.testing.expectEqual(Iteration{ .index = iteration }, actual.effect.?.iteration);
    try std.testing.expectApproxEqAbs(progress, actual.effect.?.progress, 1e-13);
}

test "internal exact boundary starts next iteration; finite filled end holds preceding endpoint" {
    const opts: Options = .{ .duration = 1000, .delay = 200, .iterations = .{ .finite = 3 }, .fill = .both };
    try expectSample(try sample(opts, 199), .before, 0, 0);
    try expectSample(try sample(opts, 200), .active, 0, 0);
    try expectSample(try sample(opts, 1199.5), .active, 0, 0.9995);
    try expectSample(try sample(opts, 1200), .active, 1, 0);
    try expectSample(try sample(opts, 3200), .after, 2, 1);
    try expectSample(try sample(opts, 5_000), .after, 2, 1);
}

test "negative delay and an already exhausted effect retain direction and fill" {
    var opts: Options = .{ .duration = 1000, .delay = -1500, .iterations = .{ .finite = 2 }, .direction = .alternate, .fill = .both };
    try expectSample(try sample(opts, -250), .before, 1, 0.75);
    try expectSample(try sample(opts, 0), .active, 1, 0.5);
    try expectSample(try sample(opts, 500), .after, 1, 0);
    opts.delay = -2200;
    try expectSample(try sample(opts, 0), .after, 1, 0);
}

test "alternating direction and fractional final iteration" {
    var opts: Options = .{ .duration = 100, .iterations = .{ .finite = 2.25 }, .direction = .alternate, .fill = .forwards };
    try expectSample(try sample(opts, 100), .active, 1, 1);
    try expectSample(try sample(opts, 125), .active, 1, 0.75);
    try expectSample(try sample(opts, 225), .after, 2, 0.25);
    opts.direction = .alternate_reverse;
    try expectSample(try sample(opts, 0), .active, 0, 1);
    try expectSample(try sample(opts, 100), .active, 1, 0);
    try expectSample(try sample(opts, 225), .after, 2, 0.75);
}

test "zero duration, zero iterations and the zero-duration infinite endpoint" {
    var opts: Options = .{ .duration = 0, .delay = 50, .iterations = .{ .finite = 2.25 }, .fill = .both };
    try expectSample(try sample(opts, 49), .before, 0, 0);
    try expectSample(try sample(opts, 50), .after, 2, 0.25);
    opts.iterations = .{ .finite = 0 };
    try expectSample(try sample(opts, 50), .after, 0, 0);
    opts.iterations = .infinite;
    opts.direction = .alternate_reverse;
    const filled = try sample(opts, 50);
    try std.testing.expectEqual(Phase.after, filled.phase);
    try std.testing.expectEqual(Iteration.infinite, filled.effect.?.iteration);
    try std.testing.expectEqual(@as(f64, 1), filled.effect.?.progress);
    opts.direction = .reverse;
    try std.testing.expectEqual(@as(f64, 0), (try sample(opts, 50)).effect.?.progress);
}

test "infinite repeat and fill none/forwards/backwards" {
    const repeating: Options = .{ .duration = 4, .delay = 1, .iterations = .infinite, .direction = .alternate };
    try std.testing.expectEqual(Sample{ .phase = .before }, try sample(repeating, 0));
    try expectSample(try sample(repeating, 14), .active, 3, 0.75);
    try expectSample(try sample(repeating, 4_000_002), .active, 1_000_000, 0.25);
    const cases = [_]struct { Fill, bool, bool }{
        .{ .none, false, false }, .{ .forwards, false, true }, .{ .backwards, true, false }, .{ .both, true, true },
    };
    for (cases) |row| {
        const opts: Options = .{ .duration = 2, .delay = 1, .fill = row[0] };
        try std.testing.expectEqual(row[1], (try sample(opts, 0)).effect != null);
        try std.testing.expectEqual(row[2], (try sample(opts, 3)).effect != null);
    }
}

test "invalid and overflowing timing input stays explicit" {
    try std.testing.expectError(error.InvalidTiming, sample(.{ .duration = -1 }, 0));
    try std.testing.expectError(error.InvalidTiming, sample(.{ .duration = 1 }, std.math.nan(f64)));
    try std.testing.expectError(error.InvalidTiming, sample(.{ .duration = 1, .iterations = .{ .finite = std.math.inf(f64) } }, 0));
    try std.testing.expectError(error.TimingLimit, sample(.{ .duration = std.math.floatMax(f64), .iterations = .{ .finite = 2 } }, 0));
    try std.testing.expectError(error.TimingLimit, sample(.{ .duration = 1, .iterations = .infinite }, max_exact_index + 1));
}
