//! The files in testdata were written by the real writers in
//! zig-browser-paired, zig-browser-wpt and zig-browser-test262 from
//! made-up rows, so their hashes check this package's own arithmetic. By hand,
//! the `synthetic` mark was added and what the writers no longer write removed. Other inputs are edits of them or are
//! sealed here with matching totals and hashes.

const std = @import("std");
const scoreboard = @import("root.zig");
const paired = scoreboard.paired;
const runner = @import("paired");
const timing = runner.benchmark.report;
const test262 = scoreboard.test262;
const wpt = scoreboard.wpt;

const testing = std.testing;
const commit = "0123456789abcdef0123456789ABCDEF01234567";
const commit_lower = "0123456789abcdef0123456789abcdef01234567";
const paired_file = @embedFile("testdata/paired-synthetic.json");
const wpt_file = @embedFile("testdata/wpt-synthetic.json");
const test262_file = @embedFile("testdata/test262-synthetic.ndjson");

const Fixture = struct {
    arena_state: std.heap.ArenaAllocator = .init(testing.allocator),

    fn deinit(self: *Fixture) void {
        self.arena_state.deinit();
    }

    fn arena(self: *Fixture) std.mem.Allocator {
        return self.arena_state.allocator();
    }

    /// Replaces one occurrence and fails if the text is not there.
    fn edit(self: *Fixture, text: []const u8, from: []const u8, to: []const u8) ![]const u8 {
        const at = std.mem.indexOf(u8, text, from) orelse {
            std.debug.print("fixture has no: {s}\n", .{from});
            return error.TestFixture;
        };
        return std.mem.concat(self.arena(), u8, &.{ text[0..at], to, text[at + from.len ..] });
    }

    fn build(self: *Fixture, reports: []const []const u8, card: ?[]const u8) !scoreboard.Result {
        const files = try self.arena().alloc(scoreboard.File, reports.len);
        for (files, reports) |*file, bytes| file.* = .{ .name = "paired", .bytes = bytes };
        return scoreboard.build(self.arena(), .{
            .commit = commit,
            .paired = files,
            .synthetic = true,
            .wpt = if (card) |bytes| .{ .name = "wpt", .bytes = bytes } else null,
        });
    }

    fn build262(self: *Fixture, reports: []const []const u8) !scoreboard.Result {
        const files = try self.arena().alloc(scoreboard.File, reports.len);
        for (files, reports) |*file, bytes| file.* = .{ .name = "test262", .bytes = bytes };
        return scoreboard.build(self.arena(), .{ .commit = commit, .test262 = files, .synthetic = true });
    }

    fn board(self: *Fixture, reports: []const []const u8, card: ?[]const u8) !scoreboard.board.Board {
        return accepted(try self.build(reports, card));
    }

    fn accepted(result: scoreboard.Result) !scoreboard.board.Board {
        switch (result) {
            .board => |b| return b,
            .refused => |list| {
                for (list) |r| std.debug.print("refused {s}: {s}\n", .{ r.name, r.reason });
                return error.TestUnexpectedRefusal;
            },
        }
    }

    fn expectRefused(self: *Fixture, reports: []const []const u8, card: ?[]const u8, reason: []const u8) !void {
        return refusedFor(try self.build(reports, card), reason);
    }

    fn refusedFor(result: scoreboard.Result, reason: []const u8) !void {
        switch (result) {
            .board => {
                std.debug.print("accepted, expected: {s}\n", .{reason});
                return error.TestExpectedRefusal;
            },
            .refused => |list| {
                try testing.expectEqual(1, list.len);
                if (std.mem.indexOf(u8, list[0].reason, reason) == null) {
                    std.debug.print("expected: {s}\nrefused:  {s}\n", .{ reason, list[0].reason });
                    return error.TestOtherRefusal;
                }
            },
        }
    }

    const Options = struct {
        /// Only distinguishes otherwise equal files, like a timing would.
        host: []const u8 = "synthetic-fixture",
        zig_product: []const u8 = paired.zig_product,
        viewport: [2]u32 = .{ 200, 150 },
        extra: ?u32 = null,
        zig_sha256: []const u8 = hash_a,
        human_agent: ?std.json.Value = null,
    };

    /// A Test262 report whose header matches its lines.
    fn sealed262(self: *Fixture, lines: []const test262.Line, header: Header262) ![]const u8 {
        var text: std.Io.Writer.Allocating = .init(self.arena());
        for (lines) |l| {
            try std.json.Stringify.value(l, .{}, &text.writer);
            try text.writer.writeByte('\n');
        }
        return self.sealedText(text.written(), lines.len, header);
    }

    fn sealedText(self: *Fixture, lines: []const u8, results: usize, header: Header262) ![]const u8 {
        return std.fmt.allocPrint(self.arena(), "{f}\n{s}", .{ std.json.fmt(.{
            .format = header.format,
            .test262_commit = wpt.test262_pin,
            .slice = header.slice,
            .filter = header.filter,
            .engine_commit = header.engine_commit,
            .engine_modified = header.engine_modified,
            .zig_tree = header.zig_tree,
            .engine_build_mode = "safe",
            .chrome = "158.0.8127.107",
            .chrome_sha256 = paired.chrome_sha256,
            .deadline_ms = 20000,
            .results = results,
            .results_sha256 = try scoreboard.input.sha256(self.arena(), lines),
            .elapsed_ms = header.elapsed_ms,
            .jobs = 4,
        }, .{}), lines });
    }

    const Header262 = struct {
        format: []const u8 = test262.format_name,
        slice: scoreboard.board.Test262Slice = .all,
        filter: []const u8 = "test/language/",
        engine_commit: []const u8 = commit_lower,
        engine_modified: bool = false,
        zig_tree: []const u8 = commit_lower,
        elapsed_ms: u32 = 1,
    };

    /// A report whose totals and hashes all match its rows.
    fn sealed(self: *Fixture, rows: []const paired.Row, options: Options) ![]const u8 {
        var summary: std.json.ArrayHashMap(paired.Counts) = .{};
        try summary.map.put(self.arena(), "all", .{});
        for (rows) |r| {
            summary.map.getPtr("all").?.add(r.status);
            (try summary.map.getOrPutValue(self.arena(), r.slice, .{})).value_ptr.add(r.status);
        }
        return std.json.Stringify.valueAlloc(self.arena(), .{
            .format = paired.format_name,
            .complete = true,
            .failure = null,
            .correctness_sha256 = @as([]const u8, &paired.correctnessHash(rows)),
            .chrome_evidence_sha256 = @as([]const u8, &paired.evidenceHash(rows, "chrome")),
            .zig_evidence_sha256 = @as([]const u8, &paired.evidenceHash(rows, "zig")),
            .altered_zig_page = null,
            .chrome_problem = null,
            .zig_problem = null,
            .chrome = .{ .product = paired.chrome_product, .sha256 = paired.chrome_sha256 },
            .zig = .{ .product = options.zig_product, .sha256 = options.zig_sha256 },
            .machine = .{ .host = options.host, .os = "none", .arch = "none", .cpu = "none" },
            .viewport = options.viewport,
            .box_tolerance_px = paired.box_tolerance_px,
            .summary = summary,
            .slices = rows,
            .same_engine = options.extra,
            .human_agent = options.human_agent,
        }, .{});
    }

    /// The member that people against agents have in a report. People are in the
    /// `chrome` fields of `rows` and agents in `zig`.
    fn actors(self: *Fixture, rows: []const paired.Row, failure: ?[]const u8) !std.json.Value {
        const sides: [2][]const u8 = .{ "human", "agent" };
        var counts: paired.Counts = .{};
        const values = try self.arena().alloc(std.json.Value, rows.len);
        for (rows, values) |r, *value| {
            counts.add(r.status);
            var object: std.json.ObjectMap = .empty;
            try object.put(self.arena(), "page", .{ .string = r.page });
            try object.put(self.arena(), "slice", .{ .string = r.slice });
            try object.put(self.arena(), "status", .{ .string = @tagName(r.status) });
            if (r.detail.len > 0) try object.put(self.arena(), "detail", .{ .string = r.detail });
            for ([_]?[]const u8{ r.chrome_evidence_sha256, r.zig_evidence_sha256, r.chrome_control_sha256, r.zig_control_sha256 }, 0..) |hash, n| {
                const key = try std.fmt.allocPrint(self.arena(), "{s}_{s}_sha256", .{ sides[n % 2], if (n < 2) "evidence" else "control" });
                try object.put(self.arena(), key, if (hash) |text| .{ .string = text } else .null);
            }
            value.* = .{ .object = object };
        }
        const text = try std.json.Stringify.valueAlloc(self.arena(), .{
            .compares = "made up",
            .sides = sides,
            .failure = failure,
            .correctness_sha256 = if (failure == null) @as([]const u8, &paired.correctnessHash(rows)) else null,
            .summary = counts,
            .left_out = .{.{ .page = "input-unpainted-button", .reason = "made up" }},
            .rows = values,
        }, .{});
        return std.json.parseFromSliceLeaky(std.json.Value, self.arena(), text, .{});
    }

    /// An equal row for everything the runner plans.
    fn whole(self: *Fixture, member: paired.Member) ![]paired.Row {
        const plan = try member.plan(self.arena());
        const rows = try self.arena().alloc(paired.Row, plan.len);
        for (rows, plan) |*r, item| r.* = if (std.mem.startsWith(u8, item[0], "input-")) inputRow(item[0], item[1], .equal) else row(item[0], item[1], .equal);
        return rows;
    }

    /// The paired report and a whole benchmark that belongs to it. Chrome takes
    /// 40 ms for everything and our engine 5 ms.
    fn timed(self: *Fixture, blocks: u32, rounds: u32) !struct { []const u8, timing.Document } {
        const arena_ = self.arena();
        const rows = try self.whole(.slices);
        for (rows) |*r| {
            if (std.mem.eql(u8, r.page, "grid-tracks") and std.mem.eql(u8, r.slice, "box")) r.* = row(r.page, r.slice, .different);
        }
        const report = try self.sealed(rows, .{ .viewport = runner.pages.viewport });

        const plain = try arena_.alloc(runner.benchmark.plan.Row, rows.len);
        for (plain, rows) |*out, r| out.* = .{
            .page = r.page,
            .slice = std.meta.stringToEnum(runner.judge.Slice, r.slice).?,
            .status = if (r.status == .equal) .equal else .different,
        };
        const chosen = try runner.benchmark.plan.select(arena_, plain);
        const plan: runner.benchmark.plan.Plan = .{
            .seed = 1,
            .cold_rounds = 0,
            .warm_blocks = blocks,
            .warmup_rounds = 0,
            .warm_rounds = rounds,
            .memory_runs = 0,
            .memory_passes = 2,
            .pages = chosen.pages,
            .left_out = chosen.left_out,
        };
        const planned = try timing.plannedRounds(arena_, plan);
        const out = try arena_.alloc(timing.Round, planned.len);
        for (out, planned) |*r, p| {
            const last: u64 = if (runner.benchmark.plan.turn(p.block).engine == .chrome) 40_000_000 else 5_000_000;
            r.* = .{ .section = p.section, .block = p.block, .page = p.page, .round = p.round, .outcome = .exact, .first_ns = if (p.kind == .interaction) last - 1 else null, .last_ns = last };
        }
        const activity = try arena_.dupe(timing.Activity, &.{.{ .section = .warm, .first_block = 0, .last_block = blocks - 1, .wall_ns = 1, .foreign_cores = 0.5, .pressure = 0, .io_pressure = 0, .load_before = 0, .load_after = 0 }});
        return .{ report, .{
            .failure = null,
            .correctness_sha256 = paired.correctnessHash(rows),
            .chrome = .{ .product = paired.chrome_product, .sha256 = paired.chrome_sha256[0..64].*, .flags = &.{} },
            .zig = .{ .product = paired.zig_product, .sha256 = hash_a[0..64].*, .flags = &.{} },
            .machine = .{ .host = "synthetic", .os = "none", .arch = "none", .cpu = "none", .logical_cpus = 1, .allowed_cpus = "0", .governor = null },
            .viewport = runner.pages.viewport,
            .plan = plan,
            .activity = activity,
            .rounds = out,
            .memory = &.{},
        } };
    }

    fn withBenchmarks(self: *Fixture, reports: []const []const u8, docs: []const timing.Document) !scoreboard.Result {
        const files = try self.arena().alloc(scoreboard.File, docs.len);
        for (files, docs) |*file, doc| file.* = .{ .name = "benchmark", .bytes = try self.written(doc) };
        const given = try self.arena().alloc(scoreboard.File, reports.len);
        for (given, reports) |*file, bytes| file.* = .{ .name = "paired", .bytes = bytes };
        return scoreboard.build(self.arena(), .{ .commit = commit, .paired = given, .benchmarks = files, .synthetic = true });
    }

    fn written(self: *Fixture, doc: timing.Document) ![]const u8 {
        var out: std.Io.Writer.Allocating = .init(self.arena());
        try doc.write(&out.writer);
        return out.written();
    }

    fn table(self: *Fixture, board_: scoreboard.board.Board) ![]const u8 {
        var text: std.Io.Writer.Allocating = .init(self.arena());
        try board_.writeText(&text.writer);
        return text.written();
    }
};

