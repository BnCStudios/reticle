//! The scoreboard itself: rows, counts per class, and the two outputs.

const std = @import("std");
const benchmark = @import("benchmark.zig");
const input = @import("input.zig");
const runner = @import("paired");
const test262 = @import("test262.zig");

pub const format_name = "zig-browser-scoreboard/7";

/// What a row compared. Rows of different classes are never added together.
pub const Class = enum {
    authored_case,
    same_machine_chrome,
    upstream_file,
    same_engine_human_agent,

    pub fn title(self: Class) []const u8 {
        return switch (self) {
            .authored_case => "Authored case (Zig only)",
            .same_machine_chrome => "Same-machine Chrome comparison",
            .upstream_file => "Upstream standard file",
            .same_engine_human_agent => "Same-engine human/agent comparison",
        };
    }

    /// Shown when no input has rows of this class.
    pub fn whyNotMeasured(self: Class) []const u8 {
        return switch (self) {
            .authored_case => "no zig-browser-wpt scorecard was given",
            .same_machine_chrome => "no paired report was given",
            .upstream_file => "no Test262 report was given",
            .same_engine_human_agent => "no paired report with a finished human_agent comparison was given",
        };
    }

    /// Every status a row of this class can have. All are printed, also at zero.
    pub fn statuses(self: Class) []const Status {
        return switch (self) {
            // Counted per target instead, see `Outcome`.
            .upstream_file => &.{},
            .authored_case => &.{ .pass, .fail, .xfail, .xpass, .unsupported, .@"error" },
            .same_machine_chrome, .same_engine_human_agent => &.{ .equal, .different, .input_independent, .unsupported, .@"error" },
        };
    }

    /// What the two hashes of a row's evidence belong to.
    fn sides(self: Class) ?[2][]const u8 {
        return switch (self) {
            .same_machine_chrome => .{ "chrome", "zig" },
            .same_engine_human_agent => .{ "human", "agent" },
            .authored_case, .upstream_file => null,
        };
    }
};

pub const Status = enum {
    equal,
    different,
    /// Equal, but the same without any input, so it is no evidence about input.
    input_independent,
    pass,
    fail,
    xfail,
    xpass,
    unsupported,
    @"error",

    fn heading(self: Status) []const u8 {
        return if (self == .input_independent) "input-indep" else @tagName(self);
    }
};

pub const Row = struct {
    class: Class,
    /// Slice or subsystem.
    group: []const u8,
    /// Page or case ID.
    name: []const u8,
    status: Status,
    detail: []const u8 = "",
    /// Of the two sides, see `Class.sides`.
    evidence: [2]?[]const u8 = .{ null, null },
    /// The same without input.
    control: [2]?[]const u8 = .{ null, null },
    /// Input files that contain this row, all with the same result.
    reports: usize = 1,

    pub fn lessThan(_: void, a: Row, b: Row) bool {
        if (a.class != b.class) return @backingInt(a.class) < @backingInt(b.class);
        const order = std.mem.order(u8, a.group, b.group);
        if (order != .eq) return order == .lt;
        return std.mem.lessThan(u8, a.name, b.name);
    }
};

/// The rows of one class against what the paired runner plans.
pub const Coverage = struct {
    class: Class,
    /// All rows come from this one executable of our engine.
    zig_sha256: []const u8,
    planned: usize,
    /// Planned rows, as page/slice, that no report has.
    missing: []const []const u8,
    /// Rows of pages or slices that are not planned.
    unplanned: usize,

    /// Errors and gaps are not results, so a table with any is not complete.
    fn complete(self: Coverage, errors: usize) bool {
        return errors == 0 and self.missing.len == 0 and self.unplanned == 0;
    }
};

/// A comparison that a paired report holds beside the one with Chrome.
pub const ComparisonSource = struct {
    member: []const u8,
    correctness_sha256: ?[]const u8,
    /// Set when it could not be made. Its rows are then not on the board.
    failure: ?[]const u8,
    rows: usize,
    left_out: []const LeftOut,

    pub const LeftOut = struct { page: []const u8, reason: []const u8 };
};

