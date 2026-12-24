const std = @import("std");
const paired = @import("paired");
const launch = @import("launch.zig");
const machine = @import("machine.zig");
const main = @import("main.zig");
const benchmark_run = @import("benchmark_run.zig");

const testing = std.testing;

/// Lets a test start something other than Chrome in its place.
fn sha256Of(arena: std.mem.Allocator, path: []const u8) ![]const u8 {
    const file: launch.Executable = try .open(arena, testing.io, path);
    file.close(testing.io);
    return arena.dupe(u8, &file.sha256);
}

/// For a script that answers or exits: if it is gone before the runner has sent
/// its first request, sending fails and nothing the script wrote is read.
const await_request = "head -c 1 <&3 >/dev/null\n";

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
        .chrome_sha256 = try sha256Of(arena, "/bin/false"),
        .zig = .{ .name = "zig", .exe = "/bin/false" },
    };
    const report = try runner.compare(null);
    try testing.expectEqual(1, runner.chrome.launches);
    try testing.expectEqual(1, runner.zig.launches);
    try testing.expect(std.mem.startsWith(u8, report.chrome_problem.?, "Chrome did not start"));
    const problem = report.zig_problem orelse return error.ZigProblemNotReported;
    try testing.expect(std.mem.startsWith(u8, problem, "the Zig engine did not start"));
    const counts: paired.report.Counts = .of(report.records, null);
    var expected: usize = paired.pages.all.len * paired.judge.static_slices.len;
    for (&paired.interactions.all) |*item| expected += item.slices().len;
    try testing.expectEqual(paired.report.Counts{ .@"error" = expected }, counts);
    try testing.expectEqual(1, report.comparisons.len);
    const actors = report.comparisons[0];
    try testing.expectEqualStrings("human_agent", actors.member);
    try testing.expectEqual(actors.rows.len, actors.counts().@"error");
    try testing.expectEqual(null, actors.hash());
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
        .chrome_sha256 = try sha256Of(arena, "/bin/false"),
        // Prints more than the runner is willing to read, then exits.
        .zig = .{ .name = "zig", .exe = "/bin/sh", .flags = &.{ "-c", await_request ++ "head -c 2000000 /dev/zero >&2" } },
    };
    const report = try runner.compare(null);
    try testing.expectEqualStrings("the Zig engine did not start (PeerClosed): (stderr unreadable: StreamTooLong)", report.zig_problem.?);
}

test "Chrome is started without a session bus" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const probe = "read line <&3 || :; printf '%s' \"$DBUS_SESSION_BUS_ADDRESS\" >&4; echo lost";
    const result = try std.process.run(arena_state.allocator(), testing.io, .{ .argv = &.{ "/bin/sh", "-c", paired.chrome.pipe_script, "/bin/sh", "-c", probe } });
    try testing.expectEqualStrings("disabled:", result.stdout);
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

/// `compare` must return a report whatever happens to one of the programs.
fn reportOf(runner: *main.Runner) !paired.report.Report {
    return runner.compare(null) catch |err| {
        try testing.expectEqualStrings("a report", @errorName(err));
        unreachable;
    };
}

fn comparisonJson(arena: std.mem.Allocator, report: paired.report.Report, member: []const u8) !std.json.ObjectMap {
    var out: std.Io.Writer.Allocating = .init(arena);
    try report.write(&out.writer);
    const value = try std.json.parseFromSliceLeaky(std.json.Value, arena, out.written(), .{});
    return value.object.get(member).?.object;
}

test "a page that gets input is recorded with its visits without any" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var visits: [3]paired.collect.Outcome = undefined;
    for (&visits, [_][]const u8{ "#go", "none", "#go" }) |*visit, focus| {
        visit.* = .{ .samples = .{} };
        visit.samples.put(.focus, .{ .evidence = .{ .focus = focus } });
        visit.samples.put(.url, .{ .evidence = .{ .url = "u" } });
    }
    var records: std.ArrayList(paired.report.SliceRecord) = .empty;
    try main.Runner.record(arena, &records, "p", &.{ .focus, .url }, visits[0], visits[2], .{ visits[1], visits[1] });
    try main.Runner.record(arena, &records, "p", &.{.url}, visits[0], visits[2], null);
    for (records.items, [_]paired.judge.Status{ .equal, .input_independent, .equal }) |r, status| try testing.expectEqual(status, r.status);
    try testing.expect(!std.mem.eql(u8, &records.items[0].chrome_control.?, &records.items[0].chrome_evidence.?));
    try testing.expectEqual(records.items[1].zig_evidence, records.items[1].zig_control);
    try testing.expectEqual(null, records.items[2].chrome_control);
}

