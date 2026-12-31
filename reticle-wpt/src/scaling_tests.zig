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
    return .{ .backing = testing.allocator, .io = testing.io, .max_bytes = max_bytes, .max_ns = 60 * std.time.ns_per_s };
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
    short.max_ns = 0;
    bench = .{ .guard = &short, .arena = arena.allocator() };
    try testing.expectEqual(.timeout, (try cases.run(&bench, "html/document", 1 << 20)).outcome);
    try testing.expectEqual(0, short.live);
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
        try series.row(a, .{ .tier = .absurd, .n = 16000 }, "\nexit 137 15\n"),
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
        \\| html | text-merge | ABSURD | 16000 x&lt;/z> | >15000.000 | - | - | TIMEOUT (time over n^3.78) (ended from outside) |
        \\| html | text-merge | ABSURD | 32000 x&lt;/z> | - | - | - | CRASH (thread 1 panic: a \| b) |
        \\
    , out.written());

    out.clearRetainingCapacity();
    try report.writeJson(&out.writer, rows[2..3]);
    const parsed = try std.json.parseFromSliceLeaky(std.json.Value, a, out.written(), .{});
    try testing.expectEqualStrings("cliff", parsed.object.get("status").?.string);
    try testing.expectEqual(80, parsed.object.get("time_ms").?.integer);
}