pub const PairedSource = struct {
    file_sha256: []const u8,
    correctness_sha256: []const u8,
    rows: usize,
    host: []const u8,
    os: []const u8,
    arch: []const u8,
    cpu: []const u8,
    viewport: [2]u32,
    chrome_product: []const u8,
    chrome_sha256: []const u8,
    zig_product: []const u8,
    zig_sha256: []const u8,
    zig_optimize: ?[]const u8,
    comparisons: []const ComparisonSource,
    unread_members: []const []const u8,

    pub fn lessThan(_: void, a: PairedSource, b: PairedSource) bool {
        return std.mem.lessThan(u8, a.file_sha256, b.file_sha256);
    }
};

pub const WptSource = struct {
    file_sha256: []const u8,
    schema_version: u32,
    scorecard_digest: []const u8,
    cases: usize,
    gate_passed: bool,
    /// Cases its gate found that its baseline does not have.
    new_cases: u64,
    unread_members: []const []const u8,
};

pub const Test262Slice = enum {
    bigint,
    all,

    pub fn meaning(self: Test262Slice) []const u8 {
        return switch (self) {
            .bigint => "only files about BigInt, not the whole suite",
            .all => "test/language and test/built-ins, without annexB, intl402 and staging",
        };
    }
};

pub const Target = enum { zig, chrome };

pub const Outcome = enum { pass, fail, unsupported, timeout, crash };

pub const TargetCounts = struct {
    /// One result is one file in one variant.
    results: std.enums.EnumArray(Outcome, usize) = .initFill(0),
    /// Files whose every variant passed.
    files_passed: usize = 0,
};

pub const Test262Targets = std.enums.EnumArray(Target, TargetCounts);

/// One report with the counts of our engine and of Chrome. Its lines are too
/// many to repeat; `results_sha256` identifies them.
pub const Test262Source = struct {
    file_sha256: []const u8,
    results_sha256: []const u8,
    test262_commit: []const u8,
    slice: Test262Slice,
    filter: []const u8,
    files: usize,
    results: usize,
    engine_commit: []const u8,
    engine_modified: bool,
    /// Compares only the commits. Sources can match and still be modified.
    engine_matches_source_commit: bool = false,
    zig_tree: []const u8,
    engine_build_mode: []const u8,
    chrome_product: []const u8,
    chrome_sha256: []const u8,
    deadline_ms: u64,
    /// Reports given for this slice and this engine source, this one
    /// included, all with the same results.
    agreeing_runs: usize = 1,
    targets: Test262Targets,
    unread_members: []const []const u8,

    pub fn lessThan(_: void, a: Test262Source, b: Test262Source) bool {
        return std.mem.lessThan(u8, a.file_sha256, b.file_sha256);
    }
};

/// One benchmark. Runs are shown beside each other and never pooled.
pub const BenchmarkSource = struct {
    file_sha256: []const u8,
    correctness_sha256: []const u8,
    zig_sha256: []const u8,
    zig_optimize: ?[]const u8,
    machine: runner.benchmark.report.Machine,
    failure: ?[]const u8,
    /// Stretches of timed blocks, and those in which others used the machine.
    watched: usize,
    not_quiet: usize,
    busiest_foreign_cores: f64,
    plan: runner.benchmark.plan.Plan,
    rows: []const runner.benchmark.report.SummaryRow,

    pub fn lessThan(_: void, a: BenchmarkSource, b: BenchmarkSource) bool {
        return std.mem.lessThan(u8, a.file_sha256, b.file_sha256);
    }
};

pub const Counts = std.enums.EnumArray(Status, usize);

