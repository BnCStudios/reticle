//! Reads one zig-browser-benchmark/2 file. It holds raw samples, and every
//! number on the board is worked out from them here.

const std = @import("std");
const board = @import("board.zig");
const input = @import("input.zig");
const paired = @import("paired.zig");
const runner = @import("paired");

const Context = input.Context;
const Error = input.Error;
const Shown = input.Shown;
const report = runner.benchmark.report;
const plan = runner.benchmark.plan;

pub const format_name = "zig-browser-benchmark/2";
pub const max_bytes = 64 << 20;

/// `reports` are the paired reports given with it. A benchmark says nothing
/// without the one that shows that both browsers did the same work.
pub fn read(ctx: *Context, bytes: []const u8, reports: []const paired.Report) Error!board.BenchmarkSource {
    var object = try ctx.parse(bytes, max_bytes);
    const format = object.get("format") orelse return ctx.refuse("no \"format\"", .{});
    try ctx.requireFormat(format, format_name);
    if (object.get("synthetic")) |mark| {
        if (mark != .bool) return ctx.refuse("\"synthetic\" is not true or false", .{});
        try ctx.requireMeasured(mark.bool);
        _ = object.orderedRemove("synthetic");
    }
    // An unknown member could change what a sample means.
    const doc = try ctx.typed(report.Document, .{ .object = object }, "benchmark", .refuse_unknown);

    if (doc.altered_zig_page) |page| {
        return ctx.refuse("page \"{f}\" was altered for the Zig side, so this is a self-check and not evidence", .{Shown{ .text = page }});
    }
    if (!std.mem.eql(u8, doc.chrome.product, paired.chrome_product) or !std.mem.eql(u8, &doc.chrome.sha256, paired.chrome_sha256)) {
        return ctx.refuse("Chrome is \"{f}\" with the hash \"{f}\", not the pinned one", .{ Shown{ .text = doc.chrome.product }, Shown{ .text = &doc.chrome.sha256 } });
    }
    if (!std.mem.eql(u8, doc.zig.product, paired.zig_product)) {
        return ctx.refuse("the engine is \"{f}\", not {s}", .{ Shown{ .text = doc.zig.product }, paired.zig_product });
    }
    try ctx.requireSha256("the Zig executable hash", &doc.zig.sha256);
    try ctx.requireSha256("correctness_sha256", &doc.correctness_sha256);
    if (!std.meta.eql(doc.viewport, runner.pages.viewport)) return ctx.refuse("the viewport is not the one of this source", .{});

    const comparison = for (reports) |r| {
        if (std.mem.eql(u8, r.source.correctness_sha256, &doc.correctness_sha256) and
            std.mem.eql(u8, r.source.chrome_sha256, &doc.chrome.sha256) and
            std.mem.eql(u8, r.source.zig_sha256, &doc.zig.sha256)) break r;
    } else return ctx.refuse("no paired report with the correctness {s} and the same two executables was given", .{doc.correctness_sha256[0..12]});
    try requireSelection(ctx, doc.plan, comparison);

    for (doc.activity) |a| {
        for ([_]f64{ a.foreign_cores, a.pressure, a.io_pressure, a.load_before, a.load_after }) |number| {
            if (!std.math.isFinite(number) or number < 0) return ctx.refuse("what the machine did is not a number", .{});
        }
        if (a.section == .memory) return ctx.refuse("the machine is only watched for timed blocks", .{});
    }
    if (try doc.gap(ctx.arena)) |why| return ctx.refuse("not a whole run of its plan: {f}", .{Shown{ .text = why }});
    const problem = try doc.problem(ctx.arena);
    const agrees = if (problem) |why| doc.failure != null and std.mem.eql(u8, why, doc.failure.?) else doc.failure == null;
    if (!agrees) return ctx.refuse("says \"{f}\" about itself, but its rounds say \"{f}\"", .{ Shown{ .text = doc.failure orelse "no failure" }, Shown{ .text = problem orelse "no failure" } });

    var busiest: f64 = 0;
    var noisy: usize = 0;
    for (doc.activity) |a| {
        busiest = @max(busiest, a.foreign_cores);
        noisy += @intFromBool(!a.isQuiet());
    }
    return .{
        .file_sha256 = try input.sha256(ctx.arena, bytes),
        .correctness_sha256 = try ctx.arena.dupe(u8, &doc.correctness_sha256),
        .zig_sha256 = try ctx.arena.dupe(u8, &doc.zig.sha256),
        .zig_optimize = doc.zig.optimize,
        .machine = doc.machine,
        .failure = problem,
        .watched = doc.activity.len,
        .not_quiet = noisy,
        .busiest_foreign_cores = busiest,
        .plan = doc.plan,
        .rows = try report.summarize(ctx.arena, doc),
    };
}