const hash_a: []const u8 = &@as([64]u8, @splat('a'));
const hash_b: []const u8 = &@as([64]u8, @splat('b'));
const hash_c: []const u8 = &@as([64]u8, @splat('c'));

fn row(page: []const u8, slice: []const u8, status: paired.Status) paired.Row {
    return .{
        .page = page,
        .slice = slice,
        .status = status,
        .chrome_evidence_sha256 = hash_a,
        .zig_evidence_sha256 = if (status == .equal) hash_a else hash_b,
        .chrome_control_sha256 = null,
        .zig_control_sha256 = null,
        .timing = .null,
    };
}

/// A row of a page that gets input, which changed both sides unless the status
/// says that it did not.
fn inputRow(page: []const u8, slice: []const u8, status: paired.Status) paired.Row {
    var out = row(page, slice, if (status == .input_independent) .equal else status);
    out.status = status;
    out.chrome_control_sha256 = if (status == .input_independent) hash_a else hash_c;
    out.zig_control_sha256 = out.chrome_control_sha256;
    return out;
}

fn line(path: []const u8, variant: @FieldType(test262.Line, "variant"), zig: scoreboard.board.Outcome) test262.Line {
    return .{
        .path = path,
        .variant = variant,
        .zig = .{ .outcome = zig, .reason = if (zig == .pass) "" else "why" },
        .chrome = .{ .outcome = .pass, .reason = "" },
    };
}

test "files from the real writers are recounted into separate classes" {
    var f: Fixture = .{};
    defer f.deinit();
    const board = try f.board(&.{paired_file}, wpt_file);

    const chrome = scoreboard.board.count(board.of(.same_machine_chrome));
    try testing.expectEqual(5, chrome.get(.equal));
    try testing.expectEqual(1, chrome.get(.different));
    try testing.expectEqual(1, chrome.get(.unsupported));
    try testing.expectEqual(2, chrome.get(.@"error"));
    const authored = scoreboard.board.count(board.of(.authored_case));
    try testing.expectEqual(2, authored.get(.pass));
    try testing.expectEqual(1, authored.get(.xfail));
    try testing.expectEqual(15, board.rows.len);

    var text: std.Io.Writer.Allocating = .init(f.arena());
    try board.writeText(&text.writer);
    var plan: [2]usize = undefined;
    for (&plan, [_]paired.Member{ .slices, .human_agent }) |*n, member| n.* = (try member.plan(f.arena())).len;
    const expected = try std.fmt.allocPrint(f.arena(),
        \\SYNTHETIC: built from made-up fixtures, not from measurements
        \\Source commit 0123456789abcdef0123456789ABCDEF01234567 (given by the caller; only Test262 reports record a commit of their own)
        \\
        \\Authored case (Zig only)
        \\                                  pass        fail       xfail       xpass unsupported       error       total
        \\  css                                1           0           1           0           0           0           2
        \\  js_engine                          1           0           0           0           0           0           1
        \\  total                              2           0           1           0           0           0           3
        \\
        \\Same-machine Chrome comparison
        \\                                 equal   different input-indep unsupported       error       total
        \\  box                                1           0           0           0           1           2
        \\  dom                                2           0           0           0           0           2
        \\  events                             1           0           0           0           0           1
        \\  pixels                             0           1           0           0           1           2
        \\  style                              1           0           0           1           0           2
        \\  url                                0           0           1           0           0           1
        \\  total                              5           1           1           1           2          10
        \\  build dddddddddddd, INCOMPLETE: 2 errors, {d} of {d} planned rows missing, 0 rows not planned
        \\
        \\Upstream standard file: not measured (no Test262 report was given)
        \\
        \\Same-engine human/agent comparison
        \\                                 equal   different input-indep unsupported       error       total
        \\  events                             1           0           0           0           0           1
        \\  url                                0           0           1           0           0           1
        \\  total                              1           0           1           0           0           2
        \\  build dddddddddddd, INCOMPLETE: 0 errors, {d} of {d} planned rows missing, 0 rows not planned
        \\
        \\
    , .{ plan[0] - 10, plan[0], plan[1] - 2, plan[1] });
    // Which rows are missing first depends on the runner's pages.
    var seen: std.ArrayList(u8) = .empty;
    var lines = std.mem.splitScalar(u8, text.written()[0..std.mem.indexOf(u8, text.written(), "paired report").?], '\n');
    while (lines.next()) |l| {
        if (std.mem.startsWith(u8, l, "  missing: ")) continue;
        if (seen.items.len > 0) try seen.append(f.arena(), '\n');
        try seen.appendSlice(f.arena(), l);
    }
    try testing.expectEqualStrings(expected, seen.items);
}

test "a fixture is refused as a result" {
    var f: Fixture = .{};
    defer f.deinit();
    for ([_]scoreboard.Inputs{
        .{ .commit = commit, .paired = &.{.{ .name = "paired", .bytes = paired_file }} },
        .{ .commit = commit, .test262 = &.{.{ .name = "test262", .bytes = test262_file }} },
        .{ .commit = commit, .wpt = .{ .name = "wpt", .bytes = wpt_file } },
    }) |inputs| try Fixture.refusedFor(try scoreboard.build(f.arena(), inputs), "synthetic fixture, not a measurement");

    // Files without the mark are not affected, and only they give an unmarked board.
    const real: scoreboard.File = .{ .name = "paired", .bytes = try f.sealed(&.{row("a", "dom", .equal)}, .{}) };
    const board = try Fixture.accepted(try scoreboard.build(f.arena(), .{ .commit = commit, .paired = &.{real} }));
    try testing.expect(std.mem.indexOf(u8, try f.table(board), "SYNTHETIC") == null);
    try testing.expect(std.mem.indexOf(u8, try board.json(f.arena()), "\"synthetic\": false") != null);
    const marked = try f.board(&.{paired_file}, null);
    try testing.expect(std.mem.indexOf(u8, try marked.json(f.arena()), "\"synthetic\": true") != null);
}

fn hasLine(text: []const u8, start: []const u8) bool {
    var lines = std.mem.splitScalar(u8, text, '\n');
    while (lines.next()) |l| if (std.mem.startsWith(u8, l, start)) return true;
    return false;
}

test "only a whole table without errors is called complete" {
    var f: Fixture = .{};
    defer f.deinit();
    const rows = try f.whole(.slices);
    const n = rows.len;
    const all = try f.table(try f.board(&.{try f.sealed(rows, .{})}, null));
    try testing.expect(hasLine(all, try std.fmt.allocPrint(f.arena(), "  build aaaaaaaaaaaa, complete: all {d} planned rows, no errors", .{n})));
    try testing.expect(std.mem.indexOf(u8, all, "INCOMPLETE") == null);

    // Two partial runs of one build make a whole one.
    const halves = try f.table(try f.board(&.{ try f.sealed(rows[0 .. n / 2], .{}), try f.sealed(rows[n / 2 ..], .{}) }, null));
    try testing.expect(std.mem.indexOf(u8, halves, ", complete: all ") != null);

    const short = try f.board(&.{try f.sealed(rows[0 .. n - 1], .{})}, null);
    const gap = try std.fmt.allocPrint(f.arena(), "{s}/{s}", .{ rows[n - 1].page, rows[n - 1].slice });
    try testing.expect(hasLine(try f.table(short), try std.fmt.allocPrint(f.arena(), "  build aaaaaaaaaaaa, INCOMPLETE: 0 errors, 1 of {d} planned rows missing, 0 rows not planned", .{n})));
    try testing.expect(hasLine(try f.table(short), try std.fmt.allocPrint(f.arena(), "  missing: {s}", .{gap})));
    const doc = try std.json.parseFromSliceLeaky(std.json.Value, f.arena(), try short.json(f.arena()), .{});
    const table = doc.object.get("classes").?.object.get("same_machine_chrome").?.object;
    try testing.expect(!table.get("complete").?.bool);
    try testing.expectEqualStrings(gap, table.get("missing").?.array.items[0].string);

    const extra = try std.mem.concat(f.arena(), paired.Row, &.{ rows, &.{row("elsewhere", "dom", .equal)} });
    try testing.expect(std.mem.indexOf(u8, try f.table(try f.board(&.{try f.sealed(extra, .{})}, null)), "missing, 1 rows not planned\n") != null);

    // One good row among errors.
    for (rows[1..]) |*r| {
        r.status = .@"error";
        r.zig_evidence_sha256 = null;
    }
    const poor = try f.table(try f.board(&.{try f.sealed(rows, .{})}, null));
    try testing.expect(hasLine(poor, try std.fmt.allocPrint(f.arena(), "  build aaaaaaaaaaaa, INCOMPLETE: {d} errors, 0 of {d} planned rows missing", .{ n - 1, n })));
}