pub const Board = struct {
    commit: []const u8,
    paired: []const PairedSource,
    test262: []const Test262Source,
    wpt: ?WptSource,
    benchmarks: []const BenchmarkSource = &.{},
    /// Sorted by `Row.lessThan`, without duplicates.
    rows: []const Row,
    /// One for every class that a paired report has a table for.
    coverage: []const Coverage,
    /// Built from fixtures, for a test.
    synthetic: bool = false,

    pub fn of(self: Board, class: Class) []const Row {
        var start: usize = 0;
        while (start < self.rows.len and self.rows[start].class != class) start += 1;
        var end = start;
        while (end < self.rows.len and self.rows[end].class == class) end += 1;
        return self.rows[start..end];
    }

    /// `scoreboard_sha256` is the SHA-256 of the whole document with its own
    /// 64 digits set to zero.
    pub fn json(self: Board, arena: std.mem.Allocator) error{OutOfMemory}![]u8 {
        var out: std.Io.Writer.Allocating = .init(arena);
        self.writeJson(&out.writer) catch return error.OutOfMemory;
        const text = out.written();
        const digits = text[std.mem.indexOf(u8, text, &no_hash).?..][0..64];
        var digest: [32]u8 = undefined;
        std.crypto.hash.sha2.Sha256.hash(text, &digest, .{});
        digits.* = std.fmt.bytesToHex(digest, .lower);
        return text;
    }

    const no_hash: [64]u8 = @splat('0');

    const origin = "given by the caller; only Test262 reports record a commit of their own";

    fn measured(self: Board, class: Class) bool {
        return if (class == .upstream_file) self.test262.len > 0 else self.of(class).len > 0;
    }

    fn coverageOf(self: Board, class: Class) ?Coverage {
        for (self.coverage) |coverage| if (coverage.class == class) return coverage;
        return null;
    }

    fn writeJson(self: Board, w: *std.Io.Writer) !void {
        var s: std.json.Stringify = .{ .writer = w, .options = .{ .whitespace = .indent_2 } };
        try s.beginObject();
        try member(&s, "format", format_name);
        try member(&s, "scoreboard_sha256", &no_hash);
        try member(&s, "synthetic", self.synthetic);
        try member(&s, "source_commit", self.commit);
        try member(&s, "source_commit_origin", origin);
        try s.objectField("sources");
        try s.beginObject();
        try member(&s, "paired", self.paired);
        try s.objectField("test262");
        try s.beginArray();
        for (self.test262) |source| try writeTest262Source(&s, source);
        try s.endArray();
        try member(&s, "wpt", self.wpt);
        try s.endObject();

        try s.objectField("classes");
        try s.beginObject();
        for (std.enums.values(Class)) |class| {
            const rows = self.of(class);
            try s.objectField(@tagName(class));
            try s.beginObject();
            try member(&s, "compared", class.title());
            try member(&s, "measured", self.measured(class));
            if (!self.measured(class)) {
                try member(&s, "not_measured", class.whyNotMeasured());
            } else switch (class) {
                .upstream_file => {
                    try s.objectField("reports");
                    try s.beginArray();
                    for (self.test262) |source| try writeTest262Counts(&s, source);
                    try s.endArray();
                },
                .authored_case, .same_machine_chrome, .same_engine_human_agent => {
                    if (self.coverageOf(class)) |coverage| try writeCoverage(&s, coverage, count(rows).get(.@"error"));
                    try writeTables(&s, class, rows);
                },
            }
            try s.endObject();
        }
        try s.endObject();

        try s.objectField("benchmarks");
        try s.beginArray();
        for (self.benchmarks) |source| try benchmark.writeSource(&s, source);
        try s.endArray();

        try s.objectField("rows");
        try s.beginArray();
        for (self.rows) |row| {
            try s.beginObject();
            try member(&s, "compared", row.class.title());
            try member(&s, "group", row.group);
            try member(&s, "name", row.name);
            try member(&s, "status", @tagName(row.status));
            if (row.detail.len > 0) try member(&s, "detail", row.detail);
            if (row.class.sides()) |sides| {
                inline for (.{ "evidence", "control" }) |kind| {
                    for (sides, @field(row, kind)) |side, hash| {
                        var buffer: [32]u8 = undefined;
                        try member(&s, std.fmt.bufPrint(&buffer, "{s}_" ++ kind ++ "_sha256", .{side}) catch unreachable, hash);
                    }
                }
            }
            try member(&s, "reports", row.reports);
            try s.endObject();
        }
        try s.endArray();
        try s.endObject();
        try w.writeByte('\n');
    }

    pub fn writeText(self: Board, w: *std.Io.Writer) std.Io.Writer.Error!void {
        if (self.synthetic) try w.writeAll("SYNTHETIC: built from made-up fixtures, not from measurements\n");
        try w.print("Source commit {s} ({s})\n", .{ self.commit, origin });
        for (std.enums.values(Class)) |class| {
            if (!self.measured(class)) {
                try w.print("\n{s}: not measured ({s})\n", .{ class.title(), class.whyNotMeasured() });
                continue;
            }
            if (class == .upstream_file) {
                for (self.test262) |source| try writeTest262Text(w, source);
                continue;
            }
            const rows = self.of(class);
            try w.print("\n{s}\n  {s: <24}", .{ class.title(), "" });
            for (class.statuses()) |status| try w.print(" {s: >11}", .{status.heading()});
            try w.print(" {s: >11}\n", .{"total"});
            var groups: Groups = .{ .rows = rows };
            while (groups.next()) |group| try writeLine(w, class, group[0].group, group);
            try writeLine(w, class, "total", rows);
            if (self.coverageOf(class)) |coverage| try writeCoverageText(w, coverage, count(rows).get(.@"error"));
        }
        for (self.benchmarks) |source| try benchmark.writeText(w, source);
        try w.writeByte('\n');
        for (self.paired) |p| {
            try w.print("paired report {s}: {d} rows, {s} against {s}, Zig executable {s}\n", .{
                p.file_sha256[0..12], p.rows, p.zig_product, p.chrome_product, p.zig_sha256[0..12],
            });
            for (p.comparisons) |c| {
                if (c.failure) |why| {
                    try w.print("  {s} FAILED, its {d} rows are not on this board: {f}\n", .{ c.member, c.rows, input.Shown{ .text = why } });
                } else try w.print("  {s}: {d} rows\n", .{ c.member, c.rows });
                if (c.left_out.len > 0) try w.print("  {s} leaves out {d} pages, with reasons in the JSON\n", .{ c.member, c.left_out.len });
            }
            try writeUnread(w, p.unread_members);
        }
        for (self.test262) |source| {
            try w.print("Test262 report {s}: {d} results\n", .{ source.file_sha256[0..12], source.results });
            try writeUnread(w, source.unread_members);
        }
        if (self.wpt) |source| {
            try w.print("wpt scorecard {s}: {d} cases{s}", .{
                source.file_sha256[0..12], source.cases, if (!source.gate_passed) ", its own gate FAILED" else "",
            });
            if (source.new_cases > 0) try w.print(", {d} not in its baseline", .{source.new_cases});
            try w.writeByte('\n');
            try writeUnread(w, source.unread_members);
        }
        try w.writeAll("Classes are never added together, and neither are our engine and Chrome.\n");
    }
};

