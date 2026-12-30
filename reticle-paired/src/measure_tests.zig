//! What a measurement must not miss: every process of a browser, its start and
//! its end, and other users of the machine.

const std = @import("std");
const paired = @import("paired");
const benchmark_run = @import("benchmark_run.zig");
const launch = @import("launch.zig");
const machine = @import("machine.zig");
const memory = @import("memory.zig");
const paths = @import("paths");

const testing = std.testing;
const io = testing.io;

/// A tree like the kernel's, with processes that say what a test wants.
const Fake = struct {
    arena: std.mem.Allocator,
    tmp: std.testing.TmpDir,
    kernel: machine.Kernel,

    fn init(arena: std.mem.Allocator) !Fake {
        const tmp = testing.tmpDir(.{});
        const base = try std.fmt.allocPrint(arena, ".zig-cache/tmp/{s}", .{&tmp.sub_path});
        try tmp.dir.createDirPath(io, "proc");
        return .{ .arena = arena, .tmp = tmp, .kernel = .{
            .processes = try std.mem.concat(arena, u8, &.{ base, "/proc" }),
            .cgroups = try std.mem.concat(arena, u8, &.{ base, "/cgroups" }),
        } };
    }

    fn write(self: *Fake, path: []const u8, data: []const u8) !void {
        try self.tmp.dir.createDirPath(io, std.fs.path.dirname(path).?);
        // In one step, because a reader may be looking.
        try self.tmp.dir.writeFile(io, .{ .sub_path = "new", .data = data });
        self.tmp.dir.rename("new", self.tmp.dir, path, io) catch |err| switch (err) {
            error.IsDir => {
                try self.tmp.dir.deleteTree(io, path);
                try self.tmp.dir.rename("new", self.tmp.dir, path, io);
            },
            else => |e| return e,
        };
    }

    /// A directory instead of a file can be opened but not read, whoever asks.
    fn unreadable(self: *Fake, path: []const u8) !void {
        try self.tmp.dir.createDirPath(io, path);
    }

    fn process(self: *Fake, pid: u32, parent: u32, state: u8, cgroup: []const u8) !void {
        try self.write(try self.of(pid, "stat"), try std.fmt.allocPrint(self.arena, "{d} (a) b) {c} {d} 1 1 0 -1 0 0 0 0 0 0 0 0 0 20 0 1 0\n", .{ pid, state, parent }));
        try self.write(try self.of(pid, "cgroup"), try std.fmt.allocPrint(self.arena, "0::{s}\n", .{cgroup}));
    }

    fn of(self: *Fake, pid: u32, name: []const u8) ![]const u8 {
        return std.fmt.allocPrint(self.arena, "proc/{d}/{s}", .{ pid, name });
    }

    fn inBrowser(self: *Fake) ![]const u8 {
        return std.mem.concat(self.arena, u8, &.{ self.kernel.cgroups, "/browser" });
    }
};

test "a sum of memory leaves out only processes that have ended" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var fake: Fake = try .init(arena);
    defer fake.tmp.cleanup();
    // 300 is gone, and 400 only waits for its parent.
    try fake.write("cgroups/browser/cgroup.procs", "100\n200\n300\n400\n");
    try fake.process(100, 1, 'S', "/browser");
    try fake.process(200, 100, 'S', "/browser");
    try fake.process(400, 100, 'Z', "/browser");
    try fake.write("proc/100/smaps_rollup", "Pss: 10 kB\n");
    try fake.write("proc/200/smaps_rollup", "Pss: 5 kB\n");
    try fake.unreadable("proc/400/smaps_rollup");
    try testing.expectEqual(15 * 1024, try memory.pss(arena, io, fake.kernel, try fake.inBrowser()));

    try fake.tmp.dir.deleteFile(io, "proc/200/smaps_rollup");
    try fake.unreadable("proc/200/smaps_rollup");
    try testing.expectError(error.IsDir, memory.pss(arena, io, fake.kernel, try fake.inBrowser()));
}

