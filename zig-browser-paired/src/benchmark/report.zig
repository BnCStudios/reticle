//! The benchmark's file. It holds raw samples and no percentile, so that
//! whoever reads it has to work them out.

const std = @import("std");
const plan = @import("plan.zig");
const statistics = @import("statistics.zig");
const Side = @import("../report.zig").Side;

/// A change to what a report means needs a new one.
pub const format_name = "zig-browser-benchmark/2";

/// More than this and the machine was not ours alone.
pub const quiet = struct {
    pub const foreign_cores: f64 = 1.0;
    /// Share of the time in which some runnable process had to wait for a CPU.
    pub const pressure: f64 = 0.05;
};

pub const Executable = struct {
    product: []const u8,
    sha256: [64]u8,
    flags: []const []const u8,
    optimize: ?[]const u8 = null,
};

pub const Machine = struct {
    host: []const u8,
    os: []const u8,
    arch: []const u8,
    cpu: []const u8,
    logical_cpus: u32,
    /// The CPUs both browsers may run on.
    allowed_cpus: []const u8,
    /// Null where the kernel does not say, as in most virtual machines.
    governor: ?[]const u8,
};

/// What the machine did while a run of blocks was timed.
pub const Activity = struct {
    section: plan.Section,
    first_block: u32,
    last_block: u32,
    wall_ns: u64,
    /// CPUs that were busy with something else than the benchmark, or taken by
    /// the hypervisor.
    foreign_cores: f64,
    pressure: f64,
    /// The same for the disk. It judges nothing, because a browser that writes
    /// its profile raises it as well.
    io_pressure: f64,
    load_before: f64,
    load_after: f64,

    pub fn isQuiet(self: Activity) bool {
        return self.foreign_cores <= quiet.foreign_cores and self.pressure <= quiet.pressure;
    }
};

pub const Outcome = enum { exact, wrong, @"error" };

/// One timed visit. The times are null unless the outcome is exact.
pub const Round = struct {
    section: plan.Section,
    block: u32,
    page: []const u8,
    /// Within the block, from zero.
    round: u32,
    outcome: Outcome,
    detail: []const u8 = "",
    /// Cold: the browser answered its first message. Interaction: the page
    /// said that it is in the right state. Null for a warm static page.
    first_ns: ?u64 = null,
    /// The right pixels were received.
    last_ns: ?u64 = null,
    /// Questions asked beyond the ones a browser needs that is done at once.
    retries: u32 = 0,
};

pub const Scenario = plan.Scenario;

/// Bytes, all from the browser's own cgroup except `pss_highest`.
pub const Memory = struct {
    block: u32,
    scenario: Scenario,
    outcome: Outcome,
    detail: []const u8 = "",
    /// The highest since the start, kept by the kernel.
    peak: ?u64 = null,
    current: ?u64 = null,
    anon: ?u64 = null,
    file: ?u64 = null,
    shmem: ?u64 = null,
    kernel: ?u64 = null,
    /// The highest sampled sum over its processes since the start. Unlike
    /// `peak` it has a share of files that were already in memory.
    pss_highest: ?u64 = null,
    pss_samples: u32 = 0,
    processes: u32 = 0,
    /// CPU time used since the start, summed over all CPUs.
    cpu_ns: ?u64 = null,
};

