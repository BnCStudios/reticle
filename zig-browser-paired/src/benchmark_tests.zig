//! The rules a benchmark is judged by, on made-up rounds.

const std = @import("std");
const paired = @import("paired");

const testing = std.testing;
const plan_mod = paired.benchmark.plan;
const report = paired.benchmark.report;
const statistics = paired.benchmark.statistics;
const judge = paired.judge;

const small: plan_mod.Plan = .{
    .seed = 7,
    .cold_rounds = 2,
    .warm_blocks = 4,
    .warmup_rounds = 1,
    .warm_rounds = 10,
    .memory_runs = 2,
    .memory_passes = 2,
    .pages = &.{
        .{ .page = "block-flow", .kind = .static, .fixture_sha256 = @splat('a') },
        .{ .page = "float-clear", .kind = .static, .fixture_sha256 = @splat('b') },
        .{ .page = "input-button-click", .kind = .interaction, .fixture_sha256 = @splat('c') },
    },
    .left_out = &.{},
};

/// A whole run in which Chrome always takes 40 ms and our engine 5 ms.
fn whole(arena: std.mem.Allocator, plan: plan_mod.Plan) !report.Document {
    const planned = try report.plannedRounds(arena, plan);
    const rounds = try arena.alloc(report.Round, planned.len);
    for (rounds, planned) |*r, p| {
        const last: u64 = if (plan_mod.turn(p.block).engine == .chrome) 40_000_000 else 5_000_000;
        r.* = .{
            .section = p.section,
            .block = p.block,
            .page = p.page,
            .round = p.round,
            .outcome = .exact,
            .first_ns = if (p.section == .cold or p.kind == .interaction) last / 2 else null,
            .last_ns = last,
        };
    }
    var memory: std.ArrayList(report.Memory) = .empty;
    for (0..plan.blocks(.memory)) |block| for (std.enums.values(report.Scenario)) |scenario| try memory.append(arena, .{
        .block = @intCast(block),
        .scenario = scenario,
        .outcome = .exact,
        .peak = 1 << 20,
        .pss_highest = 2 << 20,
        .cpu_ns = 1000,
    });
    var activity: std.ArrayList(report.Activity) = .empty;
    for ([_]plan_mod.Section{ .cold, .warm }) |section| {
        if (plan.blocks(section) > 0) try activity.append(arena, .{
            .section = section,
            .first_block = 0,
            .last_block = @intCast(plan.blocks(section) - 1),
            .wall_ns = 1,
            .foreign_cores = 0,
            .pressure = 0,
            .io_pressure = 0,
            .load_before = 0,
            .load_after = 0,
        });
    }
    return .{
        .failure = null,
        .correctness_sha256 = @splat('d'),
        .chrome = .{ .product = "c", .sha256 = @splat('e'), .flags = &.{} },
        .zig = .{ .product = "z", .sha256 = @splat('f'), .flags = &.{} },
        .machine = .{ .host = "h", .os = "o", .arch = "a", .cpu = "c", .logical_cpus = 1, .allowed_cpus = "0", .governor = null },
        .viewport = paired.pages.viewport,
        .plan = plan,
        .activity = activity.items,
        .rounds = rounds,
        .memory = memory.items,
    };
}

fn expectGap(arena: std.mem.Allocator, doc: report.Document, text: []const u8) !void {
    const why = try doc.gap(arena) orelse return error.TestGapNotFound;
    if (std.mem.indexOf(u8, why, text) == null) {
        std.debug.print("expected: {s}\nfound: {s}\n", .{ text, why });
        return error.TestOtherGap;
    }
}