/// Passes messages to the engine until the first human visit begins, then
/// disconnects. It refuses to start a second time.
const leaves_before_human =
    \\if [ -e "$2" ]; then echo gone >&2; exit 1; fi
    \\: >"$2"
    \\exec 5> >(exec "$1" 3<&0)
    \\while IFS= read -r -d '' message <&3; do
    \\  case $message in *'"Tracing.start"'*) exit 0;; esac
    \\  printf '%s\0' "$message" >&5
    \\done
;

test "an engine lost during the agent tasks leaves the finished comparison alone" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();

    const scratch = try std.fmt.allocPrint(arena, ".zig-cache/tmp/{s}", .{&tmp.sub_path});
    const marker = try std.fmt.allocPrint(arena, "{s}/started", .{scratch});
    var runner: main.Runner = .{
        .arena = arena,
        .io = testing.io,
        .scratch = scratch,
        .chrome = .{ .name = "chrome", .exe = "/bin/false" },
        .chrome_sha256 = try sha256Of(arena, "/bin/false"),
        .zig = .{ .name = "zig", .exe = "/bin/bash", .flags = &.{ "-c", leaves_before_human, "bash", @import("paths").engine, marker } },
    };
    var report = try reportOf(&runner);
    try testing.expectEqual(2, runner.zig.launches);
    // Chrome does not take part here, so lend it the engine's own evidence.
    const records = try arena.dupe(paired.report.SliceRecord, report.records);
    for (records) |*r| r.chrome_evidence = r.zig_evidence;
    report.records = records;
    report.chrome_problem = null;
    try testing.expectEqualStrings("none", report.zig_problem orelse "none");
    try testing.expect(report.correctnessHash() != null);

    const actors = report.comparisons[0];
    try testing.expectEqual(actors.rows.len, actors.counts().@"error");
    try testing.expectEqual(null, actors.hash());
    const why = (try comparisonJson(arena, report, "human_agent")).get("failure") orelse return error.LossNotReported;
    try testing.expect(std.mem.startsWith(u8, why.string, "the Zig engine did not start"));
}

test "the engine's own comparison is finished without Chrome" {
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
        .chrome_sha256 = try sha256Of(arena, "/bin/false"),
        .zig = .{ .name = "zig", .exe = @import("paths").engine },
    };
    const report = try reportOf(&runner);
    try testing.expect(report.records[0].zig_evidence != null);
    try testing.expectEqual(1, report.comparisons.len);
    try testing.expect(report.comparisons[0].hash() != null);
    var clicked: usize = 0;
    for (report.comparisons[0].rows) |row| {
        if (!std.mem.eql(u8, row.page, "input-button-click")) continue;
        if (row.slice == .url) try testing.expectEqual(.input_independent, row.status);
        if (row.slice != .events) continue;
        clicked += 1;
        try testing.expectEqual(.equal, row.status);
        for (row.evidence, row.control) |seen, idle| try testing.expect(!std.mem.eql(u8, &seen.?, &idle.?));
    }
    try testing.expectEqual(1, clicked);
}

/// Reports the pinned version and leaves a mark next to itself.
const imposter =
    \\#!/bin/sh
    \\: >"{s}"
    \\
++ await_request ++
    \\printf '{{"id":1,"result":{{"product":"HeadlessChrome/158.0.8127.107"}}}}\0' >&4
    \\
;

test "a program that only reports the pinned version is refused before it starts" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const scratch = try std.fmt.allocPrint(arena, ".zig-cache/tmp/{s}", .{&tmp.sub_path});
    const marker = try std.fmt.allocPrint(arena, "{s}/started", .{scratch});
    const wrapper = try std.fmt.allocPrint(arena, "{s}/chrome", .{scratch});
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "chrome", .data = try std.fmt.allocPrint(arena, imposter, .{marker}), .flags = .{ .permissions = .executable_file } });

    var runner: main.Runner = .{
        .arena = arena,
        .io = testing.io,
        .scratch = scratch,
        .chrome = .{ .name = "chrome", .exe = wrapper },
        .zig = .{ .name = "zig", .exe = "/bin/false" },
    };
    if (runner.compare(null)) |_| return error.TestImposterAccepted else |err| try testing.expectEqualStrings("WrongChromeExecutable", @errorName(err));
    try testing.expectError(error.FileNotFound, tmp.dir.access(testing.io, "started", .{}));

    // Its hash is all that was wrong with it: the version is accepted.
    runner.chrome_sha256 = try sha256Of(arena, wrapper);
    runner.chrome.launches = 0;
    _ = try runner.compare(null);
    try tmp.dir.access(testing.io, "started", .{});
    try testing.expectEqualStrings("HeadlessChrome/158.0.8127.107", runner.chrome.product);

    runner.chrome = .{ .name = "chrome", .exe = "/nonexistent/chrome" };
    try testing.expectError(error.ChromeUnreadable, runner.compare(null));
}