test "a browser is only covered when every process could be looked at" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var fake: Fake = try .init(arena);
    defer fake.tmp.cleanup();
    const browser = try fake.inBrowser();
    try fake.process(100, 1, 'S', "/browser");
    try fake.process(200, 100, 'S', "/browser");
    try fake.process(500, 1, 'S', "/other");
    // One that has ended is nowhere.
    try fake.process(400, 100, 'Z', "/other");
    try fake.tmp.dir.deleteFile(io, "proc/400/cgroup");
    try fake.unreadable("proc/400/cgroup");
    try testing.expectEqual(null, try memory.stray(arena, io, fake.kernel, "100", browser));

    try fake.process(200, 100, 'S', "/elsewhere");
    try testing.expectEqualStrings("200", try memory.stray(arena, io, fake.kernel, "100", browser) orelse "none");
    try fake.tmp.dir.deleteFile(io, "proc/200/cgroup");
    try fake.unreadable("proc/200/cgroup");
    try testing.expectError(error.IsDir, memory.stray(arena, io, fake.kernel, "100", browser));

    // Without its parent nobody knows whose it is.
    try fake.process(200, 100, 'S', "/browser");
    try fake.unreadable("proc/600/stat");
    try testing.expectError(error.IsDir, memory.stray(arena, io, fake.kernel, "100", browser));
    try testing.expectError(error.IsDir, machine.family(arena, io, fake.kernel, "100"));
}

fn within(limit_ms: usize, value: *std.atomic.Value(u32)) !void {
    for (0..limit_ms) |_| {
        if (value.load(.acquire) > 0) return;
        try io.sleep(.fromMilliseconds(1), .awake);
    }
    return error.TestNothingSampled;
}

test "a browser is sampled from the moment it has its own cgroup" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var fake: Fake = try .init(arena);
    defer fake.tmp.cleanup();
    try fake.write("cgroups/browser/cgroup.procs", "100\n");
    try fake.process(100, 1, 'S', "/ours");
    try fake.write("proc/100/smaps_rollup", "Pss: 9000 kB\n");
    const own = try std.mem.concat(arena, u8, &.{ fake.kernel.cgroups, "/ours" });
    var watch: memory.Watch = .{ .io = io, .kernel = fake.kernel, .own_cgroup = own };
    try watch.start("100");
    defer watch.stop();
    try io.sleep(.fromMilliseconds(30), .awake);
    // Until then it is still the driver's own command.
    try testing.expectEqual(0, watch.samples.load(.acquire));
    var reading: paired.benchmark.report.Memory = .{ .block = 0, .scenario = .ready_idle, .outcome = .@"error" };
    try testing.expectEqualStrings("the browser never got a cgroup of its own", try watch.read(arena, &reading) orelse "none");

    try fake.process(100, 1, 'S', "/browser");
    try within(5000, &watch.samples);
    try fake.write("proc/100/smaps_rollup", "Pss: 10 kB\n");
    try io.sleep(.fromMilliseconds(50), .awake);
    try testing.expectEqual(9000 * 1024, watch.highest.load(.acquire));
    try testing.expectEqual(0, watch.unreadable.load(.acquire));
}

const Setting = struct {
    arena: std.mem.Allocator,
    tmp: std.testing.TmpDir,
    bench: benchmark_run.Bench,

    /// Shell scripts in the place of the browsers.
    fn init(arena: std.mem.Allocator, kept: std.mem.Allocator, chrome: []const u8, zig: []const u8, plan: paired.benchmark.plan.Plan) !Setting {
        const tmp = testing.tmpDir(.{});
        const scratch = try std.fmt.allocPrint(arena, ".zig-cache/tmp/{s}", .{&tmp.sub_path});
        var exes: @FieldType(benchmark_run.Bench, "exes") = undefined;
        for ([_]paired.report.Side{ .chrome, .zig }, [_][]const u8{ chrome, zig }) |side, script| {
            const path = try std.fmt.allocPrint(arena, "{s}/{t}.sh", .{ scratch, side });
            const file = try std.Io.Dir.cwd().createFile(io, path, .{ .permissions = .executable_file });
            try file.writeStreamingAll(io, script);
            file.close(io);
            exes.set(side, try .open(arena, io, path));
        }
        return .{ .arena = arena, .tmp = tmp, .bench = .{
            .arena = kept,
            .gpa = testing.allocator,
            .io = io,
            .scratch = scratch,
            .exes = exes,
            .plan = plan,
            .site = .{ .arena = arena, .documents = try paired.interactions.documents(arena) },
            .expected = &.{},
            .busy_allowed = true,
        } };
    }

    fn deinit(self: *Setting) void {
        for (self.bench.exes.values) |exe| exe.close(io);
        self.tmp.cleanup();
    }
};

