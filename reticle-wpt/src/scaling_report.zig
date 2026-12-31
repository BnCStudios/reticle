//! From what the processes of the scaling benchmark wrote to a table or to lines of JSON.

const std = @import("std");
const plan = @import("scaling_plan.zig");
const Outcome = @import("scaling_cases.zig").Outcome;

/// What a process writes about its point, as one line of JSON.
pub const Record = struct {
    outcome: Outcome,
    detail: []const u8,
    time_ns: u64,
    repeats: u32,
    peak_bytes: usize,
    peak_rss_bytes: usize,
    work: u64,
    leaked: bool,
};

/// The end of a process as the shell that ran it saw it, in the last line: `exit CODE SECONDS`.
const Exit = struct {
    code: u8 = 255,
    seconds: u64 = 0,

    /// What `timeout` returns when it ended the process. A process that something else killed, such
    /// as the kernel when memory runs out, has 128 and the signal instead.
    const timed_out = 124;
};

pub const Status = enum {
    ok,
    /// Finished, but the time or the memory grows much faster than the input.
    cliff,
    capped,
    rejected,
    timeout,
    oom,
    leak,
    crash,

    fn isFailure(self: Status) bool {
        return self == .leak or self == .crash;
    }
};

pub const Row = struct {
    subsystem: []const u8,
    case: []const u8,
    tier: []const u8,
    n: u64,
    unit: []const u8,
    /// How long the run that was stopped took until then, for `timeout`. Null if no run was measured.
    time_ms: ?f64 = null,
    slope_ms_per_k: ?f64 = null,
    /// E for a time that grows as n^E since the last point that finished. At least that for `timeout`.
    time_exponent: ?f64 = null,
    /// The same for the memory that was allocated at once. At least that for `oom`.
    /// Both are null where the measurements give no finite number, which JSON could not hold.
    heap_exponent: ?f64 = null,
    peak_rss_mib: ?f64 = null,
    peak_heap_mib: ?f64 = null,
    repeats: u32 = 0,
    work: u64 = 0,
    status: Status,
    detail: []const u8 = "",

    fn isTimeCliff(self: *const Row) bool {
        return (self.time_exponent orelse 0) >= cliff_exponent and self.time_ms.? >= least_cliff_ms;
    }

    fn isHeapCliff(self: *const Row) bool {
        return (self.heap_exponent orelse 0) >= cliff_exponent and self.peak_heap_mib.? >= least_cliff_mib;
    }
};

/// Two times the input that takes 2.8 times as long. Caches alone make far less of a difference.
const cliff_exponent = 1.5;
/// Shorter times say more about the clock and the start than about the input.
const least_base_ms = 0.02;
const least_cliff_ms = 5.0;
const least_base_mib = 0.01;
const least_cliff_mib = 16.0;

/// Makes the rows of one case, whose points are in order.
pub const Series = struct {
    case: *const plan.Case,
    before: ?struct { n: f64, ms: f64, mib: ?f64 } = null,

    pub fn row(self: *Series, a: std.mem.Allocator, point: plan.Point, output: []const u8) !Row {
        var out: Row = .{
            .subsystem = self.case.subsystem(),
            .case = self.case.name(),
            .tier = point.tier.label(),
            .n = point.n,
            .unit = self.case.unit,
            .status = .crash,
        };
        const record, const exit = try readOutput(a, output);
        const r = record orelse {
            if (exit.code == Exit.timed_out) {
                // The seconds have the input and earlier runs in them, so they say nothing of one run.
                out.status = .timeout;
                out.detail = try std.fmt.allocPrint(a, "ended from outside after {d} s", .{exit.seconds});
            } else out.detail = panicLine(output) orelse if (exit.code > 128)
                try std.fmt.allocPrint(a, "killed by signal {d}", .{exit.code - 128})
            else
                try std.fmt.allocPrint(a, "exit code {d}", .{exit.code});
            return out;
        };
        if (r.repeats > 0) out.time_ms = @as(f64, @floatFromInt(r.time_ns)) / std.time.ns_per_ms;
        out.peak_rss_mib = @as(f64, @floatFromInt(r.peak_rss_bytes)) / (1 << 20);
        out.peak_heap_mib = @as(f64, @floatFromInt(r.peak_bytes)) / (1 << 20);
        out.repeats = r.repeats;
        out.work = r.work;
        out.detail = r.detail;
        out.status = switch (r.outcome) {
            .ok => .ok,
            .capped => .capped,
            .rejected => .rejected,
            .timeout => .timeout,
            .oom => .oom,
        };
        // Before the comparison, so that later points are not compared with one that failed.
        if (r.leaked) out.status = .leak;
        if (exit.code != 0) out.status = .crash;
        if (out.status == .ok or out.status == .timeout or out.status == .oom) self.compare(&out);
        return out;
    }

    fn compare(self: *Series, out: *Row) void {
        const n: f64 = @floatFromInt(out.n);
        if (self.before) |before| {
            const growth = @log(n / before.n);
            if (before.ms >= least_base_ms and out.status != .oom) if (out.time_ms) |ms| {
                out.time_exponent = exponentOf(ms / before.ms, growth);
            };
            if (out.status != .timeout) if (out.peak_heap_mib) |mib| if (before.mib) |mib_before| {
                if (mib_before >= least_base_mib) out.heap_exponent = exponentOf(mib / mib_before, growth);
            };
        }
        if (out.status != .ok) return;
        const ms = out.time_ms orelse return;
        out.slope_ms_per_k = ms * 1000 / n;
        if (out.isTimeCliff() or out.isHeapCliff()) out.status = .cliff;
        self.before = .{ .n = n, .ms = ms, .mib = out.peak_heap_mib };
    }
};

