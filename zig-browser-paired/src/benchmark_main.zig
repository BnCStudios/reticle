//! Compares the two browsers as `paired` does, then times them on the pages
//! that were equal. Writes the paired report and the benchmark's own.

const std = @import("std");
const paired = @import("paired");
const benchmark_run = @import("benchmark_run.zig");
const launch = @import("launch.zig");
const machine = @import("machine.zig");
const main_paired = @import("main.zig");
const setup = @import("setup.zig");

const plan_mod = paired.benchmark.plan;
const report = paired.benchmark.report;

const usage =
    \\usage: zig-browser-benchmark --chrome FILE --zig FILE --out FILE --paired-out FILE
    \\  [--cold-rounds N] [--warm-blocks N] [--warmup-rounds N] [--warm-rounds N]
    \\  [--memory-runs N] [--memory-passes N] [--seed N]
    \\  [--wait-quiet SECONDS] [--busy allow] [--alter-zig PAGE]
    \\
;

const Options = struct {
    chrome: ?[]const u8 = null,
    zig: ?[]const u8 = null,
    out: ?[]const u8 = null,
    @"paired-out": ?[]const u8 = null,
    @"alter-zig": ?[]const u8 = null,
    busy: ?[]const u8 = null,
    // Enough for a first look. Nothing is decided from so few rounds.
    @"cold-rounds": u32 = 2,
    @"warm-blocks": u32 = 4,
    @"warmup-rounds": u32 = 1,
    @"warm-rounds": u32 = 4,
    @"memory-runs": u32 = 2,
    @"memory-passes": u32 = 10,
    @"wait-quiet": u32 = 0,
    seed: u32 = 1,
};

pub fn main(init: std.process.Init) !u8 {
    const arena = init.arena.allocator();
    const io = init.io;
    var options: Options = .{};
    var args = try init.minimal.args.iterateAllocator(arena);
    _ = args.next();
    next: while (args.next()) |arg| {
        inline for (comptime std.meta.fieldNames(Options)) |name| {
            if (std.mem.eql(u8, arg, "--" ++ name)) {
                const value = args.next() orelse std.process.fatal("{s} needs a value\n{s}", .{ arg, usage });
                @field(options, name) = if (@FieldType(Options, name) == u32)
                    std.fmt.parseInt(u32, value, 10) catch std.process.fatal("{s} needs a number\n{s}", .{ arg, usage })
                else
                    value;
                continue :next;
            }
        }
        std.process.fatal("unknown argument: {s}\n{s}", .{ arg, usage });
    }
    const chrome_path = options.chrome orelse std.process.fatal("--chrome is required\n{s}", .{usage});
    const zig_path = options.zig orelse std.process.fatal("--zig is required\n{s}", .{usage});
    const out = options.out orelse std.process.fatal("--out is required\n{s}", .{usage});
    const paired_out = options.@"paired-out" orelse std.process.fatal("--paired-out is required\n{s}", .{usage});
    if (try setup.isSameFile(arena, io, out, paired_out)) std.process.fatal("--out and --paired-out must be two files, because the scoreboard needs both", .{});
    if (options.busy) |text| if (!std.mem.eql(u8, text, "allow")) std.process.fatal("--busy only takes allow\n{s}", .{usage});
    if (options.@"alter-zig") |id| if (paired.pages.find(id) == null) std.process.fatal("no page named {s}", .{id});

    var random: [8]u8 = undefined;
    io.random(&random);
    const scratch = try std.fmt.allocPrint(arena, "{s}.{s}.tmp", .{ out, &std.fmt.bytesToHex(random, .lower) });
    try std.Io.Dir.cwd().createDirPath(io, scratch);
    defer machine.removeTree(io, scratch);

    // Hashing them now also brings both into memory before any clock starts,
    // and charges them to this process instead of a browser.
    const chrome: launch.Executable = try .open(arena, io, chrome_path);
    defer chrome.close(io);
    const zig: launch.Executable = try .open(arena, io, zig_path);
    defer zig.close(io);

    const compared = try compareFirst(arena, io, scratch, chrome, zig, paired_out) orelse return 1;
    if (options.@"alter-zig") |id| {
        const timed = for (compared.selection.pages) |page| {
            if (std.mem.eql(u8, page.page, id)) break true;
        } else false;
        if (!timed) std.process.fatal("{s} is not one of the pages that are timed", .{id});
    }
    const plan: plan_mod.Plan = .{
        .seed = options.seed,
        .cold_rounds = options.@"cold-rounds",
        .warm_blocks = options.@"warm-blocks",
        .warmup_rounds = options.@"warmup-rounds",
        .warm_rounds = options.@"warm-rounds",
        .memory_runs = options.@"memory-runs",
        .memory_passes = options.@"memory-passes",
        .pages = compared.selection.pages,
        .left_out = compared.selection.left_out,
    };
    plan.check() catch |err| std.process.fatal("this plan cannot be used: {t}. Cold rounds and memory runs must be even, warm blocks a multiple of 4", .{err});

    var bench: benchmark_run.Bench = .{
        .arena = arena,
        .gpa = init.gpa,
        .io = io,
        .scratch = scratch,
        .exes = .init(.{ .chrome = chrome, .zig = zig }),
        .plan = plan,
        .site = .{ .arena = arena, .documents = try paired.interactions.documents(arena) },
        .expected = compared.expected,
        .altered = options.@"alter-zig",
        .patience = .fromSeconds(options.@"wait-quiet"),
        .busy_allowed = options.busy != null,
    };
    bench.run() catch |err| switch (err) {
        error.MachineBusy => {
            std.debug.print("nothing was reported: others use this machine. Wait with --wait-quiet, or mark the result with --busy allow\n", .{});
            return 1;
        },
        error.BrowserStillRunning => {
            std.debug.print("nothing was reported: a browser was still running when the next one should have started\n", .{});
            return 1;
        },
        else => |e| return e,
    };

    const status = try machine.text(arena, io, "/proc/self/status");
    const allowed = "Cpus_allowed_list:";
    const allowed_at = std.mem.indexOf(u8, status, allowed) orelse return error.NoCpuFacts;
    const allowed_line = status[allowed_at + allowed.len ..];
    const uts = std.posix.uname();
    const cpu = try machine.cpu(arena, io);
    var doc: report.Document = .{
        .failure = null,
        .correctness_sha256 = compared.correctness,
        .altered_zig_page = options.@"alter-zig",
        .chrome = .{ .product = compared.chrome_product, .sha256 = chrome.sha256, .flags = &paired.chrome.flags },
        .zig = .{ .product = compared.zig_product, .sha256 = zig.sha256, .flags = &.{}, .optimize = compared.zig_optimize },
        .machine = .{
            .host = std.mem.sliceTo(&uts.nodename, 0),
            .os = try std.fmt.allocPrint(arena, "{s} {s}", .{ std.mem.sliceTo(&uts.sysname, 0), std.mem.sliceTo(&uts.release, 0) }),
            .arch = std.mem.sliceTo(&uts.machine, 0),
            .cpu = cpu.model,
            .logical_cpus = @intCast(cpu.count),
            .allowed_cpus = std.mem.trim(u8, allowed_line[0 .. std.mem.indexOfScalar(u8, allowed_line, '\n') orelse allowed_line.len], " \t"),
            .governor = machine.text(arena, io, "/sys/devices/system/cpu/cpu0/cpufreq/scaling_governor") catch null,
        },
        .viewport = paired.pages.viewport,
        .plan = plan,
        .activity = bench.activity.items,
        .rounds = bench.rounds.items,
        .memory = bench.readings.items,
    };
    doc.failure = try doc.problem(arena);
    var json: std.Io.Writer.Allocating = .init(arena);
    try doc.write(&json.writer);
    try std.Io.Dir.cwd().writeFile(io, .{ .sub_path = out, .data = json.written() });

    var buf: [4096]u8 = undefined;
    var stdout = std.Io.File.stdout().writerStreaming(io, &buf);
    const w = &stdout.interface;
    if (doc.gap(arena) catch null == null) {
        try report.writeHeading(w);
        for (try report.summarize(arena, doc)) |row| try report.writeRow(w, row);
    }
    if (!doc.isQuiet()) try w.writeAll("NOT QUIET: others used the machine during timed blocks\n");
    if (doc.failure) |reason| try w.print("failed: {s}\n", .{reason});
    try w.print("correctness_sha256={s}\n", .{&compared.correctness});
    try w.flush();
    return if (doc.failure == null) 0 else 1;
}

