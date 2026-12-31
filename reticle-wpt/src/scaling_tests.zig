//! The scaling benchmark: its plan, its inputs, its limits and its report. The sizes here are small.

const std = @import("std");
const media = @import("media");
const plan = @import("scaling_plan.zig");
const cases = @import("scaling_cases.zig");
const inputs = @import("scaling_inputs.zig");
const report = @import("scaling_report.zig");
const Guard = @import("scaling_guard.zig").Guard;

const testing = std.testing;

fn guardOf(max_bytes: usize) Guard {
    return .init(testing.allocator, testing.io, max_bytes, 60 * std.time.ns_per_s);
}

test "every case has a runner and points that grow through all tiers" {
    try testing.expectEqual(plan.cases.len, cases.runners.len);
    for (&plan.cases, cases.runners) |*case, runner| {
        try testing.expectEqualStrings(case.id, runner[0]);
        for (case.points[1..], case.points[0 .. case.points.len - 1]) |point, before| {
            try testing.expect(point.n > before.n);
            try testing.expect(@backingInt(point.tier) >= @backingInt(before.tier));
        }
        try testing.expectEqual(.small, case.points[0].tier);
        try testing.expectEqual(.absurd, case.points[case.points.len - 1].tier);
    }
}

test "the smallest point of every case runs and frees all it took" {
    for (&plan.cases) |*case| {
        var arena: std.heap.ArenaAllocator = .init(testing.allocator);
        defer arena.deinit();
        var guard = guardOf(1 << 30);
        var bench: cases.Bench = .{ .guard = &guard, .arena = arena.allocator() };
        const result = try cases.run(&bench, case.id, case.points[0].n);
        errdefer std.debug.print("{s}: {t} {s}\n", .{ case.id, result.outcome, result.detail });
        // Two are there to be refused at any size.
        const expected: cases.Outcome = if (std.mem.eql(u8, case.id, "media/png-overlong-stream") or
            std.mem.eql(u8, case.id, "js/infinite-loop")) .rejected else .ok;
        try testing.expectEqual(expected, result.outcome);
        try testing.expect(result.repeats > 0);
        if (expected == .ok) try testing.expect(result.work > 0 or std.mem.eql(u8, case.id, "js/redos"));
        try testing.expectEqual(0, guard.live);
    }
}

test "a guard ends work by memory and by time" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var small = guardOf(4 << 10);
    var bench: cases.Bench = .{ .guard = &small, .arena = arena.allocator() };
    try testing.expectEqual(.oom, (try cases.run(&bench, "html/document", 100 << 10)).outcome);
    try testing.expect(small.peak <= 4 << 10);
    try testing.expectEqual(0, small.live);

    var short = guardOf(1 << 30);
    short.deadline_ns = short.nowNs();
    bench = .{ .guard = &short, .arena = arena.allocator() };
    try testing.expectEqual(.timeout, (try cases.run(&bench, "html/document", 1 << 20)).outcome);
    try testing.expectEqual(0, short.live);
}

test "all runs of a point share its time, also if they take no memory" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var guard = guardOf(1 << 30);
    var bench: cases.Bench = .{ .guard = &guard, .arena = arena.allocator() };
    const EndsInThird = struct {
        fn run(b: *cases.Bench, _: std.mem.Allocator, calls: *u64) !u64 {
            calls.* += 1;
            if (calls.* == 3) b.guard.deadline_ns = b.guard.nowNs();
            return calls.*;
        }
    };
    var calls: u64 = 0;
    try bench.time(EndsInThird.run, .{&calls});
    try testing.expectEqual(3, calls);
    try testing.expectEqual(3, bench.result.repeats);
    try testing.expect(guard.ran_out_of_time);

    // This one takes no memory at all.
    guard = guardOf(1 << 30);
    guard.deadline_ns = guard.nowNs();
    bench = .{ .guard = &guard, .arena = arena.allocator() };
    const late = try cases.run(&bench, "css/nested-calc", 4);
    try testing.expectEqual(.timeout, late.outcome);
    try testing.expectEqual(0, late.repeats);
}

test "an input that does not fit in memory is not a refusal by the package" {
    // The one writes its input, the other appends to a list.
    for ([_][]const u8{ "css/simple-rules", "html/entities" }) |id| {
        var guard = guardOf(1 << 30);
        var bench: cases.Bench = .{ .guard = &guard, .arena = testing.failing_allocator };
        const result = try cases.run(&bench, id, 1_000);
        try testing.expectEqual(.oom, result.outcome);
        try testing.expectEqual(0, result.repeats);
    }
}