test "the file that starts is the one that was hashed, not what its path names by then" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    for ([_][]const u8{ "program", "other" }) |name| try tmp.dir.writeFile(testing.io, .{
        .sub_path = name,
        .data = try std.fmt.allocPrint(arena, "#!/bin/sh\nprintf {s} >&4\n", .{name}),
        .flags = .{ .permissions = .executable_file },
    });
    const checked: launch.Executable = try .open(arena, testing.io, try std.fmt.allocPrint(arena, ".zig-cache/tmp/{s}/program", .{&tmp.sub_path}));
    defer checked.close(testing.io);
    try tmp.dir.rename("other", tmp.dir, "program", testing.io);

    const stderr = try tmp.dir.createFile(testing.io, "stderr", .{});
    defer stderr.close(testing.io);
    const process: *launch.Process = try .start(arena, testing.io, checked.path, &.{}, stderr);
    defer process.kill();
    process.deadline = .fromNow(testing.io, .{ .raw = .fromSeconds(20), .clock = .awake });
    var buf: [64]u8 = undefined;
    const link = process.link();
    const n = try link.recvFn(link.ctx, &buf);
    try testing.expectEqualStrings("program", buf[0..n]);
}

test "a Chrome that cannot be read ends the program with one line and no report" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    const paths = @import("paths");
    const out = try std.fmt.allocPrint(arena, ".zig-cache/tmp/{s}/report.json", .{&tmp.sub_path});
    const argv = [_][]const u8{ paths.runner, "--chrome", "/nonexistent/chrome", "--zig", paths.engine, "--out", out };
    const result = try std.process.run(arena, testing.io, .{ .argv = &argv });
    try testing.expectEqualStrings("cannot read /nonexistent/chrome: FileNotFound\n", result.stderr);
    try testing.expectEqual(1, result.term.exited);
    var left = tmp.dir.iterate();
    try testing.expectEqual(null, try left.next(testing.io));
}

test "hashing an executable keeps no buffer for it" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    for (0..8) |_| {
        const checked: launch.Executable = try .open(arena_state.allocator(), testing.io, "/bin/sh");
        checked.close(testing.io);
    }
    try testing.expect(arena_state.queryCapacity() < 64 << 10);
}

test "kernel files are read as they are written" {
    const stat = "cpu  10 1 5 1000 200 2 3 4 7 0\ncpu0 1 2 3 4 5 6 7 8 9 10\n";
    try testing.expectEqual(10 + 1 + 5 + 2 + 3 + 4, try machine.busyTicks(stat));
    const events = "low 0\nmax 3\noom 0\noom_kill 1";
    try testing.expectEqual(3, try machine.number(events, "max "));
    try testing.expectEqual(1, try machine.number(events, "oom_kill "));
    try testing.expectEqual(61, try machine.number("Pss:                  61 kB\nPss_Dirty: 5 kB", "Pss:"));
    try testing.expectError(error.MissingNumber, machine.number(events, "high "));
}

test "a process is found with everything that descends from it" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const stderr = try tmp.dir.createFile(testing.io, "stderr", .{});
    defer stderr.close(testing.io);
    // Says so once its own child runs, which ends when it does.
    const process: *launch.Process = try .start(arena, testing.io, "/bin/sh", &.{ "-c", "(sleep 20) & printf x >&4; wait" }, stderr);
    process.deadline = .fromNow(testing.io, .{ .raw = .fromSeconds(20), .clock = .awake });
    var buf: [1]u8 = undefined;
    const link = process.link();
    _ = try link.recvFn(link.ctx, &buf);
    const pid = try std.fmt.allocPrint(arena, "{d}", .{process.child.id.?});
    const family = try machine.family(arena, testing.io, .{}, pid);
    try testing.expect(family.len >= 2);
    for (family) |member| if (!std.mem.eql(u8, member, pid)) std.posix.kill(try std.fmt.parseInt(std.posix.pid_t, member, 10), .KILL) catch {};
    process.kill();
    try testing.expectEqual(0, (try machine.family(arena, testing.io, .{}, pid)).len);
}