/// Splits sorted rows of one class into runs with the same group.
const Groups = struct {
    rows: []const Row,

    fn next(self: *Groups) ?[]const Row {
        if (self.rows.len == 0) return null;
        var end: usize = 1;
        while (end < self.rows.len and std.mem.eql(u8, self.rows[end].group, self.rows[0].group)) end += 1;
        defer self.rows = self.rows[end..];
        return self.rows[0..end];
    }
};

pub fn count(rows: []const Row) Counts {
    var counts: Counts = .initFill(0);
    for (rows) |row| counts.getPtr(row.status).* += 1;
    return counts;
}

fn writeTables(s: *std.json.Stringify, class: Class, rows: []const Row) !void {
    try s.objectField("counts");
    try writeCounts(s, class, rows);
    try s.objectField("groups");
    try s.beginObject();
    var groups: Groups = .{ .rows = rows };
    while (groups.next()) |group| {
        try s.objectField(group[0].group);
        try writeCounts(s, class, group);
    }
    try s.endObject();
}

fn writeCoverage(s: *std.json.Stringify, coverage: Coverage, errors: usize) !void {
    try member(s, "zig_sha256", coverage.zig_sha256);
    try member(s, "complete", coverage.complete(errors));
    try member(s, "planned", coverage.planned);
    try member(s, "missing", coverage.missing);
    try member(s, "unplanned", coverage.unplanned);
}

fn writeCoverageText(w: *std.Io.Writer, coverage: Coverage, errors: usize) !void {
    try w.print("  build {s}, ", .{coverage.zig_sha256[0..12]});
    if (coverage.complete(errors)) return w.print("complete: all {d} planned rows, no errors\n", .{coverage.planned});
    try w.print("INCOMPLETE: {d} errors, {d} of {d} planned rows missing, {d} rows not planned\n", .{
        errors, coverage.missing.len, coverage.planned, coverage.unplanned,
    });
    const limit = 8;
    for (coverage.missing[0..@min(coverage.missing.len, limit)], 0..) |name, i| {
        try w.print("{s}{s}", .{ if (i == 0) "  missing: " else ", ", name });
    }
    if (coverage.missing.len > limit) try w.print(" and {d} more", .{coverage.missing.len - limit});
    if (coverage.missing.len > 0) try w.writeByte('\n');
}