test "a cycle of variables that is longer than the depth limit is capped" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    for ([_]u64{ 16, 17, 18, 200 }, [_]cases.Outcome{ .ok, .ok, .capped, .capped }) |n, expected| {
        var guard = guardOf(1 << 30);
        var bench: cases.Bench = .{ .guard = &guard, .arena = arena.allocator() };
        try testing.expectEqual(expected, (try cases.run(&bench, "css/var-cycle", n)).outcome);
    }
}

test "the median of an even count is between the middle two" {
    var one = [_]u64{7};
    var odd = [_]u64{ 9, 1, 5 };
    var even = [_]u64{ 40, 10, 20, 100 };
    try testing.expectEqual(7, cases.median(&one));
    try testing.expectEqual(5, cases.median(&odd));
    try testing.expectEqual(30, cases.median(&even));
}

test "the pictures are what they say" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    for ([_]u32{ 1, 8, 65, 300 }) |side| {
        const zeros = try media.decodeImage(a, try inputs.zeroPng(a, side), .{});
        try testing.expectEqual(side, zeros.width);
        try testing.expect(std.mem.allEqual(u8, zeros.pixels, 0));
        const picture = try media.decodeImage(a, try inputs.png(a, .{ .side = side, .stream = try inputs.pictureZlib(a, side) }), .{});
        try testing.expectEqual([4]u8{ 0x40, 0x50, 0x70, 255 }, picture.pixelAt(0, 0));
        const photo = try inputs.jpeg(a, @intCast(side));
        try testing.expectEqual(side, (try media.decodeImage(a, photo, .{})).height);
        try testing.expectEqual((side + 7) / 8, (try media.decodeJpegScaled(a, photo, .{}, .straight, .eighth)).width);
    }
    // A thousand times as many zeros as bytes, so that the bomb is one.
    try testing.expect((try inputs.zeroZlib(a, 1 << 24)).len < 1 << 14);
}

fn output(a: std.mem.Allocator, outcome: cases.Outcome, ms: u64) ![]u8 {
    return std.fmt.allocPrint(a, "{{\"outcome\":\"{t}\",\"detail\":\"\",\"time_ns\":{d},\"repeats\":1,\"peak_bytes\":1048576,\"peak_rss_bytes\":2097152,\"work\":3,\"leaked\":false}}\n\nexit 0 1\n", .{ outcome, ms * std.time.ns_per_ms });
}

test "the report sees memory that grows too fast" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var series: report.Series = .{ .case = plan.find("html/text-merge").? };
    const before = try output(a, .ok, 10);
    const after = try std.mem.replaceOwned(u8, a, before, "1048576", "104857600");
    const refused = try std.mem.replaceOwned(u8, a, try output(a, .oom, 10), "1048576", "10485760000");
    _ = try series.row(a, .{ .tier = .small, .n = 1000 }, before);
    try testing.expectEqual(.cliff, (try series.row(a, .{ .tier = .normal, .n = 10000 }, after)).status);
    const last = try series.row(a, .{ .tier = .absurd, .n = 100000 }, refused);
    try testing.expectEqual(.oom, last.status);
    try testing.expectApproxEqAbs(2, last.heap_exponent.?, 0.001);
}