test "both browsers and both halves of each get the same turns" {
    var totals: [2][2]usize = @splat(@splat(0));
    var positions: [2]usize = @splat(0);
    for (0..8) |i| {
        const turn = plan_mod.turn(i);
        totals[@backingInt(turn.engine)][@backingInt(turn.arm)] += 1;
        positions[@backingInt(turn.engine)] += i;
        // Any four in a row from a multiple of four are balanced as well.
        if (i % 4 == 0) for ([_]paired.report.Side{ .chrome, .zig }) |side| {
            var arms: [2]usize = @splat(0);
            for (i..i + 4) |j| if (plan_mod.turn(j).engine == side) {
                arms[@backingInt(plan_mod.turn(j).arm)] += 1;
            };
            try testing.expectEqual([2]usize{ 1, 1 }, arms);
        };
    }
    try testing.expectEqual([2][2]usize{ .{ 2, 2 }, .{ 2, 2 } }, totals);
    // Neither browser is on average measured later than the other.
    try testing.expectEqual(positions[0], positions[1]);
}

test "a plan that gives one side more, or decides nothing, is not usable" {
    try small.check();
    inline for (.{
        .{ "warm_blocks", 6, error.UnevenBlocks },   .{ "cold_rounds", 3, error.UnevenBlocks },     .{ "memory_runs", 1, error.UnevenBlocks },
        .{ "warm_rounds", 0, error.NothingPlanned }, .{ "memory_passes", 1, error.NothingPlanned }, .{ "warm_rounds", 100_000, error.TooLarge },
    }) |case| {
        var plan = small;
        @field(plan, case[0]) = case[1];
        try testing.expectError(case[2], plan.check());
    }
}

test "a page never follows itself and every round has every page" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var plan = small;
    plan.warm_rounds = 200;
    var before: []const u8 = "";
    var orders: std.StringHashMapUnmanaged(void) = .empty;
    const rounds = try report.plannedRounds(arena, plan);
    for (rounds[plan.blocks(.cold)..], 0..) |r, i| {
        if (r.block == 0) try testing.expect(!std.mem.eql(u8, r.page, before));
        before = r.page;
        if (i % 3 != 0) continue;
        const three = rounds[plan.blocks(.cold) + i ..][0..3];
        for ([_][2]usize{ .{ 0, 1 }, .{ 0, 2 }, .{ 1, 2 } }) |pair| try testing.expect(!std.mem.eql(u8, three[pair[0]].page, three[pair[1]].page));
        try orders.put(arena, r.page, {});
    }
    try testing.expectEqual(3, orders.count());
}

/// Rows of the comparison that make every page usable.
fn equalRows(arena: std.mem.Allocator) ![]plan_mod.Row {
    var rows: std.ArrayList(plan_mod.Row) = .empty;
    for (&paired.pages.all) |*p| for (judge.static_slices) |slice| try rows.append(arena, .{ .page = p.id, .slice = slice, .status = .equal });
    for (&paired.interactions.all) |*item| for (item.slices()) |slice| try rows.append(arena, .{ .page = item.id, .slice = slice, .status = .equal });
    return rows.items;
}