fn writeTest262Source(s: *std.json.Stringify, source: Test262Source) !void {
    try s.beginObject();
    inline for (comptime std.meta.fieldNames(Test262Source)) |name| {
        if (comptime !std.mem.eql(u8, name, "targets")) try member(s, name, @field(source, name));
    }
    try s.endObject();
}

fn writeTest262Counts(s: *std.json.Stringify, source: Test262Source) !void {
    try s.beginObject();
    try member(s, "file_sha256", source.file_sha256);
    try member(s, "slice", source.slice);
    try member(s, "slice_meaning", source.slice.meaning());
    try member(s, "whole_slice", source.filter.len == 0);
    try member(s, "files_in_whole_slice", test262.sliceSize(source.slice).files);
    if (source.filter.len > 0) try member(s, "only_paths_starting_with", source.filter);
    try member(s, "files", source.files);
    try s.objectField("targets");
    try s.beginObject();
    for (std.enums.values(Target)) |target| {
        const counts = source.targets.get(target);
        try s.objectField(@tagName(target));
        try s.beginObject();
        try s.objectField("results");
        try s.beginObject();
        for (std.enums.values(Outcome)) |outcome| try member(s, @tagName(outcome), counts.results.get(outcome));
        try member(s, "total", source.results);
        try s.endObject();
        try member(s, "files_with_every_variant_passing", counts.files_passed);
        try s.endObject();
    }
    try s.endObject();
    try s.endObject();
}

fn writeTest262Text(w: *std.Io.Writer, source: Test262Source) !void {
    const filtered = source.filter.len > 0;
    try w.print("\n{s}: {s}Test262 slice \"{t}\" ({s})", .{ Class.upstream_file.title(), if (filtered) "PART of " else "", source.slice, source.slice.meaning() });
    if (filtered) try w.print("\n  FILTERED to paths starting with {s}: {d} of {d} files, not a total of the slice", .{
        source.filter, source.files, test262.sliceSize(source.slice).files,
    });
    try w.print("\n  report {s}, Test262 {s}, engine at {s}", .{ source.file_sha256[0..12], source.test262_commit[0..12], source.engine_commit[0..12] });
    if (source.engine_modified) try w.writeAll(", MODIFIED");
    if (!source.engine_matches_source_commit) try w.writeAll(", NOT the source commit above");
    if (source.agreeing_runs > 1) try w.print(", {d} runs agree", .{source.agreeing_runs});
    try w.print("\n  {s: <24}", .{"results"});
    for (std.enums.values(Outcome)) |outcome| try w.print(" {s: >11}", .{@tagName(outcome)});
    try w.print(" {s: >11}   files with every variant passing\n", .{"total"});
    for (std.enums.values(Target)) |target| {
        const counts = source.targets.get(target);
        try w.print("  {s: <24}", .{@tagName(target)});
        for (std.enums.values(Outcome)) |outcome| try w.print(" {d: >11}", .{counts.results.get(outcome)});
        try w.print(" {d: >11}   {d} of {d}{s}\n", .{ source.results, counts.files_passed, source.files, if (filtered) " selected" else "" });
    }
}

fn writeCounts(s: *std.json.Stringify, class: Class, rows: []const Row) !void {
    const counts = count(rows);
    try s.beginObject();
    for (class.statuses()) |status| try member(s, @tagName(status), counts.get(status));
    try member(s, "total", rows.len);
    try s.endObject();
}

fn writeLine(w: *std.Io.Writer, class: Class, name: []const u8, rows: []const Row) !void {
    const counts = count(rows);
    try w.print("  {s: <24}", .{name});
    for (class.statuses()) |status| try w.print(" {d: >11}", .{counts.get(status)});
    try w.print(" {d: >11}\n", .{rows.len});
}

fn writeUnread(w: *std.Io.Writer, names: []const []const u8) !void {
    if (names.len == 0) return;
    try w.writeAll("  not read:");
    for (names) |name| try w.print(" {s}", .{name});
    try w.writeByte('\n');
}

fn member(s: *std.json.Stringify, name: []const u8, value: anytype) !void {
    try s.objectField(name);
    try s.write(value);
}