pub const Document = struct {
    format: []const u8 = format_name,
    /// Why the run as a whole does not count, or null.
    failure: ?[]const u8,
    /// Of the paired report made in the same run, before the first clock.
    correctness_sha256: [64]u8,
    /// This page was altered on our side, to prove that a wrong result shows.
    altered_zig_page: ?[]const u8 = null,
    chrome: Executable,
    zig: Executable,
    machine: Machine,
    viewport: [2]u32,
    plan: plan.Plan,
    activity: []const Activity,
    rounds: []const Round,
    memory: []const Memory,

    pub fn write(self: Document, w: *std.Io.Writer) !void {
        try std.json.Stringify.value(self, .{}, w);
        try w.writeByte('\n');
    }

    /// Whether nobody else used the machine during any timed block. Says
    /// nothing about memory, which does not depend on it.
    pub fn isQuiet(self: Document) bool {
        for (self.activity) |a| if (!a.isQuiet()) return false;
        return true;
    }

    /// Why the file is not a whole run of its own plan, or null. Rounds with a
    /// wrong result belong to a whole run.
    pub fn gap(self: Document, arena: std.mem.Allocator) !?[]const u8 {
        self.plan.check() catch |err| return try std.fmt.allocPrint(arena, "the plan cannot be used: {t}", .{err});
        const planned = try plannedRounds(arena, self.plan);
        if (self.rounds.len != planned.len) return try std.fmt.allocPrint(arena, "{d} rounds, but {d} are planned", .{ self.rounds.len, planned.len });
        for (self.rounds, planned, 0..) |r, p, i| if (try unlike(arena, i, r, p)) |text| return text;

        const scenarios = std.enums.values(Scenario);
        if (self.memory.len != self.plan.blocks(.memory) * scenarios.len) return "not every planned memory reading is there";
        for (self.memory, 0..) |reading, i| {
            if (reading.block != i / scenarios.len or reading.scenario != scenarios[i % scenarios.len]) return "a memory reading is not the planned one";
            const whole = reading.peak != null and reading.pss_highest != null and reading.cpu_ns != null;
            if ((reading.outcome == .exact) != whole) return "a memory reading has values without the right results, or none with them";
        }
        // Every timed block must lie in exactly one stretch.
        for ([_]plan.Section{ .cold, .warm }) |section| {
            var covered: usize = 0;
            for (self.activity) |a| {
                if (a.section != section) continue;
                if (a.first_block != covered or a.last_block < a.first_block) return "the machine was not watched in every block";
                covered = @as(usize, a.last_block) + 1;
            }
            if (covered != self.plan.blocks(section)) return "the machine was not watched in every block";
        }
        return null;
    }

    fn unlike(arena: std.mem.Allocator, index: usize, r: Round, p: PlannedRound) !?[]const u8 {
        if (r.section != p.section or r.block != p.block or r.round != p.round or !std.mem.eql(u8, r.page, p.page)) {
            return try std.fmt.allocPrint(arena, "round {d} is not the planned one: {t} block {d}, {s}, round {d}", .{ index, p.section, p.block, p.page, p.round });
        }
        const right = r.outcome == .exact;
        const has_first = right and (p.section == .cold or p.kind == .interaction);
        if ((r.last_ns != null) != right or (r.first_ns != null) != has_first) {
            return try std.fmt.allocPrint(arena, "round {d} has times without the right result, or none with it", .{index});
        }
        if (has_first and r.first_ns.? > r.last_ns.?) return try std.fmt.allocPrint(arena, "round {d} ended before it began", .{index});
        return null;
    }

    /// Why a whole run does not count, or null.
    pub fn problem(self: Document, arena: std.mem.Allocator) !?[]const u8 {
        if (try self.gap(arena)) |text| return text;
        var failed: usize = 0;
        for (self.rounds) |r| failed += @intFromBool(r.outcome != .exact);
        for (self.memory) |m| failed += @intFromBool(m.outcome != .exact);
        if (failed > 0) return try std.fmt.allocPrint(arena, "{d} of {d} rounds and memory readings did not end on the right result", .{ failed, self.rounds.len + self.memory.len });
        if (self.altered_zig_page != null) return "the altered page was not noticed";
        return null;
    }
};

pub const PlannedRound = struct {
    section: plan.Section,
    block: u32,
    page: []const u8,
    kind: plan.Kind,
    round: u32,
};

/// Every round of a plan that passed its check, in the order they are taken.
pub fn plannedRounds(arena: std.mem.Allocator, p: plan.Plan) ![]const PlannedRound {
    var out: std.ArrayList(PlannedRound) = .empty;
    const cold = try p.coldPages(arena);
    for (0..p.cold_rounds / 2) |group| {
        for (try p.order(arena, cold.len, group, null), 0..) |page, at| for (0..4) |i| try out.append(arena, .{
            .section = .cold,
            .block = @intCast((group * cold.len + at) * 4 + i),
            .page = cold[page],
            .kind = .static,
            .round = 0,
        });
    }
    for (0..p.warm_blocks) |block| {
        var previous: ?usize = null;
        for (0..p.warmup_rounds + p.warm_rounds) |round| {
            const order = try p.order(arena, p.pages.len, warmStream(block, round), previous);
            previous = order[order.len - 1];
            for (order) |page| try out.append(arena, .{
                .section = .warm,
                .block = @intCast(block),
                .page = p.pages[page].page,
                .kind = p.pages[page].kind,
                .round = @intCast(round),
            });
        }
    }
    return out.items;
}