const one_page: paired.benchmark.plan.Plan = .{
    .seed = 1,
    .cold_rounds = 2,
    .warm_blocks = 0,
    .warmup_rounds = 0,
    .warm_rounds = 0,
    .memory_runs = 0,
    .memory_passes = 2,
    .pages = &.{.{ .page = "block-flow", .kind = .static, .fixture_sha256 = @splat('0') }},
    .left_out = &.{},
};

/// Answers its first message as a browser of another version, which ends the
/// visit while it still runs.
const other_version = "head -c 1 <&3 >/dev/null; printf '{\"id\":1,\"result\":{\"product\":\"other\"}}\\0' >&4; ";

test "nothing is timed while a browser before it still runs" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const helper = "sleep 3 3<&- 4>&- & ";
    // Keep the browser PID so killing it leaves only the three-second helper.
    var setting: Setting = try .init(arena, arena, "#!/bin/sh\n" ++ helper ++ other_version ++ "exec sleep 20 3<&- 4>&-\n", "#!/bin/sh\nexit 1\n", one_page);
    defer setting.deinit();
    const bench = &setting.bench;
    bench.end_limit = .fromMilliseconds(200);
    _ = machine.Reading.take(testing.allocator, io) catch return error.SkipZigTest;
    try testing.expectError(error.BrowserStillRunning, bench.run());
    try testing.expectEqual(1, bench.launches);
    try testing.expectError(error.BrowserStillRunning, bench.open(.zig, null));

    // Given the time, the helper ends and the next block may start.
    bench.unended = false;
    bench.end_limit = .fromSeconds(20);
    try testing.expectError(error.WrongChromeVersion, bench.open(.chrome, null));
    try testing.expect(!bench.unended);
}

test "ending a browser leaves nothing of the process list in the driver" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var kept: std.testing.FailingAllocator = .init(arena, .{});
    var setting: Setting = try .init(arena, kept.allocator(), "#!/bin/sh\n" ++ other_version ++ "exec sleep 20 3<&- 4>&-\n", "#!/bin/sh\nexit 1\n", one_page);
    defer setting.deinit();
    // However few processes this machine has.
    const crowd = try launch.Process.start(arena, io, "/bin/sh", &.{ "-c", "for i in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20 21 22 23 24 25 26 27 28 29 30 31 32; do sleep 20 3<&- 4>&- & p=\"$p $!\"; done; printf x >&4; read stop <&3; kill $p" }, .stderr());
    defer crowd.stop();
    crowd.deadline = .fromNow(io, .{ .raw = .fromSeconds(20), .clock = .awake });
    var buf: [1]u8 = undefined;
    const link = crowd.link();
    _ = try link.recvFn(link.ctx, &buf);

    var before: usize = 0;
    for (0..4) |i| {
        if (i == 1) before = kept.allocated_bytes;
        try testing.expectError(error.WrongChromeVersion, setting.bench.open(.chrome, null));
    }
    const each = (kept.allocated_bytes - before) / 3;
    errdefer std.debug.print("{d} bytes for each start\n", .{each});
    // A list of 32 processes with what they say about themselves needs more.
    try testing.expect(each < 6 << 10);
}

fn neverQuiet(_: std.mem.Allocator, _: std.Io) anyerror!machine.Reading {
    const at: std.Io.Timestamp = .now(io, .awake);
    // All CPUs of a large machine, as ticks since it started.
    return .{ .at = at, .busy = @intCast(@divFloor(at.toNanoseconds(), std.time.ns_per_ms)), .own_us = 0, .waiting_us = 0, .io_waiting_us = 0, .load = 9 };
}

