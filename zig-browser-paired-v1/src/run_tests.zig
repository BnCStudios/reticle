const std = @import("std");
const paired = @import("paired");
const launch = @import("launch.zig");
const main = @import("main.zig");

const testing = std.testing;

test "browsers that cannot start are tried once and reported" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();

    var runner: main.Runner = .{
        .arena = arena,
        .io = testing.io,
        .scratch = try std.fmt.allocPrint(arena, ".zig-cache/tmp/{s}", .{&tmp.sub_path}),
        .chrome = .{ .name = "chrome", .exe = "/bin/false" },
        .zig = .{ .name = "zig", .exe = "/bin/false" },
    };
    const report = try runner.compare(null);
    try testing.expectEqual(1, runner.chrome.launches);
    try testing.expectEqual(1, runner.zig.launches);
    try testing.expect(std.mem.startsWith(u8, report.chrome_problem.?, "Chrome did not start"));
    const problem = report.zig_problem orelse return error.ZigProblemNotReported;
    try testing.expect(std.mem.startsWith(u8, problem, "the Zig engine did not start"));
    const counts: paired.report.Counts = .of(report.records, null);
    try testing.expectEqual(paired.report.Counts{ .@"error" = paired.pages.all.len * 4 }, counts);
    try testing.expectEqual(null, report.correctnessHash());
    try testing.expect(report.failure() != null);
}

test "an unreadable stderr does not hide the launch error" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();

    var runner: main.Runner = .{
        .arena = arena,
        .io = testing.io,
        .scratch = try std.fmt.allocPrint(arena, ".zig-cache/tmp/{s}", .{&tmp.sub_path}),
        .chrome = .{ .name = "chrome", .exe = "/bin/false" },
        // Prints more than the runner is willing to read, then exits.
        .zig = .{ .name = "zig", .exe = "/bin/sh", .flags = &.{ "-c", "head -c 2000000 /dev/zero >&2" } },
    };
    const report = try runner.compare(null);
    try testing.expectEqualStrings("the Zig engine did not start (PeerClosed): (stderr unreadable: StreamTooLong)", report.zig_problem.?);
}

test "steady events do not extend the wait for a reply" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const stderr = try tmp.dir.createFile(testing.io, "stderr", .{});
    defer stderr.close(testing.io);

    // Never answers. It exits after about 3 s, so a wait without a deadline
    // ends as PeerClosed instead of hanging the test.
    const chatter =
        \\i=0; while [ $i -lt 60 ]; do printf '{"method":"Noise.event"}\0' >&4; sleep 0.05; i=$((i+1)); done
    ;
    const process: *launch.Process = try .start(arena, testing.io, "/bin/sh", &.{ "-c", chatter }, stderr);
    defer process.kill();
    process.reply_timeout = .fromMilliseconds(400);
    var s: paired.session.Session = .init(arena, process.link());
    try testing.expectError(error.Timeout, s.call("A.a", paired.session.NoParams{}));
}