test "only pages where both browsers did the same work are timed" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const rows = try equalRows(arena);

    const Check = struct {
        fn reason(a: std.mem.Allocator, given: []const plan_mod.Row, page: []const u8) !?[]const u8 {
            const selection = try plan_mod.select(a, given);
            try testing.expectEqual(paired.pages.all.len + paired.interactions.all.len, selection.pages.len + selection.left_out.len);
            for (selection.pages) |p| if (std.mem.eql(u8, p.page, page)) return null;
            for (selection.left_out) |p| if (std.mem.eql(u8, p.page, page)) return p.reason;
            return error.TestPageForgotten;
        }
        fn set(given: []plan_mod.Row, page: []const u8, slice: ?judge.Slice, status: judge.Status) void {
            for (given) |*row| if (std.mem.eql(u8, row.page, page) and (slice == null or row.slice == slice.?)) {
                row.status = status;
            };
        }
    };
    try testing.expectEqual(null, try Check.reason(arena, rows, "block-flow"));
    try testing.expectEqual(null, try Check.reason(arena, rows, "input-button-click"));
    // The fragment stays in the document; the link does not.
    try testing.expectEqual(null, try Check.reason(arena, rows, "input-link-fragment"));
    try testing.expect(std.mem.indexOf(u8, try Check.reason(arena, rows, "input-link-click") orelse "none", "another document") != null);

    Check.set(rows, "block-flow", .box, .different);
    try testing.expectEqualStrings("box is different", try Check.reason(arena, rows, "block-flow") orelse "none");
    Check.set(rows, "float-clear", .style, .unsupported);
    try testing.expectEqualStrings("style is unsupported", try Check.reason(arena, rows, "float-clear") orelse "none");
    Check.set(rows, "input-button-click", .url, .input_independent);
    try testing.expectEqual(null, try Check.reason(arena, rows, "input-button-click"));
    Check.set(rows, "input-button-click", null, .input_independent);
    try testing.expectEqualStrings("the input changes nothing", try Check.reason(arena, rows, "input-button-click") orelse "none");
    try testing.expectEqualStrings("dom was not compared", try Check.reason(arena, rows[1..], "block-flow") orelse "none");

    try testing.expect(!std.mem.eql(u8, &plan_mod.fixtureHash("block-flow").?, &plan_mod.fixtureHash("float-clear").?));
    try testing.expectEqual(null, plan_mod.fixtureHash("nothing"));
}

test "percentiles are nearest ranks" {
    var values: [200]u64 = undefined;
    for (&values, 1..) |*v, i| v.* = i;
    try testing.expectEqual(100, statistics.nearestRank(&values, 50));
    try testing.expectEqual(190, statistics.nearestRank(&values, 95));
    try testing.expectEqual(19, statistics.nearestRank(values[0..20], 95));
    try testing.expectEqual(10, statistics.nearestRank(values[0..10], 95));
    try testing.expectEqual(2, statistics.nearestRank(values[0..3], 50));
    try testing.expectEqual(1, statistics.nearestRank(values[0..1], 50));
}

/// Two processes for each half, `base` and up, `step` higher in each process.
fn halves(arena: std.mem.Allocator, rounds: usize, base: u64, step: u64) !statistics.Halves {
    var out: statistics.Halves = undefined;
    for (&out, 0..) |*half, h| {
        const clusters = try arena.alloc([]const u64, 2);
        for (clusters, 0..) |*cluster, c| {
            const values = try arena.alloc(u64, rounds);
            for (values, 0..) |*v, i| v.* = base + (h * 2 + c) * step + i % 5;
            cluster.* = values;
        }
        half.* = clusters;
    }
    return out;
}

