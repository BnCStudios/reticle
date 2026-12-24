//! Percentiles of raw samples and how sure they are.

const std = @import("std");

/// Fewer than this are shown but decide nothing.
pub const min_rounds = 20;

/// One process says nothing about how much processes differ.
pub const min_processes = 4;

const resamples = 1000;

pub const Percentile = enum {
    p50,
    p95,

    fn of(self: Percentile) usize {
        return switch (self) {
            .p50 => 50,
            .p95 => 95,
        };
    }
};

/// The middle 95% of the resampled values.
pub const Interval = struct {
    low: f64,
    high: f64,

    /// The largest distance from zero.
    fn reach(self: Interval) f64 {
        return @max(@abs(self.low), @abs(self.high));
    }
};

/// Samples of one browser, by the process they were taken in. Rounds in one
/// process resemble each other, so whole processes are drawn, then rounds.
pub const Clusters = []const []const u64;

pub const Verdict = enum {
    /// Our engine needs less.
    zig_lower,
    chrome_lower,
    /// The interval includes zero, or the difference is within what each
    /// browser differs from itself.
    no_difference,
    too_few_rounds,
    /// A planned round is missing or did not end on the right result.
    failed,
};

/// Smallest value that at least `percent` of the values do not exceed.
pub fn nearestRank(sorted: []const u64, percent: usize) u64 {
    return sorted[(sorted.len * percent + 99) / 100 -| 1];
}

pub const Summary = struct {
    value: ?u64 = null,
    interval: ?Interval = null,
};

pub const Result = struct {
    chrome: Summary = .{},
    zig: Summary = .{},
    /// Zig minus Chrome.
    difference: ?Interval = null,
    /// Half of the blocks of a browser minus the other half.
    chrome_noise: ?Interval = null,
    zig_noise: ?Interval = null,
    verdict: Verdict,
};

pub const Results = std.enums.EnumArray(Percentile, Result);

/// The two halves of a browser's blocks.
pub const Halves = [2]Clusters;

/// `whole` says that every planned round of both browsers is here and right.
/// Equal input gives equal output, because the seed is fixed.
pub fn compare(arena: std.mem.Allocator, chrome: Halves, zig: Halves, whole: bool) !Results {
    const counts = [2]usize{ size(chrome), size(zig) };
    var out: Results = .initFill(.{ .verdict = .failed });
    if (counts[0] == 0 or counts[1] == 0) return out;

    const buffer = try arena.alloc(u64, @max(room(chrome), room(zig)));
    for ([_]Halves{ chrome, zig }, 0..) |halves, side| {
        var n: usize = 0;
        for (halves) |half| for (half) |cluster| {
            @memcpy(buffer[n..][0..cluster.len], cluster);
            n += cluster.len;
        };
        std.mem.sort(u64, buffer[0..n], {}, std.sort.asc(u64));
        for (std.enums.values(Percentile)) |p| {
            const result = out.getPtr(p);
            (if (side == 0) &result.chrome else &result.zig).value = nearestRank(buffer[0..n], p.of());
        }
    }

    const Drawn = struct { sides: [2][resamples]f64, difference: [resamples]f64, noise: [2][resamples]f64 };
    const drawn = try arena.create(std.enums.EnumArray(Percentile, Drawn));
    const halved = for ([_]Halves{ chrome, zig }) |halves| {
        if (halves[0].len == 0 or halves[1].len == 0) break false;
    } else true;
    var prng: std.Random.DefaultPrng = .init(1);
    const random = prng.random();
    for (0..resamples) |i| {
        for ([_]Halves{ chrome, zig }, 0..) |halves, side| {
            var n: usize = 0;
            var halfs: [2]std.enums.EnumArray(Percentile, u64) = undefined;
            for (halves, &halfs) |half, *found| {
                const start = n;
                for (half) |_| {
                    const cluster = half[random.uintLessThan(usize, half.len)];
                    for (buffer[n..][0..cluster.len]) |*value| value.* = cluster[random.uintLessThan(usize, cluster.len)];
                    n += cluster.len;
                }
                const taken = buffer[start..n];
                std.mem.sort(u64, taken, {}, std.sort.asc(u64));
                for (std.enums.values(Percentile)) |p| found.set(p, if (taken.len > 0) nearestRank(taken, p.of()) else 0);
            }
            std.mem.sort(u64, buffer[0..n], {}, std.sort.asc(u64));
            for (std.enums.values(Percentile)) |p| {
                const d = drawn.getPtr(p);
                d.sides[side][i] = @floatFromInt(nearestRank(buffer[0..n], p.of()));
                d.noise[side][i] = float(halfs[0].get(p)) - float(halfs[1].get(p));
            }
        }
        for (std.enums.values(Percentile)) |p| {
            const d = drawn.getPtr(p);
            d.difference[i] = d.sides[1][i] - d.sides[0][i];
        }
    }
    for (std.enums.values(Percentile)) |p| {
        const d = drawn.getPtr(p);
        const result = out.getPtr(p);
        result.chrome.interval = middle(&d.sides[0]);
        result.zig.interval = middle(&d.sides[1]);
        result.difference = middle(&d.difference);
        if (halved) {
            result.chrome_noise = middle(&d.noise[0]);
            result.zig_noise = middle(&d.noise[1]);
        }
        result.verdict = decide(result.*, counts, if (halved) @min(chrome[0].len + chrome[1].len, zig[0].len + zig[1].len) else 0, whole);
    }
    return out;
}

fn decide(result: Result, counts: [2]usize, processes: usize, whole: bool) Verdict {
    if (!whole or result.chrome.value.? == 0 or result.zig.value.? == 0) return .failed;
    if (@min(counts[0], counts[1]) < min_rounds or processes < min_processes) return .too_few_rounds;
    const difference = result.difference.?;
    if (difference.low <= 0 and difference.high >= 0) return .no_difference;
    const measured = @abs(float(result.zig.value.?) - float(result.chrome.value.?));
    if (measured <= @max(result.chrome_noise.?.reach(), result.zig_noise.?.reach())) return .no_difference;
    return if (difference.high < 0) .zig_lower else .chrome_lower;
}

fn size(halves: Halves) usize {
    var n: usize = 0;
    for (halves) |half| for (half) |cluster| {
        n += cluster.len;
    };
    return n;
}

/// Enough for any draw, also when processes have different numbers of rounds.
fn room(halves: Halves) usize {
    var n: usize = 0;
    for (halves) |half| {
        var longest: usize = 0;
        for (half) |cluster| longest = @max(longest, cluster.len);
        n += half.len * longest;
    }
    return n;
}

fn float(value: u64) f64 {
    return @floatFromInt(value);
}

fn middle(values: []f64) Interval {
    std.mem.sort(f64, values, {}, std.sort.asc(f64));
    return .{ .low = values[values.len * 25 / 1000], .high = values[values.len - 1 - values.len * 25 / 1000] };
}