test "one table holds one build of the engine" {
    var f: Fixture = .{};
    defer f.deinit();
    const first = try f.sealed(&.{row("a", "dom", .equal)}, .{});
    // No row is shared, so nothing but the build can tell them apart.
    const second = try f.sealed(&.{row("b", "dom", .equal)}, .{ .zig_sha256 = hash_b });
    try f.expectRefused(&.{ first, second }, null, "another build (bbbbbbbbbbbb) than an earlier report (aaaaaaaaaaaa)");
    _ = try f.board(&.{ first, try f.sealed(&.{row("b", "dom", .equal)}, .{}) }, null);
}

test "people against agents are read into a table of their own" {
    var f: Fixture = .{};
    defer f.deinit();
    const chrome = [_]paired.Row{row("block-flow", "dom", .equal)};
    const human = try f.whole(.human_agent);
    human[0].status = .different;
    human[0].zig_evidence_sha256 = hash_b;
    const report = try f.sealed(&chrome, .{ .human_agent = try f.actors(human, null) });
    const board = try f.board(&.{report}, null);
    try testing.expectEqual(human.len, board.of(.same_engine_human_agent).len);
    try testing.expectEqual(1, scoreboard.board.count(board.of(.same_engine_human_agent)).get(.different));
    try testing.expectEqual(1, board.of(.same_machine_chrome).len);
    try testing.expectEqual(0, board.paired[0].unread_members.len - 1); // `same_engine`
    const text = try f.table(board);
    try testing.expect(std.mem.indexOf(u8, text, "\nSame-engine human/agent comparison\n") != null);
    try testing.expect(hasLine(text, try std.fmt.allocPrint(f.arena(), "  build aaaaaaaaaaaa, complete: all {d} planned", .{human.len})));
    try testing.expect(std.mem.indexOf(u8, text, "human_agent leaves out 1 pages") != null);

    // A comparison that failed leaves the others alone and shows none of its rows.
    const failed = try f.board(&.{try f.sealed(&chrome, .{ .human_agent = try f.actors(human, "the engine\x1b was lost") })}, null);
    try testing.expectEqual(1, failed.rows.len);
    const why = try f.table(failed);
    try testing.expect(std.mem.indexOf(u8, why, "Same-engine human/agent comparison: not measured") != null);
    try testing.expect(std.mem.indexOf(u8, why, try std.fmt.allocPrint(f.arena(), "human_agent FAILED, its {d} rows are not on this board: the engine? was lost\n", .{human.len})) != null);

    // It is held to its own rows like the comparison with Chrome.
    var still = human[0..2].*;
    still[1].zig_control_sha256 = hash_a;
    var other_sides = try f.actors(human, null);
    other_sides.object.getPtr("sides").?.array.items[0] = .{ .string = "chrome" };
    for ([_]struct { Fixture.Options, []const u8 }{
        .{ .{ .human_agent = try f.actors(&still, null) }, "\"equal\" but does not show that input changed it" },
        .{ .{ .human_agent = try f.actors(&.{ human[1], human[1] }, null) }, "duplicate row" },
        .{ .{ .human_agent = try f.actors(&.{}, null) }, "human_agent has no rows" },
        .{ .{ .human_agent = other_sides }, "human_agent has other sides than human and agent" },
    }) |case| {
        errdefer std.debug.print("case: {s}\n", .{case[1]});
        try f.expectRefused(&.{try f.sealed(&chrome, case[0])}, null, case[1]);
    }

    // Both actors share one visit without input, also with the engine's own table.
    const focus = [_]paired.Row{inputRow("input-tab", "focus", .equal)};
    const with_input = [_]paired.Row{ chrome[0], focus[0] };
    _ = try f.board(&.{try f.sealed(&with_input, .{ .human_agent = try f.actors(&focus, null) })}, null);
    var apart = focus;
    apart[0].zig_control_sha256 = hash_b;
    var alone = [_]paired.Row{inputRow("input-tab", "focus", .different)};
    alone[0].zig_control_sha256 = null;
    var elsewhere = focus;
    elsewhere[0].chrome_control_sha256 = hash_b;
    elsewhere[0].zig_control_sha256 = hash_b;
    var idle_lost = [_]paired.Row{ focus[0], focus[0] };
    idle_lost[1].page = "input-shift-tab";
    idle_lost[0].status = .@"error";
    idle_lost[0].chrome_control_sha256 = null;
    idle_lost[0].zig_control_sha256 = null;
    var left_out = focus;
    left_out[0].page = "input-unpainted-button";
    // What only one side showed is no comparison.
    var one_sided = [_]paired.Row{inputRow("input-shift-tab", "focus", .@"error")};
    one_sided[0].zig_evidence_sha256 = null;
    var static = [_]paired.Row{ focus[0], inputRow("block-flow", "style", .different) };
    static[1].zig_control_sha256 = static[1].chrome_control_sha256;
    for ([_]struct { Fixture.Options, []const u8 }{
        .{ .{ .human_agent = try f.actors(&apart, null) }, "input-tab/focus has other evidence without input for human than for agent" },
        .{ .{ .human_agent = try f.actors(&alone, null) }, "input-tab/focus has other evidence without input for human than for agent" },
        .{ .{ .human_agent = try f.actors(&elsewhere, null) }, "other evidence without input for input-tab/focus than the comparison with Chrome" },
        .{ .{ .human_agent = try f.actors(&idle_lost, null) }, "other evidence without input for input-tab/focus than the comparison with Chrome" },
        .{ .{ .human_agent = try f.actors(&left_out, null) }, "human_agent has rows for input-unpainted-button and also leaves it out" },
        .{ .{ .human_agent = try f.actors(&one_sided, null) }, "human_agent claims to be finished but no row has evidence from both sides" },
        .{ .{ .human_agent = try f.actors(&static, null) }, "block-flow/style has evidence without input" },
    }) |case| {
        errdefer std.debug.print("case: {s}\n", .{case[1]});
        try f.expectRefused(&.{try f.sealed(&with_input, case[0])}, null, case[1]);
    }
    const member = std.mem.indexOf(u8, report, "\"human_agent\":").?;
    for ([_][3][]const u8{
        .{ "\"different\":1", "\"different\":0", "the summary of human_agent does not match its rows" },
        .{ "\"correctness_sha256\":\"", "\"correctness_sha256\":\"0", "correctness_sha256 of human_agent is" },
        .{ "\"agent_control_sha256\"", "\"agent_kontrol_sha256\"", "human_agent row 1 has no agent_control_sha256" },
        .{ "\"slice\"", "\"weight\":1,\"slice\"", "human_agent row 1 does not have the expected form: UnknownField" },
        .{ "\"slice\"", "\"control\":[],\"slice\"", "human_agent row 1 has a member \"control\"" },
    }) |case| {
        errdefer std.debug.print("case: {s}\n", .{case[1]});
        const changed = try std.mem.concat(f.arena(), u8, &.{ report[0..member], try f.edit(report[member..], case[0], case[1]) });
        try f.expectRefused(&.{changed}, null, case[2]);
    }
    // Another report has to agree with it, too.
    human[1] = inputRow(human[1].page, human[1].slice, .different);
    const again = try f.sealed(&chrome, .{ .human_agent = try f.actors(human, null) });
    try f.expectRefused(&.{ report, again }, null, "(equal and different)");
}

test "a comparison that failed is held to its rows all the same" {
    var f: Fixture = .{};
    defer f.deinit();
    const slices = [_]paired.Row{ row("block-flow", "dom", .equal), inputRow("input-tab", "focus", .equal) };
    const focus = [_]paired.Row{slices[1]};
    const lost = try f.actors(&focus, "lost");
    // What the runner writes when the engine is lost.
    const failed = try f.board(&.{try f.sealed(&slices, .{ .human_agent = lost })}, null);
    try testing.expectEqual(2, failed.rows.len);
    try testing.expectEqual(1, failed.paired[0].comparisons.len);
    for (failed.paired[0].comparisons) |c| try testing.expect(c.failure != null and c.correctness_sha256 == null);

    var hashed = try f.actors(&focus, "lost");
    try hashed.object.put(f.arena(), "correctness_sha256", .{ .string = &paired.correctnessHash(&focus) });
    var miscounted = try f.actors(&focus, "lost");
    try miscounted.object.getPtr("summary").?.object.put(f.arena(), "equal", .{ .integer = 7 });
    var unlike = focus;
    unlike[0].zig_evidence_sha256 = hash_b;
    var elsewhere = focus;
    elsewhere[0].chrome_control_sha256 = hash_b;
    elsewhere[0].zig_control_sha256 = hash_b;
    for ([_]struct { Fixture.Options, []const u8 }{
        .{ .{ .human_agent = hashed }, "human_agent says it failed but has a correctness_sha256" },
        .{ .{ .human_agent = miscounted }, "the summary of human_agent does not match its rows" },
        .{ .{ .human_agent = try f.actors(&.{}, "lost") }, "human_agent has no rows" },
        .{ .{ .human_agent = try f.actors(&.{ focus[0], focus[0] }, "lost") }, "duplicate row" },
        .{ .{ .human_agent = try f.actors(&unlike, "lost") }, "evidence hashes say otherwise" },
        .{ .{ .human_agent = try f.actors(&elsewhere, "lost") }, "than the comparison with Chrome" },
    }) |case| {
        errdefer std.debug.print("case: {s}\n", .{case[1]});
        try f.expectRefused(&.{try f.sealed(&slices, case[0])}, null, case[1]);
    }
}

test "missing inputs are not measured, never zero" {
    var f: Fixture = .{};
    defer f.deinit();
    const board = try f.board(&.{}, null);
    const doc = try std.json.parseFromSliceLeaky(std.json.Value, f.arena(), try board.json(f.arena()), .{});
    const classes = doc.object.get("classes").?.object;
    try testing.expectEqual(4, classes.count());
    for (classes.values()) |class| {
        try testing.expect(!class.object.get("measured").?.bool);
        try testing.expect(class.object.contains("not_measured"));
        try testing.expect(!class.object.contains("counts"));
    }
    var text: std.Io.Writer.Allocating = .init(f.arena());
    try board.writeText(&text.writer);
    try testing.expectEqual(4, std.mem.count(u8, text.written(), ": not measured ("));
    try testing.expect(std.mem.indexOf(u8, text.written(), "total") == null);
}