/// Different numbers for every round of a run, apart from the cold ones.
pub fn warmStream(block: usize, round: usize) u64 {
    return (@as(u64, block + 1) << 32) + round;
}

pub const Metric = enum {
    ready,
    first_page,
    warm_page,
    interaction_state,
    interaction_pixels,
    memory_peak,
    memory_pss,
    cpu_time,

    pub fn meaning(self: Metric) []const u8 {
        return switch (self) {
            .ready => "ns from starting the process to its first reply",
            .first_page => "ns from starting the process to the pixels of a page",
            .warm_page => "ns from sending a page to its pixels, in a used process",
            .interaction_state => "ns from the first input to the right events, focus, address and form",
            .interaction_pixels => "ns from the first input to the right pixels as well",
            .memory_peak => "bytes, memory.peak of the browser's cgroup, without files already in memory",
            .memory_pss => "bytes, highest sampled PSS sum over the browser's processes",
            .cpu_time => "ns of CPU time used since the start, by all processes of the browser",
        };
    }

    pub fn isBytes(self: Metric) bool {
        return self == .memory_peak or self == .memory_pss;
    }
};

pub const Count = struct {
    planned: usize = 0,
    exact: usize = 0,
};

/// What a reader has to know beside the numbers.
pub const notes = [_][]const u8{
    "Only small authored pages without visible text that are equal in both browsers are timed. This says nothing about other pages.",
    "Chrome shows a change with the next frame of its 60 Hz clock, so its times until pixels are mostly waiting. Our engine has no such clock and paints when it is asked. cpu_time compares the work.",
    "Times include each browser's own way to capture and encode a picture.",
    "Our engine is one process without a sandbox, site isolation, GPU process or network service. That costs less, and also protects less.",
    "Cold means a new process and profile, with the files already in memory.",
};

/// One page or scenario by one metric. Rows are never added together.
pub const SummaryRow = struct {
    metric: Metric,
    name: []const u8,
    chrome: Count,
    zig: Count,
    results: statistics.Results,
};

const Collected = struct {
    counts: [2]Count = @splat(.{}),
    /// By browser, half and process.
    clusters: [2][2]std.ArrayList([]const u64) = @splat(@splat(.empty)),
    open: std.ArrayList(u64) = .empty,
    block: ?usize = null,

    fn add(self: *Collected, arena: std.mem.Allocator, block: usize, value: ?u64) !void {
        if (self.block != block) try self.close(arena);
        self.block = block;
        const count = &self.counts[@backingInt(plan.turn(block).engine)];
        count.planned += 1;
        const v = value orelse return;
        count.exact += 1;
        try self.open.append(arena, v);
    }

    fn close(self: *Collected, arena: std.mem.Allocator) !void {
        defer self.open = .empty;
        if (self.open.items.len == 0) return;
        const turn = plan.turn(self.block.?);
        try self.clusters[@backingInt(turn.engine)][@backingInt(turn.arm)].append(arena, self.open.items);
    }

    fn row(self: *Collected, arena: std.mem.Allocator, metric: Metric, name: []const u8) !SummaryRow {
        try self.close(arena);
        var halves: [2]statistics.Halves = undefined;
        for (&halves, &self.clusters) |*side, *lists| for (side, lists) |*half, *list| {
            half.* = list.items;
        };
        const whole = for (self.counts) |count| {
            if (count.exact != count.planned) break false;
        } else true;
        return .{
            .metric = metric,
            .name = name,
            .chrome = self.counts[0],
            .zig = self.counts[1],
            .results = try statistics.compare(arena, halves[0], halves[1], whole),
        };
    }
};