/// What our engine shows, lent to the other side.
fn ownRecords(arena: std.mem.Allocator, scratch: []const u8) ![]const paired.report.SliceRecord {
    var runner: main.Runner = .{
        .arena = arena,
        .io = testing.io,
        .scratch = scratch,
        .chrome = .{ .name = "chrome", .exe = "/bin/false" },
        .chrome_sha256 = try sha256Of(arena, "/bin/false"),
        .zig = .{ .name = "zig", .exe = @import("paths").engine },
    };
    const compared = compared: {
        defer runner.zig.stop();
        break :compared try runner.compare(null);
    };
    const records = try arena.dupe(paired.report.SliceRecord, compared.records);
    for (records) |*r| r.chrome_evidence = r.zig_evidence;
    return records;
}

/// Times only our engine. The other program ends before its first reply.
fn timed(arena: std.mem.Allocator, scratch: []const u8, records: []const paired.report.SliceRecord, altered: ?[]const u8) !paired.benchmark.report.Document {
    const io = testing.io;
    const none: launch.Executable = try .open(arena, io, "/bin/false");
    defer none.close(io);
    const engine: launch.Executable = try .open(arena, io, @import("paths").engine);
    defer engine.close(io);
    const names = [_][]const u8{ "block-flow", "float-clear", "input-checkbox-click" };
    const pages = try arena.alloc(paired.benchmark.plan.Page, names.len);
    for (pages, names, 0..) |*page, name, i| page.* = .{
        .page = name,
        .kind = if (i < 2) .static else .interaction,
        .fixture_sha256 = paired.benchmark.plan.fixtureHash(name).?,
    };
    const plan: paired.benchmark.plan.Plan = .{
        .seed = 1,
        .cold_rounds = 2,
        .warm_blocks = 4,
        .warmup_rounds = 1,
        .warm_rounds = 2,
        .memory_runs = 0,
        .memory_passes = 2,
        .pages = pages,
        .left_out = &.{},
    };
    var bench: benchmark_run.Bench = .{
        .arena = arena,
        .gpa = testing.allocator,
        .io = io,
        .scratch = scratch,
        .exes = .init(.{ .chrome = none, .zig = engine }),
        .plan = plan,
        .site = .{ .arena = arena, .documents = try paired.interactions.documents(arena) },
        .expected = try benchmark_run.Bench.expect(arena, pages, records),
        .altered = altered,
        .busy_allowed = true,
    };
    try bench.run();
    return .{
        .failure = null,
        .correctness_sha256 = @splat('0'),
        .altered_zig_page = altered,
        .chrome = .{ .product = "", .sha256 = none.sha256, .flags = &.{} },
        .zig = .{ .product = "", .sha256 = engine.sha256, .flags = &.{} },
        .machine = .{ .host = "", .os = "", .arch = "", .cpu = "", .logical_cpus = 1, .allowed_cpus = "", .governor = null },
        .viewport = paired.pages.viewport,
        .plan = plan,
        .activity = bench.activity.items,
        .rounds = bench.rounds.items,
        .memory = bench.readings.items,
    };
}

test "rounds with the right result have times, and wrong ones are kept without" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const scratch = try std.fmt.allocPrint(arena, ".zig-cache/tmp/{s}", .{&tmp.sub_path});

    // Not every machine says who is using it.
    _ = machine.Reading.take(testing.allocator, testing.io) catch return error.SkipZigTest;
    const records = try ownRecords(arena, scratch);
    for ([_]?[]const u8{ null, "float-clear" }) |altered| {
        const doc = try timed(arena, scratch, records, altered);
        try testing.expectEqualStrings("none", try doc.gap(arena) orelse "none");
        var wrong: usize = 0;
        for (doc.rounds) |r| {
            errdefer std.debug.print("{t} {d} {s}: {t} {s}\n", .{ r.section, r.block, r.page, r.outcome, r.detail });
            const expected: paired.benchmark.report.Outcome = if (paired.benchmark.plan.turn(r.block).engine == .chrome)
                .@"error"
            else if (altered != null and std.mem.eql(u8, r.page, altered.?))
                .wrong
            else
                .exact;
            try testing.expectEqual(expected, r.outcome);
            wrong += @intFromBool(expected == .wrong);
            if (expected == .exact) try testing.expect(r.last_ns.? > 10_000) else try testing.expect(r.detail.len > 0);
        }
        // Two cold starts, and three rounds in each of two processes.
        try testing.expectEqual(@as(usize, if (altered == null) 0 else 2 + 6), wrong);
        try testing.expect(try doc.problem(arena) != null);
    }
}
