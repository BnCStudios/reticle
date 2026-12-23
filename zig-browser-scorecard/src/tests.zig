//! The two files in testdata were written by the real writers in
//! zig-browser-paired-v1 and zig-browser-wpt-v2 from made-up rows, so their
//! hashes check this package's own arithmetic. Other inputs are edits of them
//! or are sealed here with matching totals and hashes.

const std = @import("std");
const scoreboard = @import("root.zig");
const paired = scoreboard.paired;
const wpt = scoreboard.wpt;

const testing = std.testing;
const commit = "0123456789abcdef0123456789ABCDEF01234567";
const paired_file = @embedFile("testdata/paired-synthetic.json");
const wpt_file = @embedFile("testdata/wpt-synthetic.json");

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
            .wpt = if (card) |bytes| .{ .name = "wpt", .bytes = bytes } else null,
        });
    }

    fn board(self: *Fixture, reports: []const []const u8, card: ?[]const u8) !scoreboard.board.Board {
        switch (try self.build(reports, card)) {
            .board => |b| return b,
            .refused => |list| {
                for (list) |r| std.debug.print("refused {s}: {s}\n", .{ r.name, r.reason });
                return error.TestUnexpectedRefusal;
            },
        }
    }

    fn expectRefused(self: *Fixture, reports: []const []const u8, card: ?[]const u8, reason: []const u8) !void {
        switch (try self.build(reports, card)) {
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
        zig_product: []const u8 = "SyntheticFixture/1",
        viewport: [2]u32 = .{ 200, 150 },
        extra: ?u32 = null,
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
            .zig = .{ .product = options.zig_product, .sha256 = hash_a },
            .machine = .{ .host = options.host, .os = "none", .arch = "none", .cpu = "none" },
            .viewport = options.viewport,
            .box_tolerance_px = paired.box_tolerance_px,
            .summary = summary,
            .slices = rows,
            .same_engine = options.extra,
        }, .{});
    }
};

const hash_a: []const u8 = &@as([64]u8, @splat('a'));
const hash_b: []const u8 = &@as([64]u8, @splat('b'));

fn row(page: []const u8, slice: []const u8, status: paired.Status) paired.Row {
    return .{
        .page = page,
        .slice = slice,
        .status = status,
        .chrome_evidence_sha256 = hash_a,
        .zig_evidence_sha256 = if (status == .equal) hash_a else hash_b,
        .timing = .null,
    };
}

test "files from the real writers are recounted into separate classes" {
    var f: Fixture = .{};
    defer f.deinit();
    const board = try f.board(&.{paired_file}, wpt_file);

    const chrome = scoreboard.board.count(board.of(.same_machine_chrome));
    try testing.expectEqual(4, chrome.get(.equal));
    try testing.expectEqual(1, chrome.get(.different));
    try testing.expectEqual(1, chrome.get(.unsupported));
    try testing.expectEqual(2, chrome.get(.@"error"));
    const authored = scoreboard.board.count(board.of(.authored_case));
    try testing.expectEqual(2, authored.get(.pass));
    try testing.expectEqual(1, authored.get(.xfail));
    try testing.expectEqual(11, board.rows.len);

    var text: std.Io.Writer.Allocating = .init(f.arena());
    try board.writeText(&text.writer);
    try testing.expectEqualStrings(
        \\Source commit 0123456789abcdef0123456789ABCDEF01234567 (given by the caller; the inputs do not record a commit)
        \\
        \\Authored case (Zig only)
        \\                                  pass        fail       xfail       xpass unsupported       error       total
        \\  css                                1           0           1           0           0           0           2
        \\  js_engine                          1           0           0           0           0           0           1
        \\  total                              2           0           1           0           0           0           3
        \\
        \\Same-machine Chrome comparison
        \\                                 equal   different unsupported       error       total
        \\  box                                1           0           0           1           2
        \\  dom                                2           0           0           0           2
        \\  pixels                             0           1           0           1           2
        \\  style                              1           0           1           0           2
        \\  total                              4           1           1           2           8
        \\
        \\Upstream standard file: not measured (this program has no reader for such a report yet)
        \\
        \\Same-engine human/agent comparison: not measured (this program has no reader for such a report yet)
        \\
        \\
    , text.written()[0..std.mem.indexOf(u8, text.written(), "paired report").?]);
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
    const other = try f.sealed(&.{ row("z-page", "dom", .equal), row("a-page", "dom", .different) }, .{});
    const one = try (try f.board(&.{ paired_file, other }, wpt_file)).json(f.arena());
    const two = try (try f.board(&.{ other, paired_file }, wpt_file)).json(f.arena());
    try testing.expectEqualStrings(one, two);

    const doc = try std.json.parseFromSliceLeaky(std.json.Value, f.arena(), one, .{});
    const claimed = doc.object.get("scoreboard_sha256").?.string;
    const zeros: [64]u8 = @splat('0');
    try testing.expectEqualStrings(claimed, try scoreboard.input.sha256(f.arena(), try f.edit(one, claimed, &zeros)));
    try testing.expectEqualStrings(commit, doc.object.get("source_commit").?.string);

    const rows = doc.object.get("rows").?.array.items;
    try testing.expectEqual(13, rows.len);
    try testing.expectEqualStrings("Authored case (Zig only)", rows[0].object.get("compared").?.string);
    try testing.expectEqualStrings("Same-machine Chrome comparison", rows[3].object.get("compared").?.string);
    try testing.expectEqualStrings("a-page", rows[5].object.get("name").?.string);
    try testing.expectEqualStrings("z-page", rows[8].object.get("name").?.string);
    try testing.expect(std.mem.indexOf(u8, one, "percent") == null and std.mem.indexOf(u8, one, "pct") == null);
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
    try testing.expect(std.mem.indexOf(u8, text.written(), "\n  event-log                          1           0           1           0           2\n") != null);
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
    try f.expectRefused(&.{ first, try f.sealed(&.{row("c", "dom", .equal)}, .{ .zig_product = "OtherEngine/4" }) }, null, "measures OtherEngine/4, but another");
    try f.expectRefused(&.{ first, try f.sealed(&.{row("c", "dom", .equal)}, .{ .viewport = .{ 9, 9 } }) }, null, "another viewport");
}