/// The pages must be exactly the ones the paired report allows, with the
/// documents and the input of this source.
fn requireSelection(ctx: *Context, given: plan.Plan, comparison: paired.Report) Error!void {
    var rows: std.ArrayList(plan.Row) = .empty;
    for (comparison.tables) |table| {
        if (table.member != .slices) continue;
        for (table.rows.values()) |row| try rows.append(ctx.arena, .{
            .page = row.page,
            .slice = std.meta.stringToEnum(runner.judge.Slice, row.slice) orelse continue,
            .status = switch (row.status) {
                inline else => |s| @field(runner.judge.Status, @tagName(s)),
            },
        });
    }
    const allowed = try plan.select(ctx.arena, rows.items);
    if (given.pages.len != allowed.pages.len) return ctx.refuse("times {d} pages, but the paired report allows {d}", .{ given.pages.len, allowed.pages.len });
    for (given.pages, allowed.pages) |a, b| {
        if (!std.mem.eql(u8, a.page, b.page) or a.kind != b.kind) return ctx.refuse("times \"{f}\", where the paired report allows {s}", .{ Shown{ .text = a.page }, b.page });
        if (!std.mem.eql(u8, &a.fixture_sha256, &b.fixture_sha256)) return ctx.refuse("{s} is not the page of this source", .{a.page});
    }
    const same = given.left_out.len == allowed.left_out.len and for (given.left_out, allowed.left_out) |a, b| {
        if (!std.mem.eql(u8, a.page, b.page) or !std.mem.eql(u8, a.reason, b.reason)) break false;
    } else true;
    if (!same) return ctx.refuse("the pages left out are not the ones the paired report rules out", .{});
}

pub fn writeSource(s: *std.json.Stringify, source: board.BenchmarkSource) !void {
    try s.beginObject();
    inline for (comptime std.meta.fieldNames(board.BenchmarkSource)) |name| {
        if (comptime std.mem.eql(u8, name, "rows")) continue;
        try member(s, name, @field(source, name));
    }
    try member(s, "notes", report.notes);
    try s.objectField("rows");
    try s.beginArray();
    for (source.rows) |row| {
        try s.beginObject();
        try member(s, "metric", @tagName(row.metric));
        try member(s, "meaning", row.metric.meaning());
        try member(s, "name", row.name);
        inline for (.{ "chrome", "zig" }) |side| {
            try s.objectField(side);
            try s.beginObject();
            try member(s, "planned", @field(row, side).planned);
            try member(s, "right", @field(row, side).exact);
            for (std.enums.values(runner.benchmark.statistics.Percentile)) |p| try member(s, @tagName(p), @field(row.results.get(p), side));
            try s.endObject();
        }
        for (std.enums.values(runner.benchmark.statistics.Percentile)) |p| {
            const result = row.results.get(p);
            try s.objectField(switch (p) {
                .p50 => "compared_p50",
                .p95 => "compared_p95",
            });
            try s.write(.{
                .zig_minus_chrome = result.difference,
                .chrome_minus_itself = result.chrome_noise,
                .zig_minus_itself = result.zig_noise,
                .verdict = result.verdict,
            });
        }
        try s.endObject();
    }
    try s.endArray();
    try s.endObject();
}

pub fn writeText(w: *std.Io.Writer, source: board.BenchmarkSource) std.Io.Writer.Error!void {
    try w.print("\nSame-machine Chrome benchmark {s}, Zig executable {s} ({s}) on {f}, {f}\n", .{
        source.file_sha256[0..12],            source.zig_sha256[0..12],            source.zig_optimize orelse "unknown build",
        Shown{ .text = source.machine.host }, Shown{ .text = source.machine.cpu },
    });
    if (source.failure) |why| try w.print("  FAILED: {f}\n", .{Shown{ .text = why }});
    if (source.not_quiet > 0) try w.print("  NOT QUIET: others used the machine in {d} of {d} stretches, up to {d:.1} CPUs\n", .{
        source.not_quiet, source.watched, source.busiest_foreign_cores,
    });
    try w.print("  {d} pages timed, {d} left out, with reasons in the JSON\n", .{ source.plan.pages.len, source.plan.left_out.len });
    try report.writeHeading(w);
    for (source.rows) |row| try report.writeRow(w, row);
}

fn member(s: *std.json.Stringify, name: []const u8, value: anytype) !void {
    try s.objectField(name);
    try s.write(value);
}