/// The rows of a file without a `gap`, by metric and then in planned order.
pub fn summarize(arena: std.mem.Allocator, doc: Document) ![]const SummaryRow {
    var out: std.ArrayList(SummaryRow) = .empty;
    if (doc.plan.cold_rounds > 0) {
        // Starting does not depend on the page that follows.
        var ready: Collected = .{};
        for (doc.rounds) |r| if (r.section == .cold) try ready.add(arena, r.block, r.first_ns);
        if (ready.block != null) {
            var row = try ready.row(arena, .ready, "any-page");
            // All pages together are many starts even in a first look, and that
            // decides nothing.
            if (doc.plan.cold_rounds < statistics.min_rounds) for (&row.results.values) |*result| {
                if (result.verdict != .failed) result.verdict = .too_few_rounds;
            };
            try out.append(arena, row);
        }
    }
    for ([_]Metric{ .first_page, .warm_page, .interaction_state, .interaction_pixels }) |metric| {
        const section: plan.Section = if (metric == .first_page) .cold else .warm;
        const kind: plan.Kind = if (metric == .first_page or metric == .warm_page) .static else .interaction;
        for (doc.plan.pages) |p| {
            if (p.kind != kind) continue;
            var collected: Collected = .{};
            for (doc.rounds) |r| {
                if (r.section != section or !std.mem.eql(u8, r.page, p.page)) continue;
                if (section == .warm and r.round < doc.plan.warmup_rounds) continue;
                try collected.add(arena, r.block, if (metric == .interaction_state) r.first_ns else r.last_ns);
            }
            if (collected.block != null) try out.append(arena, try collected.row(arena, metric, p.page));
        }
    }
    for ([_]Metric{ .memory_peak, .memory_pss, .cpu_time }) |metric| {
        for (std.enums.values(Scenario)) |scenario| {
            var collected: Collected = .{};
            for (doc.memory) |m| {
                if (m.scenario != scenario) continue;
                try collected.add(arena, m.block, if (m.outcome != .exact) null else switch (metric) {
                    .memory_peak => m.peak,
                    .memory_pss => m.pss_highest,
                    else => m.cpu_ns,
                });
            }
            if (collected.block != null) try out.append(arena, try collected.row(arena, metric, @tagName(scenario)));
        }
    }
    return out.items;
}

/// One line for each percentile, with its counts.
pub fn writeRow(w: *std.Io.Writer, row: SummaryRow) std.Io.Writer.Error!void {
    for (std.enums.values(statistics.Percentile)) |p| {
        const result = row.results.get(p);
        try w.print("  {s: <19}{s: <39}{t}", .{ if (p == .p50) @tagName(row.metric) else "", if (p == .p50) row.name else "", p });
        try writeSide(w, row.metric, row.chrome, result.chrome);
        try writeSide(w, row.metric, row.zig, result.zig);
        try w.print("  {t}\n", .{result.verdict});
    }
}

pub fn writeHeading(w: *std.Io.Writer) std.Io.Writer.Error!void {
    for (notes) |note| try w.print("  * {s}\n", .{note});
    try w.print("  {s: <62}{s: <40}{s: <40}\n", .{ "", "Chrome [95% interval] right/planned", "Zig [95% interval] right/planned" });
}

fn writeSide(w: *std.Io.Writer, metric: Metric, count: Count, summary: statistics.Summary) !void {
    var buffer: [64]u8 = undefined;
    var fixed: std.Io.Writer = .fixed(&buffer);
    const unit: f64 = if (metric.isBytes()) 1 << 20 else std.time.ns_per_ms;
    if (summary.value) |value| {
        try fixed.print("{d:.2}", .{@as(f64, @floatFromInt(value)) / unit});
        if (summary.interval) |i| try fixed.print(" [{d:.2}, {d:.2}]", .{ i.low / unit, i.high / unit });
        try fixed.writeAll(if (metric.isBytes()) " MiB" else " ms");
    } else try fixed.writeAll("none");
    try fixed.print(" {d}/{d}", .{ count.exact, count.planned });
    try w.print(" {s: <39}", .{fixed.buffered()});
}