test "JSON is sorted, independent of argument order, and carries its own hash" {
    var f: Fixture = .{};
    defer f.deinit();
    const other = try f.sealed(&.{ row("z-page", "dom", .equal), row("a-page", "dom", .different) }, .{ .zig_sha256 = &@as([64]u8, @splat('d')) });
    const one = try (try f.board(&.{ paired_file, other }, wpt_file)).json(f.arena());
    const two = try (try f.board(&.{ other, paired_file }, wpt_file)).json(f.arena());
    try testing.expectEqualStrings(one, two);

    const doc = try std.json.parseFromSliceLeaky(std.json.Value, f.arena(), one, .{});
    const claimed = doc.object.get("scoreboard_sha256").?.string;
    const zeros: [64]u8 = @splat('0');
    try testing.expectEqualStrings(claimed, try scoreboard.input.sha256(f.arena(), try f.edit(one, claimed, &zeros)));
    try testing.expectEqualStrings(commit, doc.object.get("source_commit").?.string);

    const rows = doc.object.get("rows").?.array.items;
    try testing.expectEqual(17, rows.len);
    try testing.expectEqualStrings("Authored case (Zig only)", rows[0].object.get("compared").?.string);
    try testing.expectEqualStrings("Same-machine Chrome comparison", rows[3].object.get("compared").?.string);
    try testing.expectEqualStrings("a-page", rows[5].object.get("name").?.string);
    try testing.expectEqualStrings("z-page", rows[8].object.get("name").?.string);
    const human = rows[15].object;
    try testing.expectEqualStrings("Same-engine human/agent comparison", human.get("compared").?.string);
    try testing.expectEqualStrings(&@as([64]u8, @splat('1')), human.get("agent_evidence_sha256").?.string);
    try testing.expectEqualStrings(&@as([64]u8, @splat('e')), human.get("human_control_sha256").?.string);
    try testing.expect(std.mem.indexOf(u8, one, "percent\"") == null and std.mem.indexOf(u8, one, "pct") == null);
}

/// Both orders must give the same bytes, or refuse for the same reason. The
/// reason names the second file as the one at fault, so only its start is the same.
fn expectSymmetric(self: *Fixture, one: scoreboard.Result, two: scoreboard.Result) !bool {
    try testing.expectEqualStrings(@tagName(one), @tagName(two));
    switch (one) {
        .board => |b| try testing.expectEqualStrings(try b.json(self.arena()), try two.board.json(self.arena())),
        .refused => |list| {
            try testing.expectEqual(list.len, two.refused.len);
            for (list, two.refused) |x, y| try testing.expectEqualStrings(x.reason[0..8], y.reason[0..8]);
        },
    }
    return one == .board;
}

test "the order of the files does not matter" {
    var f: Fixture = .{};
    defer f.deinit();
    const dom = row("block-flow", "dom", .equal);
    const focus = inputRow("input-tab", "focus", .equal);
    var no_control = inputRow("input-tab", "focus", .different);
    no_control.chrome_control_sha256 = null;
    var mute = row("block-flow", "dom", .unsupported);
    mute.chrome_evidence_sha256 = null;

    const reports = [_][]const u8{
        try f.sealed(&.{dom}, .{ .host = "first" }),
        try f.sealed(&.{ dom, focus }, .{ .host = "second", .human_agent = try f.actors(&.{focus}, null) }),
        try f.sealed(&.{dom}, .{ .human_agent = try f.actors(&.{focus}, "lost") }),
        try f.sealed(&.{ focus, dom }, .{}),
        try f.sealed(&.{ row("block-flow", "dom", .different), row("elsewhere", "dom", .equal) }, .{}),
        try f.sealed(&.{dom}, .{ .zig_sha256 = hash_c }),
        try f.sealed(&.{ dom, no_control }, .{}),
        try f.sealed(&.{ mute, focus }, .{}),
        "{}",
    };
    var accepted: usize = 0;
    for (reports, 0..) |x, i| for (reports[0..i], 0..) |y, j| {
        errdefer std.debug.print("paired {d} and {d}\n", .{ i, j });
        const card: ?[]const u8 = if (i % 2 == 0) wpt_file else null;
        accepted += @intFromBool(try expectSymmetric(&f, try f.build(&.{ x, y }, card), try f.build(&.{ y, x }, card)));
    };
    try testing.expectEqual(7, accepted);
    const three = [_][]const u8{ reports[0], reports[1], reports[2] };
    for ([_][3]usize{ .{ 1, 0, 2 }, .{ 2, 1, 0 }, .{ 1, 2, 0 } }) |o| {
        try testing.expect(try expectSymmetric(&f, try f.build(&three, null), try f.build(&.{ three[o[0]], three[o[1]], three[o[2]] }, null)));
    }

    const lines = [_]test262.Line{ line("test/language/a.js", .default, .pass), line("test/language/b.js", .raw, .pass) };
    var changed = lines;
    changed[1].zig = .{ .outcome = .timeout, .reason = "why" };
    const sweeps = [_][]const u8{
        try f.sealed262(&lines, .{}),
        try f.sealed262(&lines, .{ .elapsed_ms = 2 }),
        try f.sealed262(&changed, .{}),
        try f.sealed262(lines[0..1], .{}),
        try f.sealed262(&changed, .{ .engine_modified = true }),
    };
    accepted = 0;
    for (sweeps, 0..) |x, i| for (sweeps[0..i], 0..) |y, j| {
        errdefer std.debug.print("Test262 {d} and {d}\n", .{ i, j });
        accepted += @intFromBool(try expectSymmetric(&f, try f.build262(&.{ x, y }), try f.build262(&.{ y, x })));
    };
    try testing.expectEqual(5, accepted);
}

test "the commit must be a full hash" {
    var f: Fixture = .{};
    defer f.deinit();
    for ([_][]const u8{ "", "HEAD", "9d697c3", commit[0..39] ++ "g", commit ++ "\n" }) |text| {
        const result = try scoreboard.build(f.arena(), .{ .commit = text });
        try testing.expectEqualStrings("commit", result.refused[0].name);
    }
}

test "slices and members added to the paired report later stay visible" {
    var f: Fixture = .{};
    defer f.deinit();
    var event_log = row("button", "event-log", .equal);
    event_log.zig_evidence_sha256 = hash_b; // its rule is unknown here
    const board = try f.board(&.{try f.sealed(&.{ row("button", "dom", .equal), event_log, row("link", "event-log", .unsupported) }, .{ .extra = 1 })}, null);
    const rows = board.of(.same_machine_chrome);
    try testing.expectEqual(3, rows.len);
    try testing.expectEqualStrings("event-log", rows[1].group);
    try testing.expectEqual(.equal, rows[1].status);
    try testing.expectEqual(.unsupported, rows[2].status);
    var text: std.Io.Writer.Allocating = .init(f.arena());
    try board.writeText(&text.writer);
    try testing.expect(std.mem.indexOf(u8, text.written(), "\n  event-log                          1           0           0           1           0           2\n") != null);
    try testing.expect(std.mem.indexOf(u8, text.written(), "not read: same_engine\n") != null);
}

test "a repeated run confirms rows without counting them twice" {
    var f: Fixture = .{};
    defer f.deinit();
    const rows = [_]paired.Row{ row("a", "dom", .equal), row("b", "dom", .different) };
    const board = try f.board(&.{ try f.sealed(&rows, .{}), try f.sealed(&rows, .{ .host = "second" }), try f.sealed(rows[0..1], .{}) }, null);
    try testing.expectEqual(2, board.rows.len);
    try testing.expectEqual(3, board.rows[0].reports);
    try testing.expectEqual(2, board.rows[1].reports);
    try testing.expectEqual(3, board.paired.len);
}

test "reports that disagree are refused and the slices are named" {
    var f: Fixture = .{};
    defer f.deinit();
    const base = [_]paired.Row{ row("a", "dom", .equal), row("a", "box", .different), row("b", "box", .different) };
    const first = try f.sealed(&base, .{});
    var changed = base;
    changed[1] = row("a", "box", .equal);
    changed[2].zig_evidence_sha256 = &@as([64]u8, @splat('c'));
    try f.expectRefused(&.{ first, try f.sealed(&changed, .{}) }, null, "on: a/box (different and equal), b/box (both different, other evidence)");
    // Also when only some slices are shared.
    try f.expectRefused(&.{ first, try f.sealed(&.{ changed[1], row("c", "dom", .equal) }, .{}) }, null, "on: a/box (different and equal)");
    try f.expectRefused(&.{ first, try f.sealed(&.{ base[1], base[0], base[2] }, .{}) }, null, "in another order");
    try f.expectRefused(&.{ first, first }, null, "given twice");
    try f.expectRefused(&.{ first, try f.sealed(&.{row("c", "dom", .equal)}, .{ .viewport = .{ 9, 9 } }) }, null, "another viewport");
}

test "only our engine is accepted, whatever else is right" {
    var f: Fixture = .{};
    defer f.deinit();
    const rows = [_]paired.Row{row("a", "dom", .equal)};
    _ = try f.board(&.{try f.sealed(&rows, .{})}, null);
    for ([_][]const u8{ "", "zig-browser-engine", "zig-browser ", "HeadlessChrome/158.0.8127.107" }) |product| {
        const reason = try std.fmt.allocPrint(f.arena(), "the engine is \"{s}\", not zig-browser", .{product});
        try f.expectRefused(&.{try f.sealed(&rows, .{ .zig_product = product })}, null, reason);
    }
}

test "runs with other evidence from Chrome are refused" {
    var f: Fixture = .{};
    defer f.deinit();
    const tab = inputRow("input-tab", "focus", .different);
    const first = try f.sealed(&.{ row("a", "dom", .different), tab }, .{});
    // Other Chrome evidence means that Chrome was given other pages.
    var moved = row("a", "dom", .different);
    moved.chrome_evidence_sha256 = hash_c;
    // So does another page before the input, or not knowing what it was.
    var before = tab;
    before.chrome_control_sha256 = hash_b;
    var unknown = tab;
    unknown.chrome_control_sha256 = null;
    for ([_]struct { paired.Row, []const u8 }{
        .{ moved, "on: a/dom (both different, other evidence)" },
        .{ before, "on: input-tab/focus (both different, other evidence)" },
        .{ unknown, "on: input-tab/focus (both different, other evidence)" },
    }) |case| {
        errdefer std.debug.print("case: {s}\n", .{case[1]});
        try f.expectRefused(&.{ first, try f.sealed(&.{case[0]}, .{}) }, null, case[1]);
    }
}