test "the report tells cliffs, timeouts and crashes from what grows evenly" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const case = plan.find("html/text-merge").?;
    var series: report.Series = .{ .case = case };
    const rows = [_]report.Row{
        try series.row(a, .{ .tier = .small, .n = 1000 }, try output(a, .ok, 10)),
        try series.row(a, .{ .tier = .normal, .n = 2000 }, try output(a, .ok, 20)),
        try series.row(a, .{ .tier = .max_cap, .n = 4000 }, try output(a, .ok, 80)),
        try series.row(a, .{ .tier = .absurd, .n = 8000 }, try output(a, .timeout, 640)),
        try series.row(a, .{ .tier = .absurd, .n = 16000 }, "\nexit 124 15\n"),
        try series.row(a, .{ .tier = .absurd, .n = 32000 }, "thread 1 panic: a | b\n\nexit 134 1\n"),
    };
    try testing.expect(report.hasFailure(&rows));
    try testing.expect(!report.hasFailure(rows[0..5]));
    var out: std.Io.Writer.Allocating = .init(a);
    try report.writeMarkdown(&out.writer, &rows);
    try testing.expectEqualStrings(
        \\| Subsystem | Case | Tier | N | Time (ms) | Slope (ms/k) | Peak RSS (MiB) | Status |
        \\| --- | --- | --- | ---: | ---: | ---: | ---: | --- |
        \\| html | text-merge | Small | 1000 x&lt;/z> | 10.000 | 10.0000 | 2.0 | OK |
        \\| html | text-merge | Normal | 2000 x&lt;/z> | 20.000 | 10.0000 | 2.0 | OK |
        \\| html | text-merge | Max-Cap | 4000 x&lt;/z> | 80.000 | 20.0000 | 2.0 | CLIFF (time n^2.00) |
        \\| html | text-merge | ABSURD | 8000 x&lt;/z> | >640.000 | - | 2.0 | TIMEOUT (time over n^3.00) |
        \\| html | text-merge | ABSURD | 16000 x&lt;/z> | - | - | - | TIMEOUT (ended from outside after 15 s) |
        \\| html | text-merge | ABSURD | 32000 x&lt;/z> | - | - | - | CRASH (thread 1 panic: a \| b) |
        \\
    , out.written());

    out.clearRetainingCapacity();
    try report.writeJson(&out.writer, rows[2..3]);
    const parsed = try std.json.parseFromSliceLeaky(std.json.Value, a, out.written(), .{});
    try testing.expectEqualStrings("cliff", parsed.object.get("status").?.string);
    try testing.expectEqual(80, parsed.object.get("time_ms").?.integer);
}

test "a process that something else killed is a crash" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var series: report.Series = .{ .case = plan.find("html/text-merge").? };
    const killed = try series.row(a, .{ .tier = .small, .n = 1000 }, "\nexit 137 1\n");
    try testing.expectEqual(.crash, killed.status);
    try testing.expectEqualStrings("killed by signal 9", killed.detail);
    try testing.expect(report.hasFailure(&.{killed}));
}

test "a point that got no memory has no exponent, and its line is JSON" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var series: report.Series = .{ .case = plan.find("html/text-merge").? };
    const nothing = try std.mem.replaceOwned(u8, a, try output(a, .oom, 0), "1048576", "0");
    const no_time = try output(a, .ok, 0);
    const rows = [_]report.Row{
        try series.row(a, .{ .tier = .small, .n = 1000 }, try output(a, .ok, 10)),
        try series.row(a, .{ .tier = .normal, .n = 2000 }, nothing),
        try series.row(a, .{ .tier = .max_cap, .n = 4000 }, no_time),
    };
    try testing.expectEqual(null, rows[1].heap_exponent);
    try testing.expectEqual(null, rows[2].time_exponent);
    var out: std.Io.Writer.Allocating = .init(a);
    try report.writeJson(&out.writer, &rows);
    var lines = std.mem.tokenizeScalar(u8, out.written(), '\n');
    // Nothing comes before the first, which has neither.
    for ([_][]const u8{ "time_exponent", "heap_exponent", "time_exponent" }) |unknown| {
        const parsed = try std.json.parseFromSliceLeaky(std.json.Value, a, lines.next().?, .{});
        try testing.expectEqual(.null, parsed.object.get(unknown).?);
    }
}

test "later points are not compared with one that failed" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const slow = try output(a, .ok, 10_000);
    const leaked = try std.mem.replaceOwned(u8, a, slow, "\"leaked\":false", "\"leaked\":true");
    const crashed = try std.mem.replaceOwned(u8, a, slow, "exit 0", "exit 1");
    for ([_][]const u8{ leaked, crashed }, [_]report.Status{ .leak, .crash }) |failed, status| {
        var series: report.Series = .{ .case = plan.find("html/text-merge").? };
        _ = try series.row(a, .{ .tier = .small, .n = 1_000 }, try output(a, .ok, 10));
        const middle = try series.row(a, .{ .tier = .normal, .n = 5_000 }, failed);
        try testing.expectEqual(status, middle.status);
        try testing.expectEqual(null, middle.time_exponent);
        const last = try series.row(a, .{ .tier = .max_cap, .n = 20_000 }, try output(a, .ok, 4_000));
        try testing.expectEqual(.cliff, last.status);
        try testing.expectApproxEqAbs(2, last.time_exponent.?, 0.001);
    }
}
