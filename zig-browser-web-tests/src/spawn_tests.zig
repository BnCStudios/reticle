//! How the end of an engine process becomes a result.

const std = @import("std");
const builtin = @import("builtin");
const spawn = @import("spawn.zig");

const testing = std.testing;

test "only a process that died from a signal of its own is a crash" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var dir = testing.tmpDir(.{});
    defer dir.cleanup();
    const request_path = try std.fmt.allocPrint(arena, ".zig-cache/tmp/{s}/request.json", .{dir.sub_path});
    // A shell runs the request as a script, in which the name of the checkout
    // is a command.
    const cases = [_]struct { exe: []const u8, checkout: []const u8 = "/none", outcome: []const u8, reason: []const u8 }{
        .{ .exe = "/bin/cat", .outcome = "fail", .reason = "no result from the process: it wrote something else" },
        .{ .exe = if (builtin.os.tag == .macos) "/usr/bin/false" else "/bin/false", .outcome = "fail", .reason = "no result from the process: exit code 1" },
        .{ .exe = "/bin/sh", .checkout = "$(kill -KILL $$)", .outcome = "fail", .reason = "no result from the process: ended from outside by signal KILL" },
        .{ .exe = "/bin/sh", .checkout = "$(kill -XCPU $$)", .outcome = "timeout", .reason = "computed for too long" },
        .{ .exe = "/bin/sh", .checkout = "$(kill -SEGV $$)", .outcome = "crash", .reason = "signal SEGV" },
        .{ .exe = "/bin/sh", .checkout = "$(echo thread 1 panic: broken >&2; kill -ABRT $$)", .outcome = "crash", .reason = "signal ABRT: broken" },
    };
    for (cases) |case| {
        const record = try spawn.run(arena, testing.io, .{ .exe = case.exe, .checkout = case.checkout, .request_path = request_path, .deadline_ms = 60_000 }, .{ .url = "/dom/a.html", .kind = .crashtest });
        try testing.expectEqualStrings(case.outcome, @tagName(record.outcome));
        try testing.expectEqualStrings(case.reason, record.reason);
        try testing.expectEqual(std.mem.eql(u8, case.outcome, "fail"), record.hasNoResult());
        try testing.expectEqualStrings("/dom/a.html", record.url);
    }
}

test "computing for too long ends with its own signal" {
    const has_libc = builtin.os.tag != .linux;
    const sys = if (has_libc) std.c else std.os.linux;
    const pid: sys.pid_t = @intCast(sys.fork());
    if (pid == 0) {
        spawn.limitComputing(1) catch std.process.exit(1);
        while (true) std.atomic.spinLoopHint();
    }
    var status: if (has_libc) c_int else i32 = 0;
    try testing.expectEqual(pid, @as(sys.pid_t, @intCast(sys.waitpid(pid, &status, 0))));
    try testing.expect(sys.W.IFSIGNALED(@bitCast(status)));
    try testing.expectEqual(sys.SIG.XCPU, sys.W.TERMSIG(@bitCast(status)));
}

test "the reason of a crash is the same in every run" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    for ([_][]const u8{ "thread 41 panic: index out of bounds\n/lib/std/a.zig:3:4: 0x1a2b in f\n/x/9/zig-browser-css/src/a.zig:7:9: 0x7f01 in g (a.zig)\n", "thread 9 panic: index out of bounds\n/lib/std/a.zig:3:4: 0x99 in f\n/x/9/zig-browser-css/src/a.zig:7:9: 0x8812 in g (a.zig)\n" }) |stderr| {
        try testing.expectEqualStrings(
            "signal ABRT: index out of bounds at zig-browser-css/src/a.zig:7:9",
            try spawn.describe(arena, "signal {s}", .{"ABRT"}, stderr),
        );
    }
    try testing.expectEqualStrings("exit code 1: OutOfMemory", try spawn.describe(arena, "exit code {d}", .{1}, "error: OutOfMemory\n"));
    try testing.expectEqualStrings("exit code 1", try spawn.describe(arena, "exit code {d}", .{1}, ""));
}