test "unknown nested members are listed by path" {
    var f: Fixture = .{};
    defer f.deinit();
    var report: []const u8 = paired_file;
    for ([_][2][]const u8{
        .{ "\"machine\": {", "\"machine\": {\"new_measurement\": 1," },
        .{ "\"chrome\": {", "\"chrome\": {\"gpu\": {\"deep\": 1}," },
        .{ "\"zig\": {", "\"zig\": {\"stack\": 1," },
        .{ "\"dom\": {", "\"dom\": {\"skipped\": 3," },
        .{ "\"diagnostic\": true", "\"diagnostic\": true, \"layout_ns\": 1" },
    }) |change| report = try f.edit(report, change[0], change[1]);
    var card: []const u8 = wpt_file;
    for ([_][2][]const u8{
        .{ "\"gate\": {", "\"gate\": {\"flaky\":2," },
        .{ "\"headline\": {", "\"headline\": {\"hidden\":2," },
        .{ "\"related_upstream_pins\": {", "\"related_upstream_pins\": {\"other\":\"x\"," },
    }) |change| card = try f.edit(card, change[0], change[1]);
    const board = try f.board(&.{report}, card);
    var text: std.Io.Writer.Allocating = .init(f.arena());
    try board.writeText(&text.writer);
    try testing.expect(std.mem.indexOf(u8, text.written(), "not read: chrome.gpu machine.new_measurement slices[].timing.layout_ns summary.dom.skipped zig.stack\n") != null);
    try testing.expect(std.mem.indexOf(u8, text.written(), "not read: gate.flaky headline.hidden related_upstream_pins.other\n") != null);
    // Also inside lists, once however many elements have the member.
    const new_cases = "{\"kind\":\"NEW_CASE\",\"id\":\"css/one\",\"detail\":\"new\",\"waived\":true}," ++
        "{\"kind\":\"NEW_CASE\",\"id\":\"js/two\",\"detail\":\"new\",\"waived\":true,\"by\":{\"whom\":1}}";
    const findings = try f.edit(try f.edit(wpt_file, "\"findings\":[]", "\"findings\":[" ++ new_cases ++ "]"), "\"new_cases\":0", "\"new_cases\":2");
    const listed = (try f.board(&.{}, findings)).wpt.?.unread_members;
    try testing.expectEqual(2, listed.len);
    try testing.expectEqualStrings("gate.findings[].by", listed[0]);
    try testing.expectEqualStrings("gate.findings[].waived", listed[1]);
    const Nested = struct { groups: []const struct { items: ?[]const struct { id: u32 } } };
    var ctx: scoreboard.input.Context = .{ .arena = f.arena() };
    var names: std.ArrayList([]const u8) = .empty;
    const nested = try std.json.parseFromSliceLeaky(std.json.Value, f.arena(), "{\"groups\":[{\"items\":null},{\"items\":[{\"id\":1},{\"id\":2,\"x\":3}]}]}", .{});
    try ctx.addUnread(&names, "", nested, Nested);
    try testing.expectEqual(1, names.items.len);
    try testing.expectEqualStrings("groups[].items[].x", names.items[0]);
    // Nothing is listed for what the writers really emit.
    const plain = try f.board(&.{paired_file}, wpt_file);
    try testing.expectEqual(0, plain.paired[0].unread_members.len);
    try testing.expectEqual(0, plain.wpt.?.unread_members.len);
    try f.expectRefused(&.{try f.edit(paired_file, "\"machine\": {", "\"machine\": {\"a\\u001b\": 1,")}, null, "bad member name \"machine.a?\"");
}

test "a Test262 report is recounted per target" {
    var f: Fixture = .{};
    defer f.deinit();
    const board = try Fixture.accepted(try f.build262(&.{test262_file}));
    try testing.expectEqual(0, board.rows.len);
    var text: std.Io.Writer.Allocating = .init(f.arena());
    try board.writeText(&text.writer);
    const start = std.mem.indexOf(u8, text.written(), "Upstream").?;
    try testing.expectEqualStrings(
        \\Upstream standard file: PART of Test262 slice "all" (test/language and test/built-ins, without annexB, intl402 and staging)
        \\  FILTERED to paths starting with test/language/fixture/: 4 of 47729 files, not a total of the slice
        \\  report REPORT, Test262 169bb1606b2f, engine at 111111111111, NOT the source commit above
        \\  results                         pass        fail unsupported     timeout       crash       total   files with every variant passing
        \\  zig                                2           3           1           0           0           6   1 of 4 selected
        \\  chrome                             5           0           0           1           0           6   3 of 4 selected
        \\
    , try f.edit(text.written()[start..std.mem.indexOf(u8, text.written(), "\nSame-engine").?], board.test262[0].file_sha256[0..12], "REPORT"));

    const doc = try std.json.parseFromSliceLeaky(std.json.Value, f.arena(), try board.json(f.arena()), .{});
    const class = doc.object.get("classes").?.object.get("upstream_file").?.object;
    try testing.expect(class.get("measured").?.bool and !class.contains("counts"));
    const report = class.get("reports").?.array.items[0].object;
    try testing.expectEqualStrings("all", report.get("slice").?.string);
    try testing.expectEqual(3, report.get("targets").?.object.get("zig").?.object.get("results").?.object.get("fail").?.integer);
    try testing.expect(!report.contains("total"));
    try testing.expect(!report.get("whole_slice").?.bool);
    try testing.expectEqual(47729, report.get("files_in_whole_slice").?.integer);
}

test "Test262 reports whose claims do not follow from their lines are refused" {
    var f: Fixture = .{};
    defer f.deinit();
    for ([_]struct { []const u8, []const u8, []const u8 }{
        .{ "test262_commit", "commit", "not the header" },
        .{ "169bb1606b", "169bb1606c", "Test262 is at \"169bb1606c" },
        .{ "158.0.8127.107", "158.0.8127.108", "Chrome is \"158.0.8127.108\"" },
        .{ "b47c4d39", "b47c4d38", "Chrome executable hash" },
        .{ "\"slice\":\"all\"", "\"slice\":\"everything\"", "header does not have the expected form" },
        .{ "\"filter\":\"test/language/fixture/\"", "\"filter\":\"\"", "the slice \"all\" is 47729 files and 92194 results, but this has 4 and 6" },
        .{ "\"filter\":\"test/language/fixture/\"", "\"filter\":\"test/built-ins/\"", "a.js does not belong to the slice" },
        .{ "\"filter\":\"test", "\"filter\":\"te st", "bad filter" },
        .{ "\"engine_commit\":\"1", "\"engine_commit\":\"x", "engine_commit is not a Git object" },
        .{ "\"results\":6", "\"results\":7", "says 7 results, but there are 6" },
        .{ "\"results_sha256\":\"7", "\"results_sha256\":\"9", "results_sha256 is" },
        .{ "\"outcome\":\"timeout\"", "\"outcome\":\"pass\"", "results_sha256 is" },
    }) |case| {
        errdefer std.debug.print("case: {s}\n", .{case[1]});
        try Fixture.refusedFor(try f.build262(&.{try f.edit(test262_file, case[0], case[1])}), case[2]);
    }
    // The rest have matching hashes, so only the named check can catch them.
    const a = line("test/language/a.js", .default, .pass);
    const a_strict = line("test/language/a.js", .strict, .pass);
    const b = line("test/language/b.js", .module, .pass);
    var no_reason = line("test/language/c.js", .default, .fail);
    no_reason.zig.reason = "";
    var excuse = line("test/language/c.js", .default, .pass);
    excuse.chrome.reason = "why";
    for ([_]struct { []const test262.Line, []const u8 }{
        .{ &.{}, "no results" },
        .{ &.{ a, a }, "duplicate line for test/language/a.js (default)" },
        .{ &.{ a, a_strict, b, a_strict }, "test/language/a.js is out of order" },
        .{ &.{ a_strict, a }, "cannot have the variants strict and default" },
        .{ &.{ b, line("test/language/b.js", .strict, .pass) }, "cannot have the variants module and strict" },
        .{ &.{no_reason}, "a reason must be given" },
        .{ &.{excuse}, "a reason must be given" },
        .{ &.{line("test/language/a b.js", .default, .pass)}, "bad path" },
        .{ &.{line("test/language/a.mjs", .default, .pass)}, "does not belong" },
        .{ &.{line("test/language/" ++ &@as([200]u8, @splat('x')) ++ ".js", .default, .pass)}, "bad path" },
    }) |case| {
        errdefer std.debug.print("case: {s}\n", .{case[1]});
        try Fixture.refusedFor(try f.build262(&.{try f.sealed262(case[0], .{})}), case[1]);
    }
    try Fixture.refusedFor(try f.build262(&.{try f.sealed262(&.{line("test/annexB/a.js", .default, .pass)}, .{ .filter = "test/" })}), "does not belong");
    for ([_][]const u8{ "", "{}", "{}\n", "[]\n", "\n\n\n" }) |bytes| try testing.expect(try f.build262(&.{bytes}) == .refused);
    for (0..test262_file.len) |len| {
        var scratch: std.heap.ArenaAllocator = .init(testing.allocator);
        defer scratch.deinit();
        const cut: scoreboard.File = .{ .name = "cut", .bytes = test262_file[0..len] };
        try testing.expect(try scoreboard.build(scratch.allocator(), .{ .commit = commit, .synthetic = true, .test262 = &.{cut} }) == .refused);
    }
}

test "a whole BigInt slice is accepted under its own name only" {
    var f: Fixture = .{};
    defer f.deinit();
    const size = test262.sliceSize(.bigint);
    const lines = try f.arena().alloc(test262.Line, size.results);
    const single = 2 * size.files - size.results;
    for (0..size.files) |n| {
        const path = try std.fmt.allocPrint(f.arena(), "test/language/{d:0>5}.js", .{n});
        if (n < single) {
            lines[n] = line(path, .raw, .pass);
        } else {
            const at = single + 2 * (n - single);
            lines[at] = line(path, .default, .pass);
            lines[at + 1] = line(path, .strict, .fail);
        }
    }
    const board = try Fixture.accepted(try f.build262(&.{try f.sealed262(lines, .{ .slice = .bigint, .filter = "" })}));
    try testing.expectEqual(size.files, board.test262[0].files);
    try testing.expectEqual(single, board.test262[0].targets.get(.zig).files_passed);
    var text: std.Io.Writer.Allocating = .init(f.arena());
    try board.writeText(&text.writer);
    try testing.expect(std.mem.indexOf(u8, text.written(), "slice \"bigint\" (only files about BigInt, not the whole suite)\n") != null);
    try testing.expect(std.mem.indexOf(u8, text.written(), "NOT the source commit") == null);
    try testing.expect(std.mem.indexOf(u8, text.written(), "FILTERED") == null and std.mem.indexOf(u8, text.written(), "selected") == null);
    try testing.expect(std.mem.indexOf(u8, try board.json(f.arena()), "\"whole_slice\": true") != null);

    try Fixture.refusedFor(try f.build262(&.{try f.sealed262(lines, .{ .slice = .all, .filter = "" })}), "the slice \"all\" is 47729 files");
    try Fixture.refusedFor(try f.build262(&.{try f.sealed262(lines[0 .. lines.len - 1], .{ .slice = .bigint, .filter = "" })}), "but this has 1507 and 2992");
}