/// Null if there is no such number, as when nothing was measured.
fn exponentOf(ratio: f64, growth: f64) ?f64 {
    if (!(ratio > 0)) return null;
    const exponent = @log(ratio) / growth;
    return if (std.math.isFinite(exponent)) exponent else null;
}

fn readOutput(a: std.mem.Allocator, output: []const u8) !struct { ?Record, Exit } {
    var record: ?Record = null;
    var exit: Exit = .{};
    var lines = std.mem.tokenizeScalar(u8, output, '\n');
    while (lines.next()) |line| {
        if (line[0] == '{') {
            record = std.json.parseFromSliceLeaky(Record, a, line, .{ .allocate = .alloc_always }) catch |err| switch (err) {
                error.OutOfMemory => return error.OutOfMemory,
                else => null,
            };
        } else if (std.mem.startsWith(u8, line, "exit ")) {
            var words = std.mem.tokenizeScalar(u8, line[5..], ' ');
            exit = .{
                .code = try std.fmt.parseInt(u8, words.next() orelse return error.BadOutput, 10),
                .seconds = try std.fmt.parseInt(u64, words.next() orelse return error.BadOutput, 10),
            };
        }
    }
    return .{ record, exit };
}

fn panicLine(output: []const u8) ?[]const u8 {
    var lines = std.mem.tokenizeScalar(u8, output, '\n');
    while (lines.next()) |line| if (std.mem.indexOf(u8, line, "panic") != null or
        std.mem.startsWith(u8, line, "error:") or std.mem.startsWith(u8, line, "Segmentation")) return line;
    return null;
}

pub fn hasFailure(rows: []const Row) bool {
    for (rows) |row| if (row.status.isFailure()) return true;
    return false;
}

pub fn writeJson(w: *std.Io.Writer, rows: []const Row) !void {
    for (rows) |row| {
        try std.json.Stringify.value(row, .{}, w);
        try w.writeByte('\n');
    }
}

pub fn writeMarkdown(w: *std.Io.Writer, rows: []const Row) !void {
    try w.writeAll("| Subsystem | Case | Tier | N | Time (ms) | Slope (ms/k) | Peak RSS (MiB) | Status |\n" ++
        "| --- | --- | --- | ---: | ---: | ---: | ---: | --- |\n");
    for (rows) |row| {
        try w.print("| {s} | {s} | {s} | {d} {f} | ", .{ row.subsystem, row.case, row.tier, row.n, Cell{ .text = row.unit } });
        if (row.time_ms) |ms| {
            if (row.status == .timeout) try w.writeByte('>');
            try w.print("{d:.3} | ", .{ms});
        } else try w.writeAll("- | ");
        if (row.slope_ms_per_k) |slope| try w.print("{d:.4} | ", .{slope}) else try w.writeAll("- | ");
        if (row.peak_rss_mib) |mib| try w.print("{d:.1} | ", .{mib}) else try w.writeAll("- | ");
        for (@tagName(row.status)) |c| try w.writeByte(std.ascii.toUpper(c));
        switch (row.status) {
            .cliff => {
                if (row.isTimeCliff()) try w.print(" (time n^{d:.2})", .{row.time_exponent.?});
                if (row.isHeapCliff()) try w.print(" (memory n^{d:.2})", .{row.heap_exponent.?});
            },
            // Less than that says nothing, as the point did not finish.
            .timeout => if (row.time_exponent) |exponent| if (exponent > 1) try w.print(" (time over n^{d:.2})", .{exponent}),
            .oom => if (row.heap_exponent) |exponent| if (exponent > 1) try w.print(" (memory over n^{d:.2})", .{exponent}),
            else => {},
        }
        if (row.detail.len > 0) try w.print(" ({f})", .{Cell{ .text = row.detail }});
        try w.writeAll(" |\n");
    }
}

/// Text that stays in its cell of the table and shows its tags.
const Cell = struct {
    text: []const u8,

    pub fn format(self: Cell, w: *std.Io.Writer) std.Io.Writer.Error!void {
        for (self.text) |c| switch (c) {
            '|' => try w.writeAll("\\|"),
            '<' => try w.writeAll("&lt;"),
            '\n', '\r' => try w.writeByte(' '),
            else => try w.writeByte(c),
        };
    }
};