/// What the timed part needs of the comparison.
const Compared = struct {
    correctness: [64]u8,
    selection: plan_mod.Selection,
    expected: @FieldType(benchmark_run.Bench, "expected"),
    chrome_product: []const u8,
    zig_product: []const u8,
    zig_optimize: ?[]const u8,
};

/// Null when nothing may be timed. The comparison fills hundreds of megabytes,
/// which are given back before the clock starts: starting a process copies the
/// page tables of this one, so they would be part of every cold start.
fn compareFirst(arena: std.mem.Allocator, io: std.Io, scratch: []const u8, chrome: launch.Executable, zig: launch.Executable, out: []const u8) !?Compared {
    var own: std.heap.ArenaAllocator = .init(std.heap.page_allocator);
    defer own.deinit();
    var runner: main_paired.Runner = .{
        .arena = own.allocator(),
        .io = io,
        .scratch = scratch,
        .chrome = .{ .name = "chrome", .exe = chrome.path },
        .zig = .{ .name = "zig", .exe = zig.path },
    };
    var helpers: []const []const u8 = &.{};
    const compared = compared: {
        defer runner.chrome.stop();
        defer runner.zig.stop();
        const compared = try runner.compare(null);
        if (runner.chrome.process) |process| {
            helpers = try machine.family(own.allocator(), io, .{}, try std.fmt.allocPrint(own.allocator(), "{d}", .{process.child.id.?}));
        }
        break :compared compared;
    };
    // The first timed block must not run beside them.
    try machine.awaitEnd(own.allocator(), io, .{}, helpers, .fromSeconds(30));
    var json: std.Io.Writer.Allocating = .init(own.allocator());
    try compared.write(&json.writer);
    try std.Io.Dir.cwd().writeFile(io, .{ .sub_path = out, .data = json.written() });
    const correctness = compared.correctnessHash() orelse {
        std.debug.print("nothing was timed, because the comparison failed: {s}\n", .{compared.failure().?});
        return null;
    };
    if (!std.mem.eql(u8, &compared.chrome.sha256, &chrome.sha256) or !std.mem.eql(u8, &compared.zig.sha256, &zig.sha256)) return error.ExecutableChanged;

    const rows = try own.allocator().alloc(plan_mod.Row, compared.records.len);
    for (rows, compared.records) |*row, r| row.* = .{ .page = r.page, .slice = r.slice, .status = r.status };
    const selection = try plan_mod.select(arena, rows);
    return .{
        .correctness = correctness,
        .selection = selection,
        .expected = try benchmark_run.Bench.expect(arena, selection.pages, compared.records),
        .chrome_product = try arena.dupe(u8, compared.chrome.product),
        .zig_product = try arena.dupe(u8, compared.zig.product),
        .zig_optimize = if (compared.zig.optimize) |mode| try arena.dupe(u8, mode) else null,
    };
}