test "Test262 runs of one source must agree and other sources stand alone" {
    var f: Fixture = .{};
    defer f.deinit();
    const lines = [_]test262.Line{ line("test/language/a.js", .default, .pass), line("test/language/a.js", .strict, .crash), line("test/language/b.js", .raw, .pass) };
    var changed = lines;
    changed[1].zig.reason = "another why";
    changed[2].zig = .{ .outcome = .timeout, .reason = "why" };
    const first = try f.sealed262(&lines, .{});
    const second = try f.sealed262(&changed, .{});
    try Fixture.refusedFor(try f.build262(&.{ first, first }), "given twice");
    try Fixture.refusedFor(try f.build262(&.{ first, second }), "on: test/language/a.js (strict), test/language/b.js (raw)");
    try Fixture.refusedFor(try f.build262(&.{ first, try f.sealed262(lines[0..2], .{}) }), "covers other files");

    try Fixture.refusedFor(try f.build262(&.{ try f.sealed262(lines[0..2], .{}), first }), "covers other files");

    // The same results in another spelling have another hash but still agree.
    var spaced: std.Io.Writer.Allocating = .init(f.arena());
    for (lines) |l| try spaced.writer.print("{f}\n", .{std.json.fmt(l, .{})});
    const spelled = try f.sealedText(try f.edit(spaced.written(), "\"path\":\"test/", "\"path\": \"\\u0074est/"), lines.len, .{});
    const twice = try Fixture.accepted(try f.build262(&.{ first, spelled }));
    try testing.expect(!std.mem.eql(u8, twice.test262[0].results_sha256, twice.test262[1].results_sha256));
    for (twice.test262) |source| try testing.expectEqual(2, source.agreeing_runs);

    var board = try Fixture.accepted(try f.build262(&.{ first, try f.sealed262(&lines, .{ .elapsed_ms = 2 }), try f.sealed262(&lines, .{ .elapsed_ms = 3 }) }));
    for (board.test262) |source| {
        try testing.expectEqual(3, source.agreeing_runs);
        try testing.expectEqual(3, source.results);
    }
    const other: []const u8 = &@as([40]u8, @splat('9'));
    board = try Fixture.accepted(try f.build262(&.{ first, try f.sealed262(&changed, .{ .zig_tree = other, .engine_commit = other }), try f.sealed262(&changed, .{ .engine_modified = true, .engine_commit = other }), try f.sealed262(&changed, .{ .engine_modified = true }) }));
    try testing.expectEqual(4, board.test262.len);
    var matching: usize = 0;
    for (board.test262) |source| {
        try testing.expectEqual(1, source.agreeing_runs);
        matching += @intFromBool(source.engine_matches_source_commit);
    }
    // One of the two that match is modified, and one of the two that do not.
    try testing.expectEqual(2, matching);
    var text: std.Io.Writer.Allocating = .init(f.arena());
    try board.writeText(&text.writer);
    try testing.expectEqual(1, std.mem.count(u8, text.written(), ", MODIFIED\n"));
    try testing.expectEqual(1, std.mem.count(u8, text.written(), ", MODIFIED, NOT the source commit above\n"));
    try testing.expectEqual(2, std.mem.count(u8, text.written(), ", NOT the source commit above\n"));
}

test "a wpt gate must follow from its counters, findings and cases" {
    var f: Fixture = .{};
    defer f.deinit();
    for ([_][]const u8{ "regressions", "unexpected_failures", "unexpected_xpasses", "missing_cases", "duplicate_ids", "invalid_metadata" }) |name| {
        const from = try std.fmt.allocPrint(f.arena(), "\"{s}\":0", .{name});
        const to = try std.fmt.allocPrint(f.arena(), "\"{s}\":1", .{name});
        const reason = try std.fmt.allocPrint(f.arena(), "claims to pass with 1 {s}", .{name});
        try f.expectRefused(&.{}, try f.edit(wpt_file, from, to), reason);
    }
    const gate = std.mem.indexOf(u8, wpt_file, ",\n  \"gate\"").?;
    try f.expectRefused(&.{}, try std.mem.concat(f.arena(), u8, &.{ wpt_file[0..gate], "\n}\n" }), "has no gate");
    try f.expectRefused(&.{}, try f.edit(wpt_file, wpt_file[gate + 12 .. wpt_file.len - 3], "null"), "has no gate");
    const missing = "{\"kind\":\"MISSING_CASE\",\"id\":\"css/gone\",\"detail\":\"omitted\"}";
    const listed = try f.edit(wpt_file, "\"findings\":[]", "\"findings\":[" ++ missing ++ "]");
    try f.expectRefused(&.{}, listed, "counts 0 missing_cases but lists 1");
    const counted = try f.edit(listed, "\"missing_cases\":0", "\"missing_cases\":1");
    try f.expectRefused(&.{}, counted, "claims to pass with 1 missing_cases");
    const failed = try f.board(&.{}, try f.edit(counted, "\"passed\":true", "\"passed\":false"));
    try testing.expect(!failed.wpt.?.gate_passed);
    try f.expectRefused(&.{}, try f.edit(wpt_file, "\"passed\":true", "\"passed\":false"), "fails without a finding");
    try f.expectRefused(&.{}, try f.edit(wpt_file, "\"missing_cases\":0,", ""), "scorecard does not have the expected form");

    // New cases block only in a strict run, so a pass is possible but shown.
    const new_case = "{\"kind\":\"NEW_CASE\",\"id\":\"css/one\",\"detail\":\"new\"}";
    const board = try f.board(&.{}, try f.edit(try f.edit(wpt_file, "\"findings\":[]", "\"findings\":[" ++ new_case ++ "]"), "\"new_cases\":0", "\"new_cases\":1"));
    var text: std.Io.Writer.Allocating = .init(f.arena());
    try board.writeText(&text.writer);
    try testing.expect(std.mem.indexOf(u8, text.written(), "3 cases, 1 not in its baseline\n") != null);
    const gone = "{\"kind\":\"NEW_CASE\",\"id\":\"css/gone\",\"detail\":\"new\"}";
    try f.expectRefused(&.{}, try f.edit(try f.edit(wpt_file, "\"findings\":[]", "\"findings\":[" ++ gone ++ "]"), "\"new_cases\":0", "\"new_cases\":1"), "calls \"css/gone\" a new case, but there is no such case");
    try f.expectRefused(&.{}, try f.edit(try f.edit(wpt_file, "\"findings\":[]", "\"findings\":[" ++ new_case ++ "," ++ new_case ++ "]"), "\"new_cases\":0", "\"new_cases\":2"), "counts the new case \"css/one\" twice");
}

test "paired reports whose claims do not follow from their rows are refused" {
    var f: Fixture = .{};
    defer f.deinit();
    const Case = struct { []const u8, []const u8, []const u8 };
    for ([_]Case{
        .{ "\"format\"", "\"kind\"", "no \"format\"" },
        .{ "\"complete\": true,", "", "does not say whether the run was complete" },
        .{ "\"complete\": true", "\"complete\": false", "incomplete run: no reason given" },
        .{ "\"chrome_problem\": null", "\"chrome_problem\": \"no usable\\u001b sandbox\"", "incomplete run: no usable? sandbox" },
        .{ "\"zig_problem\": null", "\"zig_problem\": \"gone\"", "incomplete run: gone" },
        .{ "\"altered_zig_page\": null", "\"altered_zig_page\": \"block-flow\"", "\"block-flow\" was altered" },
        .{ "\"failure\": null", "\"failure\": \"x\"", "failed run: x" },
        .{ "HeadlessChrome/158.0.8127.107", "HeadlessChrome/158.0.8127.108", "not the pinned HeadlessChrome" },
        .{ "b47c4d39", "b47c4d38", "Chrome executable hash" },
        .{ "\"box_tolerance_px\": 0.015625", "\"box_tolerance_px\": 1", "box tolerance" },
        .{ "\"error\": 2", "\"error\": 1", "summary for \"all\"" },
        .{ "\"paired\": 6", "\"paired\": 8", "summary for \"all\"" },
        .{ "\"dom\": {\n      \"equal\": 2", "\"dom\": {\n      \"equal\": 3", "summary for \"dom\"" },
        .{ "\"dom\": {", "\"doom\": {", "leaves out \"dom\"" },
        .{ "\"detail\": \"zig failed: BadReply\"", "\"detail\": \"zig failed: BadReplies\"", "correctness_sha256 is" },
        .{ "\"page\": \"grid-tracks\"", "\"page\": \"grid-track\"", "chrome_evidence_sha256 is" },
        .{ "\"status\": \"error\"", "\"status\": \"skipped\"", "row 7 does not have the expected form: InvalidEnumTag" },
        .{ "\"status\": \"error\"", "\"engine\": \"v4\", \"status\": \"error\"", "row 7 does not have the expected form: UnknownField" },
        .{ "\"viewport\": [", "\"viewport\": [1,", "report does not have the expected form" },
        .{ "\"complete\": true", "\"complete\": true, \"complete\": true", "DuplicateField" },
    }) |case| {
        errdefer std.debug.print("case: {s}\n", .{case[1]});
        try f.expectRefused(&.{try f.edit(paired_file, case[0], case[1])}, null, case[2]);
    }
    const claimed = std.mem.indexOf(u8, paired_file, "\"correctness_sha256\": \"").? + 23;
    try f.expectRefused(&.{try f.edit(paired_file, paired_file[claimed - 1 ..][0..66], "null")}, null, "no correctness_sha256");
}

