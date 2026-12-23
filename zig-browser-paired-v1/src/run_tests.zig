const std = @import("std");
const paired = @import("paired");
const launch = @import("launch.zig");
const main = @import("main.zig");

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

test "only a known refusal of the styled runtime is unsupported" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();

    const scratch = try std.fmt.allocPrint(arena, ".zig-cache/tmp/{s}", .{&tmp.sub_path});
    const Case = struct { script: []const u8, side: []const u8, reason: []const u8 };
    for ([_]Case{
        .{ .script = "echo 'zig-styled-browser: UnsupportedValue' >&2; exit 1", .side = "styled unsupported: ", .reason = "refused the page: zig-styled-browser: UnsupportedValue" },
        .{ .script = "echo 'zig-styled-browser: OutOfMemory' >&2; exit 1", .side = "styled failed: ", .reason = "exit status 1: zig-styled-browser: OutOfMemory" },
        .{ .script = "echo 'zig-styled-browser: UnsupportedClock' >&2; exit 1", .side = "styled failed: ", .reason = "exit status 1: zig-styled-browser: UnsupportedClock" },
        .{ .script = "echo 'zig-styled-browser: UnsupportedValue' >&2; exit 2", .side = "styled failed: ", .reason = "exit status 2: zig-styled-browser: UnsupportedValue" },
        .{ .script = "echo 'zig-styled-browser: UnsupportedValue' >&2; echo more >&2; exit 1", .side = "styled failed: ", .reason = "exit status 1: zig-styled-browser: UnsupportedValue" },
        .{ .script = "exit 1", .side = "styled failed: ", .reason = "exit status 1: " },
        .{ .script = "kill -9 $$", .side = "styled failed: ", .reason = "it was killed by a signal" },
    }, 0..) |case, i| {
        const name = try std.fmt.allocPrint(arena, "styled-{d}", .{i});
        try tmp.dir.writeFile(testing.io, .{
            .sub_path = name,
            .data = try std.fmt.allocPrint(arena, "#!/bin/sh\n{s}\n", .{case.script}),
            .flags = .{ .permissions = .executable_file },
        });
        try expectStyledRows(arena, scratch, name, case.side, case.reason);
    }
    // Readable, but not a program.
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "text", .data = "text" });
    try expectStyledRows(arena, scratch, "text", "styled failed: ", "exit status 126: ");
}

fn expectStyledRows(arena: std.mem.Allocator, scratch: []const u8, name: []const u8, side: []const u8, reason: []const u8) !void {
    var runner: main.Runner = .{
        .arena = arena,
        .io = testing.io,
        .scratch = scratch,
        .chrome = .{ .name = "chrome", .exe = "/bin/false" },
        .chrome_sha256 = try sha256Of(arena, "/bin/false"),
        .zig = .{ .name = "zig", .exe = "/bin/false" },
        .styled = try std.fmt.allocPrint(arena, "{s}/{s}", .{ scratch, name }),
    };
    const report = try reportOf(&runner);
    const rows = report.comparisons[1].rows;
    try testing.expectEqual(paired.pages.all.len * paired.judge.static_slices.len, rows.len);
    for (rows) |row| {
        // Chrome did not start, so the row is an error either way and the
        // detail says what became of the other side.
        errdefer std.debug.print("{s}/{t} of {s}: {t} {s}\n", .{ row.page, row.slice, name, row.status, row.detail });
        try testing.expect(std.mem.indexOf(u8, row.detail, side) != null);
        try testing.expect(std.mem.indexOf(u8, row.detail, reason) != null);
    }
}

test "a styled executable that cannot be read is reported beside the finished comparisons" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();

    const scratch = try std.fmt.allocPrint(arena, ".zig-cache/tmp/{s}", .{&tmp.sub_path});
    for ([_][]const u8{ "/nonexistent/styled", scratch }) |exe| {
        var runner: main.Runner = .{
            .arena = arena,
            .io = testing.io,
            .scratch = scratch,
            .chrome = .{ .name = "chrome", .exe = "/bin/false" },
            .chrome_sha256 = try sha256Of(arena, "/bin/false"),
            .zig = .{ .name = "zig", .exe = @import("paths").engine },
            .styled = exe,
        };
        const report = try reportOf(&runner);
        try testing.expect(report.records[0].zig_evidence != null);
        try testing.expectEqual(2, report.comparisons.len);
        try testing.expect(report.comparisons[0].hash() != null);
        for (report.comparisons[0].rows) |row| {
            if (!std.mem.eql(u8, row.page, "input-button-click")) continue;
            if (row.slice == .url) try testing.expectEqual(.input_independent, row.status);
            if (row.slice != .events) continue;
            try testing.expectEqual(.equal, row.status);
            for (row.evidence, row.control) |seen, idle| try testing.expect(!std.mem.eql(u8, &seen.?, &idle.?));
        }
        const styled = report.comparisons[1];
        try testing.expectEqual(null, styled.hash());
        try testing.expectEqual(paired.report.Counts{ .@"error" = paired.pages.all.len * paired.judge.static_slices.len }, styled.counts());
        const why = (try comparisonJson(arena, report, "chrome_styled")).get("failure") orelse return error.LossNotReported;
        try testing.expect(std.mem.startsWith(u8, why.string, "the styled executable could not be read"));
        try testing.expect(std.mem.endsWith(u8, why.string, exe));
    }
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