test "a winner needs enough right rounds and more than the noise" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const Case = struct { statistics.Halves, statistics.Halves, bool, statistics.Verdict };
    const cases = [_]Case{
        .{ try halves(arena, 10, 1000, 0), try halves(arena, 10, 500, 0), true, .zig_lower },
        .{ try halves(arena, 10, 500, 0), try halves(arena, 10, 1000, 0), true, .chrome_lower },
        .{ try halves(arena, 10, 1000, 0), try halves(arena, 10, 1000, 0), true, .no_difference },
        .{ try halves(arena, 10, 1000, 0), try halves(arena, 10, 500, 0), false, .failed },
        // 16 rounds each.
        .{ try halves(arena, 4, 1000, 0), try halves(arena, 4, 500, 0), true, .too_few_rounds },
        // The halves of one browser differ by 200, and the browsers by 100.
        .{ try halves(arena, 10, 1000, 100), try halves(arena, 10, 1400, 0), true, .no_difference },
        // Our engine is only different from itself.
        .{ try halves(arena, 10, 1400, 0), try halves(arena, 10, 1000, 100), true, .no_difference },
        .{ try halves(arena, 10, 1000, 0), .{ &.{}, &.{} }, true, .failed },
    };
    for (cases, 0..) |case, i| {
        errdefer std.debug.print("case {d}\n", .{i});
        const results = try statistics.compare(arena, case[0], case[1], case[2]);
        try testing.expectEqual(case[3], results.get(.p50).verdict);
        try testing.expectEqualDeep(results, try statistics.compare(arena, case[0], case[1], case[2]));
    }

    // Forty rounds, but from one process for each half.
    const one = try halves(arena, 20, 1000, 0);
    const other = try halves(arena, 20, 500, 0);
    const few = try statistics.compare(arena, .{ one[0][0..1], one[1][0..1] }, .{ other[0][0..1], other[1][0..1] }, true);
    try testing.expectEqual(.too_few_rounds, few.get(.p50).verdict);

    // Many zeros make the middle one zero, which no clock can have measured.
    const zero = try statistics.compare(arena, try halves(arena, 1, 0, 0), try halves(arena, 10, 5, 0), true);
    try testing.expectEqual(.failed, zero.get(.p50).verdict);

    const results = try statistics.compare(arena, cases[0][0], cases[0][1], true);
    const p50 = results.get(.p50);
    try testing.expectEqual(1002, p50.chrome.value.?);
    try testing.expectEqual(502, p50.zig.value.?);
    try testing.expectEqual(1004, results.get(.p95).chrome.value.?);
    try testing.expect(p50.difference.?.low <= -500 and p50.difference.?.high >= -500 and p50.difference.?.high < -400);
    try testing.expect(p50.chrome.interval.?.low >= 1000 and p50.chrome.interval.?.high <= 1004);
}

test "whole processes are drawn, not only rounds" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    // The middle one is near 1300, and near 1000 when the first process is
    // drawn twice. Rounds alone would hardly move it.
    const spread = try halves(arena, 100, 1000, 300);
    const interval = (try statistics.compare(arena, spread, spread, true)).get(.p50).chrome.interval.?;
    try testing.expect(interval.low < 1010 and interval.high >= 1300);
}

test "a run that is not exactly its plan has a gap" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const good = try whole(arena, small);
    try testing.expectEqual(null, try good.gap(arena));
    try testing.expectEqual(null, try good.problem(arena));

    var doc = good;
    doc.rounds = good.rounds[0 .. good.rounds.len - 1];
    try expectGap(arena, doc, "are planned");
    const Edit = struct {
        fn round(a: std.mem.Allocator, from: report.Document, index: usize, comptime name: []const u8, value: anytype) !report.Document {
            const rounds = try a.dupe(report.Round, from.rounds);
            @field(rounds[index], name) = value;
            var out = from;
            out.rounds = rounds;
            return out;
        }
    };
    const last = good.rounds.len - 1;
    try expectGap(arena, try Edit.round(arena, good, last, "round", 0), "not the planned one");
    try expectGap(arena, try Edit.round(arena, good, last, "block", 2), "not the planned one");
    try expectGap(arena, try Edit.round(arena, good, 0, "section", .warm), "not the planned one");
    try expectGap(arena, try Edit.round(arena, good, 0, "page", "input-tab"), "not the planned one");
    // A round that failed has no time, and one with a time did not fail.
    try expectGap(arena, try Edit.round(arena, good, last, "outcome", .wrong), "times without the right result");
    try expectGap(arena, try Edit.round(arena, good, last, "last_ns", null), "times without the right result");
    try expectGap(arena, try Edit.round(arena, good, 0, "first_ns", null), "times without the right result");
    try expectGap(arena, try Edit.round(arena, good, 0, "first_ns", 1 << 40), "ended before it began");

    doc = good;
    doc.memory = good.memory[1..];
    try expectGap(arena, doc, "memory reading");
    const memory = try arena.dupe(report.Memory, good.memory);
    memory[3].peak = null;
    doc.memory = memory;
    try expectGap(arena, doc, "without the right results");
    doc = good;
    doc.activity = good.activity[0..1];
    try expectGap(arena, doc, "not watched");
    const short = try arena.dupe(report.Activity, good.activity);
    short[1].last_block -= 1;
    doc.activity = short;
    try expectGap(arena, doc, "not watched");
    doc = good;
    doc.plan.warm_blocks = 3;
    try expectGap(arena, doc, "cannot be used");
}