test "paired reports whose claims do not follow from their rows are refused" {
    var f: Fixture = .{};
    defer f.deinit();
    const Case = struct { []const u8, []const u8, []const u8 };
    for ([_]Case{
        .{ "zig-browser-paired-v1", "zig-browser-paired-v2", "unknown format \"zig-browser-paired-v2\"" },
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
        .{ "\"paired\": 5", "\"paired\": 8", "summary for \"all\"" },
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
    var silent = row("b", "dom", .@"error");
    silent.zig_evidence_sha256 = null;
    for ([_]struct { []const paired.Row, []const u8 }{
        .{ &.{ good, good }, "duplicate row a/dom" },
        .{ &.{ good, one_sided }, "without evidence from Zig" },
        .{ &.{ good, unequal }, "evidence hashes say otherwise" },
        .{ &.{ good, no_difference }, "evidence hashes say otherwise" },
        .{ &.{ good, bad_hash }, "Zig evidence is not a SHA-256" },
        .{ &.{ good, row("b", "all", .equal) }, "may not be called" },
        .{ &.{ good, row("b\x1b[2J", "dom", .equal) }, "bad page name \"b?[2J\"" },
        .{ &.{ good, row("b", "dom equal", .equal) }, "bad slice name" },
        .{ &.{ good, row("b", &@as([201]u8, @splat('x')), .equal) }, "bad slice name" },
        .{ &.{silent}, "incomplete run: zig returned no evidence" },
        .{ &.{}, "incomplete run: chrome returned no evidence" },
    }) |case| {
        errdefer std.debug.print("case: {s}\n", .{case[1]});
        try f.expectRefused(&.{try f.sealed(case[0], .{})}, null, case[1]);
    }
}

test "wpt-v2 scorecards whose claims do not follow from their cases are refused" {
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
        .gate = .{ .passed = false },
    }, .{ .emit_null_optional_fields = false });
    const board = try f.board(&.{}, text);
    try testing.expectEqual(1, scoreboard.board.count(board.of(.authored_case)).get(.fail));
    var table: std.Io.Writer.Allocating = .init(f.arena());
    try board.writeText(&table.writer);
    try testing.expect(std.mem.indexOf(u8, table.written(), "its own gate FAILED") != null);
    try f.expectRefused(&.{}, try f.edit(text, "\"passed\":false", "\"passed\":true"), "claims to pass although");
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
        const result = try scoreboard.build(scratch.allocator(), .{ .commit = commit, .paired = &.{.{ .name = "cut", .bytes = paired_file[0..len] }} });
        try testing.expect(result == .refused);
    }
    for (0..paired_file.len) |at| {
        var scratch: std.heap.ArenaAllocator = .init(testing.allocator);
        defer scratch.deinit();
        const bytes = try scratch.allocator().dupe(u8, paired_file);
        bytes[at] = if (bytes[at] == '9') '8' else '9';
        switch (try scoreboard.build(scratch.allocator(), .{ .commit = commit, .paired = &.{.{ .name = "flip", .bytes = bytes }} })) {
            .refused => {},
            .board => |b| {
                try testing.expectEqual(8, b.rows.len);
                try testing.expectEqual(4, scoreboard.board.count(b.rows).get(.equal));
            },
        }
    }
}

test "all refused files are reported together" {
    var f: Fixture = .{};
    defer f.deinit();
    const result = try f.build(&.{ "{}", paired_file, "[]" }, "{}");
    try testing.expectEqual(3, result.refused.len);
    const many: [scoreboard.max_paired + 1][]const u8 = @splat(paired_file);
    try f.expectRefused(&many, null, "too many");
}

test "running out of memory at any point is reported as such" {
    try testing.checkAllAllocationFailures(testing.allocator, struct {
        fn run(gpa: std.mem.Allocator) !void {
            var arena: std.heap.ArenaAllocator = .init(gpa);
            defer arena.deinit();
            const result = try scoreboard.build(arena.allocator(), .{
                .commit = commit,
                .paired = &.{.{ .name = "paired", .bytes = paired_file }},
                .wpt = .{ .name = "wpt", .bytes = wpt_file },
            });
            _ = try result.board.json(arena.allocator());
        }
    }.run, .{});
}