test "waiting for a quiet machine takes no longer than was asked for" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var setting: Setting = try .init(arena, arena, "#!/bin/sh\n", "#!/bin/sh\n", one_page);
    defer setting.deinit();
    const bench = &setting.bench;
    bench.look = neverQuiet;
    bench.busy_allowed = false;
    for ([_]i64{ 0, 1, 2 }) |seconds| {
        bench.patience = .fromSeconds(seconds);
        const start: std.Io.Timestamp = .now(io, .awake);
        try testing.expectError(error.MachineBusy, bench.whenQuiet());
        const waited = start.untilNow(io, .awake).toMilliseconds();
        errdefer std.debug.print("{d} s asked for, {d} ms taken\n", .{ seconds, waited });
        // The first look takes a second of its own.
        try testing.expect(waited >= 1000 + @max(0, seconds - 1) * 1000 and waited < 1000 + seconds * 1000 + 700);
    }
}

test "memory readings cover the start of a browser" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const probe = std.process.run(arena, io, .{ .argv = &.{ "systemd-run", "--user", "--scope", "--quiet", "--collect", "/bin/true" } }) catch return error.SkipZigTest;
    if (probe.term != .exited or probe.term.exited != 0) return error.SkipZigTest;
    // Holds 40 MB for a while and gives them back before it becomes the engine.
    const heavy = try std.fmt.allocPrint(arena, "#!/bin/sh\nx=$(head -c 40000000 /dev/zero | tr '\\0' a)\nsleep 0.4\nexec {s}\n", .{try std.Io.Dir.cwd().realPathFileAlloc(io, paths.engine, arena)});
    var plan = one_page;
    plan.cold_rounds = 0;
    plan.memory_runs = 2;
    plan.memory_passes = 2;
    var setting: Setting = try .init(arena, arena, "#!/bin/sh\nexit 1\n", heavy, plan);
    defer setting.deinit();
    const bench = &setting.bench;
    // What the page shows is learned from the engine itself.
    bench.expected = try ownPixels(arena, plan.pages[0].page);
    try bench.run();
    var read: usize = 0;
    for (bench.readings.items) |reading| {
        if (paired.benchmark.plan.turn(reading.block).engine != .zig) continue;
        try testing.expectEqualStrings("", reading.detail);
        try testing.expect(reading.pss_highest.? > 40_000_000);
        read += 1;
    }
    try testing.expectEqual(8, read);
}

fn ownPixels(arena: std.mem.Allocator, id: []const u8) !@FieldType(benchmark_run.Bench, "expected") {
    const process = try launch.Process.start(arena, io, paths.engine, &.{}, .stderr());
    defer process.stop();
    var s: paired.session.Session = .init(arena, process.link());
    try @import("setup.zig").size(&s);
    const page = paired.pages.find(id).?;
    const seen = try paired.collect.collect(arena, io, &s, page, page.html);
    var records: [paired.judge.static_slices.len]paired.report.SliceRecord = undefined;
    for (&records, paired.judge.static_slices) |*r, slice| {
        const hash = seen.samples.get(slice).?.evidence.sha256();
        r.* = .{ .page = id, .slice = slice, .status = .equal, .detail = "", .chrome_evidence = hash, .zig_evidence = hash, .chrome_ns = null, .zig_ns = null };
    }
    return benchmark_run.Bench.expect(arena, one_page.pages, &records);
}

test "two outputs in one file are refused before anything is written" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const dir = try tmp.dir.realPathFileAlloc(io, ".", arena);
    try tmp.dir.symLink(io, dir, "link", .{});
    for ([_][]const u8{ "", "/.", "/link" }) |detour| {
        const result = try std.process.run(arena, io, .{ .argv = &.{
            paths.benchmark, "--chrome",                                            "/bin/false",   "--zig",                                                            "/bin/false",
            "--out",         try std.fmt.allocPrint(arena, "{s}/one.json", .{dir}), "--paired-out", try std.fmt.allocPrint(arena, "{s}{s}/one.json", .{ dir, detour }),
        } });
        errdefer std.debug.print("{s}\n", .{result.stderr});
        try testing.expect(std.mem.indexOf(u8, result.stderr, "must be two files") != null);
        try testing.expect(result.term.exited != 0);
        try testing.expectError(error.FileNotFound, tmp.dir.access(io, "one.json", .{}));
    }
}