test "a first look names no winner, however many pages it starts with" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var pages: [10]plan_mod.Page = undefined;
    for (&pages, 0..) |*page, i| page.* = .{ .page = try std.fmt.allocPrint(arena, "page-{d}", .{i}), .kind = .static, .fixture_sha256 = @splat('a') };
    var plan = small;
    plan.pages = &pages;
    plan.warm_blocks = 0;
    plan.memory_runs = 0;
    for ([_]u32{ 2, 20 }, [_]statistics.Verdict{ .too_few_rounds, .zig_lower }) |rounds, verdict| {
        plan.cold_rounds = rounds;
        const ready = (try report.summarize(arena, try whole(arena, plan)))[0];
        try testing.expectEqual(.ready, ready.metric);
        try testing.expectEqual(rounds * 10, ready.zig.exact);
        for (ready.results.values) |result| try testing.expectEqual(verdict, result.verdict);
    }
}

test "every page is visited equally often where memory is read" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var visits = [_]usize{ 0, 0, 0 };
    const expected = [_][3]usize{ .{ 0, 0, 0 }, .{ 1, 0, 0 }, .{ 1, 1, 1 }, .{ 2, 2, 2 } };
    for (std.enums.values(report.Scenario), expected) |scenario, after| {
        for (try small.memoryVisits(arena, scenario)) |page| visits[page] += 1;
        try testing.expectEqual(after, visits);
    }
}

test "one wrong result fails the run and decides its row" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var doc = try whole(arena, small);
    const rounds = try arena.dupe(report.Round, doc.rounds);
    const hit = for (rounds) |*r| {
        if (r.section == .warm and r.round == 5 and plan_mod.turn(r.block).engine == .zig and std.mem.eql(u8, r.page, "float-clear")) break r;
    } else unreachable;
    hit.outcome = .wrong;
    hit.last_ns = null;
    doc.rounds = rounds;
    try testing.expectEqual(null, try doc.gap(arena));
    try testing.expect(std.mem.startsWith(u8, try doc.problem(arena) orelse "none", "1 of "));

    for (try report.summarize(arena, doc)) |row| {
        const failed = row.metric == .warm_page and std.mem.eql(u8, row.name, "float-clear");
        try testing.expectEqual(row.chrome.planned, row.chrome.exact);
        try testing.expectEqual(@as(usize, if (failed) 1 else 0), row.zig.planned - row.zig.exact);
        for (std.enums.values(statistics.Percentile)) |p| {
            const verdict = row.results.get(p).verdict;
            try testing.expectEqual(failed, verdict == .failed);
            if (failed) {
                var text: std.Io.Writer.Allocating = .init(arena);
                try report.writeRow(&text.writer, row);
                try testing.expect(std.mem.indexOf(u8, text.written(), " 19/20 ") != null);
                try testing.expect(std.mem.indexOf(u8, text.written(), "failed") != null);
            }
        }
    }

    // An altered page that nobody noticed is a failure of the check itself.
    doc = try whole(arena, small);
    doc.altered_zig_page = "float-clear";
    try testing.expectEqualStrings("the altered page was not noticed", try doc.problem(arena) orelse "none");
}