test "a report in another format is refused before anything in it is read" {
    var f: Fixture = .{};
    defer f.deinit();
    for ([_][]const u8{ "zig-browser-paired", "zig-browser-paired/1", "zig-browser-paired/3" }) |format| {
        const reason = try std.fmt.allocPrint(f.arena(), "is in the format \"{s}\"; only zig-browser-paired/2 is read, so measure again", .{format});
        try f.expectRefused(&.{try f.edit(paired_file, paired.format_name, format)}, null, reason);
        const bare = try std.fmt.allocPrint(f.arena(), "{{\"format\":\"{s}\"}}", .{format});
        try f.expectRefused(&.{bare}, null, reason);
    }
    // What the runner wrote while it also ran a second engine.
    const old_header = "{\"test262_commit\":\"" ++ wpt.test262_pin ++ "\",\"slice\":\"all\",\"engines_commit\":\"" ++ commit_lower ++ "\"}\n";
    const old_line = "{\"path\":\"test/language/a.js\",\"variant\":\"raw\",\"v4\":{\"outcome\":\"pass\",\"reason\":\"\"},\"v2\":{\"outcome\":\"pass\",\"reason\":\"\"},\"chrome\":{\"outcome\":\"pass\",\"reason\":\"\"}}\n";
    try Fixture.refusedFor(try f.build262(&.{old_header ++ old_line}), "is in an older format, which has no name; only zig-browser-test262/2 is read, so measure again");
    try Fixture.refusedFor(try f.build262(&.{try f.sealed262(&.{line("test/language/a.js", .raw, .pass)}, .{ .format = "zig-browser-test262/3" })}), "is in the format \"zig-browser-test262/3\"; only zig-browser-test262/2 is read");
}

test "the paired runner writes what this package reads" {
    try testing.expectEqualStrings(runner.report.format_name, paired.format_name);
    try testing.expectEqualStrings(runner.report.zig_product, paired.zig_product);
}

test "sealed paired reports with impossible rows are refused" {
    var f: Fixture = .{};
    defer f.deinit();
    const good = row("a", "dom", .equal);
    var one_sided = row("b", "dom", .different);
    one_sided.zig_evidence_sha256 = null;
    var unequal = row("b", "pixels", .equal);
    unequal.zig_evidence_sha256 = hash_b;
    var no_difference = row("b", "box", .different);
    no_difference.zig_evidence_sha256 = hash_a;
    var bad_hash = row("b", "box", .different);
    bad_hash.zig_evidence_sha256 = "none";
    var unmoved = inputRow("input-tab", "focus", .input_independent);
    unmoved.status = .equal;
    var half_unmoved = unmoved;
    half_unmoved.chrome_control_sha256 = hash_c;
    var moved = inputRow("input-tab", "focus", .equal);
    moved.status = .input_independent;
    var uncontrolled = row("b", "dom", .equal);
    uncontrolled.status = .input_independent;
    var silent = row("b", "dom", .@"error");
    silent.zig_evidence_sha256 = null;
    var deaf = row("c", "dom", .@"error");
    deaf.chrome_evidence_sha256 = null;
    var idle_lost = inputRow("input-tab", "focus", .equal);
    idle_lost.status = .@"error";
    idle_lost.zig_control_sha256 = null;
    _ = try f.board(&.{try f.sealed(&.{ good, idle_lost, row("b", "style", .unsupported), row("b", "box", .@"error") }, .{})}, null);
    var with_all = idle_lost;
    with_all.zig_control_sha256 = hash_c;
    var hidden = idle_lost;
    hidden.zig_evidence_sha256 = hash_b;
    var controlled = row("block-flow", "dom", .different);
    controlled.zig_control_sha256 = hash_c;
    for ([_]struct { []const paired.Row, []const u8 }{
        .{ &.{ good, good }, "duplicate row a/dom" },
        .{ &.{ good, one_sided }, "without evidence from zig" },
        .{ &.{ good, row("input-tab", "events", .equal) }, "input-tab/events is \"equal\" but does not show that input changed it" },
        .{ &.{ good, row("input-tab", "dom", .equal) }, "input-tab/dom is \"equal\" but does not" },
        .{ &.{ good, unmoved }, "input-tab/focus is \"equal\" but does not" },
        .{ &.{ good, half_unmoved }, "input-tab/focus is \"equal\" but does not" },
        .{ &.{ good, moved }, "\"input_independent\" but its hashes do not show that" },
        .{ &.{ good, uncontrolled }, "\"input_independent\" but its hashes do not show that" },
        .{ &.{ good, unequal }, "evidence hashes say otherwise" },
        .{ &.{ good, no_difference }, "evidence hashes say otherwise" },
        .{ &.{ good, bad_hash }, "zig evidence is not a SHA-256" },
        .{ &.{ good, row("b", "all", .equal) }, "may not be called" },
        .{ &.{ good, row("b\x1b[2J", "dom", .equal) }, "bad page name \"b?[2J\"" },
        .{ &.{ good, row("b", "dom equal", .equal) }, "bad slice name" },
        .{ &.{ good, row("b", &@as([201]u8, @splat('x')), .equal) }, "bad slice name" },
        .{ &.{ silent, deaf }, "incomplete run: no page has evidence from both browsers" },
        .{ &.{ good, row("b", "dom", .unsupported) }, "b/dom is \"unsupported\" although both sides gave evidence" },
        .{ &.{ good, row("b", "box", .unsupported) }, "b/box is \"unsupported\" although both sides gave evidence" },
        .{ &.{ good, row("b", "pixels", .@"error") }, "b/pixels is \"error\" although both sides gave evidence" },
        .{ &.{ good, with_all }, "input-tab/focus is \"error\" although both sides gave evidence" },
        .{ &.{ good, hidden }, "input-tab/focus is \"error\" although both sides gave evidence" },
        .{ &.{ good, controlled }, "block-flow/dom has evidence without input, but the page never gets any" },
        .{ &.{ good, inputRow("block-flow", "dom", .input_independent) }, "block-flow/dom has evidence without input" },
        .{ &.{silent}, "incomplete run: zig returned no evidence" },
        .{ &.{}, "incomplete run: chrome returned no evidence" },
    }) |case| {
        errdefer std.debug.print("case: {s}\n", .{case[1]});
        try f.expectRefused(&.{try f.sealed(case[0], .{})}, null, case[1]);
    }
}

test "wpt scorecards whose claims do not follow from their cases are refused" {
    var f: Fixture = .{};
    defer f.deinit();
    for ([_]struct { []const u8, []const u8, []const u8 }{
        .{ "\"schema_version\": 4", "\"schema_version\": 3", "unknown schema version" },
        .{ "\"schema_version\": 4", "\"schema_version\": \"4\"", "unknown schema version" },
        .{ "\"schema_version\"", "\"schema\"", "no \"schema_version\"" },
        .{ wpt.wpt_pin, "00" ++ wpt.wpt_pin[2..], "upstream revisions" },
        .{ "\"authored_passed\":2", "\"authored_passed\":3", "\"headline\" does not match" },
        .{ "\"chromium_comparisons\":0", "\"chromium_comparisons\":3", "\"headline\" does not match" },
        .{ "\"totals\": {\"pass\":2,\"xfail\":1", "\"totals\": {\"pass\":3,\"xfail\":0", "\"totals\" does not match" },
        .{ "\"pass_pct\":66.67", "\"pass_pct\":100.00", "\"totals\" does not match" },
        .{ "\"pass_pct\":66.67", "\"pass_pct\":\"nan\"", "\"totals\" does not match" },
        .{ "\"wpt\": {\"pass\":1,\"xfail\":1", "\"wpt\": {\"pass\":2,\"xfail\":0", "\"styles\" does not match the cases for \"wpt\"" },
        .{ "\"css\": {", "\"csss\": {", "\"subsystems\" leaves out \"css\"" },
        .{ "\"layout\": {\"pass\":0", "\"layout\": {\"pass\":9", "\"subsystems\" does not match the cases for \"layout\"" },
        .{ "0x57", "0x58", "scorecard_digest is" },
        .{ "\"id\":\"js/two\"", "\"id\":\"js/2\"", "scorecard_digest is" },
        .{ "css/a.html", "css/b.html", "scorecard_digest is" },
        .{ "\"id\":\"css/three\"", "\"id\":\"css/one\"", "duplicate case css/one" },
        .{ "\"class\":\"authored\"", "\"class\":\"chromium_compared\"", "carries no evidence" },
        .{ "\"class\":\"authored\"", "\"class\":\"upstream_executed\"", "carries no evidence" },
        .{ "\"XFAIL\"", "\"SKIP\"", "case 3 does not have the expected form" },
        .{ "\"name\":\"Two\"", "\"name\":\"Two\",\"chrome\":1", "UnknownField" },
    }) |case| {
        errdefer std.debug.print("case: {s}\n", .{case[1]});
        try f.expectRefused(&.{}, try f.edit(wpt_file, case[0], case[1]), case[2]);
    }
}

test "a failing case is shown as failing" {
    var f: Fixture = .{};
    defer f.deinit();
    var cases = [_]wpt.Case{.{ .id = "x/one", .class = .authored, .style = "wpt", .subsystem = "css", .outcome = .FAIL, .name = "One", .detail = "AssertionFailed" }};
    const tally = .{ .pass = 0, .xfail = 0, .fail = 1, .xpass = 0, .total = 1, .pass_pct = 0.0 };
    const text = try std.json.Stringify.valueAlloc(f.arena(), .{
        .schema_version = 4,
        .headline = .{ .authored_passed = 0, .authored_total = 1, .upstream_files_executed = 0, .chromium_comparisons = 0 },
        .related_upstream_pins = .{ .wpt = wpt.wpt_pin, .test262 = wpt.test262_pin },
        .scorecard_digest = try std.fmt.allocPrint(f.arena(), "0x{x:0>16}", .{wpt.digest(&cases)}),
        .totals = tally,
        .styles = .{ .wpt = tally },
        .subsystems = .{ .css = tally },
        .cases = &cases,
        .gate = .{
            .passed = false,
            .regressions = 1,
            .unexpected_failures = 0,
            .unexpected_xpasses = 0,
            .missing_cases = 0,
            .duplicate_ids = 0,
            .invalid_metadata = 0,
            .new_cases = 0,
            .findings = .{.{ .kind = "REGRESSION", .id = "x/one", .detail = "AssertionFailed" }},
        },
    }, .{ .emit_null_optional_fields = false });
    const board = try f.board(&.{}, text);
    try testing.expectEqual(1, scoreboard.board.count(board.of(.authored_case)).get(.fail));
    var table: std.Io.Writer.Allocating = .init(f.arena());
    try board.writeText(&table.writer);
    try testing.expect(std.mem.indexOf(u8, table.written(), "its own gate FAILED") != null);
    const only_new = try f.edit(try f.edit(try f.edit(text, "REGRESSION", "NEW_CASE"), "\"regressions\":1", "\"regressions\":0"), "\"new_cases\":0", "\"new_cases\":1");
    try f.expectRefused(&.{}, only_new, "calls \"x/one\" only new, but it is FAIL");
    const quiet = try f.edit(try f.edit(text, "\"regressions\":1", "\"regressions\":0"), "{\"kind\":\"REGRESSION\",\"id\":\"x/one\",\"detail\":\"AssertionFailed\"}", "");
    try f.expectRefused(&.{}, try f.edit(quiet, "\"passed\":false", "\"passed\":true"), "leaves out a case that is FAIL");
}