test "rows count what was planned, without the warm-up" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var doc = try whole(arena, small);
    const rounds = try arena.dupe(report.Round, doc.rounds);
    // A slow first round of a process is kept, but is no result.
    for (rounds) |*r| if (r.section == .warm and r.round == 0) {
        r.last_ns = 1 << 50;
    };
    doc.rounds = rounds;
    const rows = try report.summarize(arena, doc);
    var seen: std.enums.EnumArray(report.Metric, usize) = .initFill(0);
    for (rows) |row| {
        seen.getPtr(row.metric).* += 1;
        const planned: usize = switch (row.metric) {
            .ready => 4,
            .first_page, .memory_peak, .memory_pss, .cpu_time => 2,
            .warm_page, .interaction_state, .interaction_pixels => 20,
        };
        try testing.expectEqual(report.Count{ .planned = planned, .exact = planned }, row.chrome);
        try testing.expectEqual(report.Count{ .planned = planned, .exact = planned }, row.zig);
        const result = row.results.get(.p95);
        switch (row.metric) {
            .warm_page, .interaction_pixels, .first_page => {
                try testing.expectEqual(40_000_000, result.chrome.value.?);
                try testing.expectEqual(5_000_000, result.zig.value.?);
            },
            .interaction_state, .ready => try testing.expectEqual(20_000_000, result.chrome.value.?),
            .memory_peak => try testing.expectEqual(1 << 20, result.zig.value.?),
            .memory_pss => try testing.expectEqual(2 << 20, result.zig.value.?),
            .cpu_time => try testing.expectEqual(1000, result.zig.value.?),
        }
    }
    try testing.expectEqual([8]usize{ 1, 2, 2, 1, 1, 4, 4, 4 }, seen.values);
}

test "a busy machine is said to be busy" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var doc = try whole(arena, small);
    try testing.expect(doc.isQuiet());
    inline for (.{ "foreign_cores", "pressure" }) |name| {
        const activity = try arena.dupe(report.Activity, doc.activity);
        @field(activity[1], name) = 1.01;
        var busy = doc;
        busy.activity = activity;
        try testing.expect(!busy.isQuiet());
    }
}

test "a file is read back as it was written" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const doc = try whole(arena, small);
    var out: std.Io.Writer.Allocating = .init(arena);
    try doc.write(&out.writer);
    try testing.expect(std.mem.startsWith(u8, out.written(), "{\"format\":\"zig-browser-benchmark/2\","));
    try testing.expectEqualDeep(doc, try std.json.parseFromSliceLeaky(report.Document, arena, out.written(), .{}));
}

const Peer = struct {
    incoming: []const u8,

    fn link(self: *Peer) paired.session.Link {
        return .{ .ctx = self, .sendFn = send, .recvFn = recv };
    }
    fn send(_: *anyopaque, _: []const u8) anyerror!void {}
    fn recv(ctx: *anyopaque, buf: []u8) anyerror!usize {
        const self: *Peer = @ptrCast(@alignCast(ctx));
        const n = @min(buf.len, self.incoming.len);
        @memcpy(buf[0..n], self.incoming[0..n]);
        self.incoming = self.incoming[n..];
        return n;
    }
};

test "a session goes on in another arena, also in the middle of a message" {
    var old: std.heap.ArenaAllocator = .init(testing.allocator);
    var new: std.heap.ArenaAllocator = .init(testing.allocator);
    defer new.deinit();
    var peer: Peer = .{ .incoming = "{\"id\":1,\"result\":{}}\x00{\"id\":2,\"res" };
    var s: paired.session.Session = .init(old.allocator(), peer.link());
    s.session_id = try old.allocator().dupe(u8, "tab");
    const first = try s.send("A.a", paired.session.NoParams{});
    const second = try s.send("A.b", paired.session.NoParams{});
    _ = try s.wait(first);
    try s.moveTo(new.allocator());
    // Freed memory is overwritten in the modes with safety.
    old.deinit();
    peer.incoming = "ult\":{\"x\":5}}\x00";
    const reply = try s.wait(second);
    try testing.expectEqual(5, reply.result.object.get("x").?.integer);
    try testing.expectEqualStrings("tab", s.session_id.?);
    try testing.expectEqual(3, try s.send("A.c", paired.session.NoParams{}));
}