test "hostile bytes are refused, not trusted or crashed on" {
    var f: Fixture = .{};
    defer f.deinit();
    const deep = try f.arena().alloc(u8, 200_000);
    @memset(deep, '[');
    for ([_][]const u8{ "", "[]", "null", "{", "{}garbage", "\xff\xfe{}", "{\"format\":\"\\ud800\"}", "{\"format\":7,\"schema_version\":1e99}", deep }) |bytes| {
        for ([_]scoreboard.Result{ try f.build(&.{bytes}, null), try f.build(&.{}, bytes) }) |result| {
            try testing.expectEqual(1, result.refused.len);
        }
    }
    const big = try f.arena().alloc(u8, wpt.max_bytes + 1);
    @memset(big, ' ');
    try f.expectRefused(&.{}, big, "larger than");

    // Every truncation, and every byte replaced, is refused or still adds up.
    for (0..paired_file.len - 2) |len| {
        var scratch: std.heap.ArenaAllocator = .init(testing.allocator);
        defer scratch.deinit();
        const result = try scoreboard.build(scratch.allocator(), .{ .commit = commit, .synthetic = true, .paired = &.{.{ .name = "cut", .bytes = paired_file[0..len] }} });
        try testing.expect(result == .refused);
    }
    for (0..paired_file.len) |at| {
        var scratch: std.heap.ArenaAllocator = .init(testing.allocator);
        defer scratch.deinit();
        const bytes = try scratch.allocator().dupe(u8, paired_file);
        bytes[at] = if (bytes[at] == '9') '8' else '9';
        switch (try scoreboard.build(scratch.allocator(), .{ .commit = commit, .synthetic = true, .paired = &.{.{ .name = "flip", .bytes = bytes }} })) {
            .refused => {},
            .board => |b| {
                const human = b.of(.same_engine_human_agent).len;
                // A comparison under a damaged name is listed as not read.
                if (b.rows.len == 10) {
                    try testing.expectEqual(1, b.paired[0].unread_members.len);
                } else try testing.expectEqual(12, b.rows.len);
                try testing.expectEqual(4 + 1 + human / 2, scoreboard.board.count(b.rows).get(.equal));
            },
        }
    }
}

test "all refused files are reported together" {
    var f: Fixture = .{};
    defer f.deinit();
    const result = try f.build(&.{ "{}", paired_file, "[]" }, "{}");
    try testing.expectEqual(3, result.refused.len);
    const many: [scoreboard.max_reports + 1][]const u8 = @splat(paired_file);
    try f.expectRefused(&many, null, "too many");
}

test "running out of memory at any point is reported as such" {
    try testing.checkAllAllocationFailures(testing.allocator, struct {
        fn run(gpa: std.mem.Allocator) !void {
            var arena: std.heap.ArenaAllocator = .init(gpa);
            defer arena.deinit();
            const result = try scoreboard.build(arena.allocator(), .{
                .commit = commit,
                .synthetic = true,
                .paired = &.{.{ .name = "paired", .bytes = paired_file }},
                .test262 = &.{.{ .name = "test262", .bytes = test262_file }},
                .wpt = .{ .name = "wpt", .bytes = wpt_file },
            });
            _ = try result.board.json(arena.allocator());
        }
    }.run, .{});
}

test "a benchmark is worked out again from its samples and shown beside its counts" {
    var f: Fixture = .{};
    defer f.deinit();
    const report, const doc = try f.timed(8, 5);
    const board = try Fixture.accepted(try f.withBenchmarks(&.{report}, &.{doc}));
    try testing.expectEqual(1, board.benchmarks.len);
    const source = board.benchmarks[0];
    try testing.expectEqual(null, source.failure);
    var interactions: usize = 0;
    for (doc.plan.pages) |p| interactions += @intFromBool(p.kind == .interaction);
    try testing.expectEqual(doc.plan.pages.len + interactions, source.rows.len);
    for (source.rows) |r| {
        try testing.expectEqual(20, r.chrome.exact);
        try testing.expectEqual(20, r.zig.planned);
        try testing.expectEqual(5, r.results.get(.p95).zig.value.? / 999_999);
        try testing.expectEqual(.zig_lower, r.results.get(.p50).verdict);
        try testing.expect(!std.mem.eql(u8, r.name, "grid-tracks"));
    }
    const text = try f.table(board);
    try testing.expectEqual(2 * 2 * source.rows.len, std.mem.count(u8, text, " 20/20 "));
    try testing.expect(std.mem.indexOf(u8, text, "NOT QUIET") == null);

    const json = try std.json.parseFromSliceLeaky(std.json.Value, f.arena(), try board.json(f.arena()), .{});
    const shown = json.object.get("benchmarks").?.array.items[0].object;
    try testing.expectEqual(source.rows.len, shown.get("rows").?.array.items.len);
    const first = shown.get("rows").?.array.items[0].object;
    try testing.expectEqual(20, first.get("zig").?.object.get("right").?.integer);
    try testing.expectEqualStrings("zig_lower", first.get("compared_p95").?.object.get("verdict").?.string);
    // Nothing sums up the rows.
    for (shown.keys()) |key| for ([_][]const u8{ "score", "overall", "ratio", "mean", "total" }) |word| {
        try testing.expect(std.mem.indexOf(u8, key, word) == null);
    };

    // Two runs stand beside each other, in an order of their own.
    var other = doc;
    other.machine.host = "second";
    const both = try (try Fixture.accepted(try f.withBenchmarks(&.{report}, &.{ doc, other }))).json(f.arena());
    try testing.expectEqualStrings(both, try (try Fixture.accepted(try f.withBenchmarks(&.{report}, &.{ other, doc }))).json(f.arena()));
}

test "a benchmark without its own paired report is refused" {
    var f: Fixture = .{};
    defer f.deinit();
    const report, const doc = try f.timed(4, 1);
    const needed = "no paired report with the correctness";
    try Fixture.refusedFor(try f.withBenchmarks(&.{}, &.{doc}), needed);
    try Fixture.refusedFor(try f.withBenchmarks(&.{paired_file}, &.{doc}), needed);
    var other = doc;
    other.zig.sha256 = @splat('b');
    try Fixture.refusedFor(try f.withBenchmarks(&.{report}, &.{other}), needed);
    other = doc;
    other.correctness_sha256 = @splat('b');
    try Fixture.refusedFor(try f.withBenchmarks(&.{report}, &.{other}), needed);
}

test "benchmarks whose claims do not follow from their rounds are refused" {
    var f: Fixture = .{};
    defer f.deinit();
    const report, const doc = try f.timed(4, 1);

    var other = doc;
    other.chrome.sha256 = @splat('b');
    try Fixture.refusedFor(try f.withBenchmarks(&.{report}, &.{other}), "not the pinned one");
    other = doc;
    other.zig.product = "other";
    try Fixture.refusedFor(try f.withBenchmarks(&.{report}, &.{other}), "the engine is");
    other = doc;
    other.altered_zig_page = "block-flow";
    try Fixture.refusedFor(try f.withBenchmarks(&.{report}, &.{other}), "self-check");
    other = doc;
    other.viewport = .{ 1, 1 };
    try Fixture.refusedFor(try f.withBenchmarks(&.{report}, &.{other}), "viewport");
    other = doc;
    other.rounds = doc.rounds[1..];
    try Fixture.refusedFor(try f.withBenchmarks(&.{report}, &.{other}), "are planned");

    // A page that is slow may not be left out, and one that differs not be timed.
    other = doc;
    other.plan.pages = doc.plan.pages[1..];
    try Fixture.refusedFor(try f.withBenchmarks(&.{report}, &.{other}), "pages, but the paired report allows");
    const pages = try f.arena().dupe(runner.benchmark.plan.Page, doc.plan.pages);
    pages[0].page = "grid-tracks";
    other.plan.pages = pages;
    try Fixture.refusedFor(try f.withBenchmarks(&.{report}, &.{other}), "times \"grid-tracks\"");
    pages[0] = doc.plan.pages[0];
    pages[0].fixture_sha256 = @splat('0');
    try Fixture.refusedFor(try f.withBenchmarks(&.{report}, &.{other}), "not the page of this source");
    other = doc;
    other.plan.left_out = &.{};
    try Fixture.refusedFor(try f.withBenchmarks(&.{report}, &.{other}), "left out");

    // It has to say itself that a result was wrong. Then the board says so too.
    const rounds = try f.arena().dupe(timing.Round, doc.rounds);
    rounds[0].outcome = .wrong;
    rounds[0].first_ns = null;
    rounds[0].last_ns = null;
    other = doc;
    other.rounds = rounds;
    try Fixture.refusedFor(try f.withBenchmarks(&.{report}, &.{other}), "says \"no failure\" about itself");
    other.failure = try other.problem(f.arena());
    const board = try Fixture.accepted(try f.withBenchmarks(&.{report}, &.{other}));
    const text = try f.table(board);
    try testing.expect(std.mem.indexOf(u8, text, "  FAILED: 1 of ") != null);
    try testing.expect(std.mem.indexOf(u8, text, " 1/2 ") != null);

    const activity = try f.arena().dupe(timing.Activity, doc.activity);
    activity[0].foreign_cores = 3;
    other = doc;
    other.activity = activity;
    const noisy = try f.table(try Fixture.accepted(try f.withBenchmarks(&.{report}, &.{other})));
    try testing.expect(std.mem.indexOf(u8, noisy, "NOT QUIET: others used the machine in 1 of 1 stretches, up to 3.0 CPUs") != null);
    activity[0].foreign_cores = -1;
    try Fixture.refusedFor(try f.withBenchmarks(&.{report}, &.{other}), "not a number");

    const text_file = try f.written(doc);
    for ([_][2][]const u8{
        .{ try f.edit(text_file, "benchmark/2", "benchmark/1"), "only zig-browser-benchmark/2 is read" },
        .{ try f.edit(text_file, "{\"format\"", "{\"later\":1,\"format\""), "expected form" },
        .{ try f.edit(text_file, "{\"format\"", "{\"synthetic\":7,\"format\""), "not true or false" },
    }) |case| {
        const result = try scoreboard.build(f.arena(), .{
            .commit = commit,
            .synthetic = true,
            .paired = &.{.{ .name = "paired", .bytes = report }},
            .benchmarks = &.{.{ .name = "benchmark", .bytes = case[0] }},
        });
        try Fixture.refusedFor(result, case[1]);
    }
    const marked = try scoreboard.build(f.arena(), .{
        .commit = commit,
        .paired = &.{.{ .name = "paired", .bytes = report }},
        .benchmarks = &.{.{ .name = "benchmark", .bytes = try f.edit(text_file, "{\"format\"", "{\"synthetic\":true,\"format\"") }},
    });
    try Fixture.refusedFor(marked, "synthetic fixture");
}
