//! Runs the tests of the checkout in one browser and writes one report.

const std = @import("std");
const builtin = @import("builtin");
const web_tests = @import("web_tests");
const paired = @import("paired");
const launch = @import("launch");
const spawn = @import("spawn.zig");
const Chrome = @import("chrome.zig").Chrome;
const Disk = @import("disk.zig").Disk;
const Server = @import("server.zig").Server;

const checkout = web_tests.checkout;
const plan = web_tests.plan;
const results = web_tests.results;
const Record = results.Record;
const Test = plan.Test;

const Options = struct {
    checkout: []const u8,
    out: []const u8,
    browser: results.Browser,
    /// Executable of our engine's process.
    zig: []const u8 = "",
    /// Repository of the engine, for the report's identity.
    engine: []const u8 = "",
    chrome: []const u8 = "",
    /// Keeps only tests whose path starts with this text.
    filter: []const u8 = "",
    jobs: usize = 2,
    @"deadline-ms": u32 = 120_000,
};

pub fn main(init: std.process.Init) !u8 {
    const arena = init.arena.allocator();
    const io = init.io;
    const args = try init.minimal.args.toSlice(arena);
    if (args.len > 1 and std.mem.eql(u8, args[1], "evaluate")) {
        evaluate(arena, io, args[2..]) catch |err| {
            std.debug.print("evaluation failed: {t}\n", .{err});
            return 1;
        };
        return 0;
    }
    const options = try parseOptions(args);
    const started: std.Io.Timestamp = .now(io, .awake);

    const listing = try git(arena, io, options.checkout, &(.{ "ls-files", "-t", "-z", "--" } ++ checkout.areas ++ checkout.support));
    checkout.verify(
        try git(arena, io, options.checkout, &.{ "rev-parse", "HEAD" }),
        try git(arena, io, options.checkout, &.{ "status", "--porcelain", "--untracked-files=all", "--ignored" }),
        listing,
    ) catch |err| std.process.fatal("refusing {s}: {s} (need an unmodified checkout of {s} with every directory in src/checkout.zig)", .{
        options.checkout, @errorName(err), checkout.pinned_commit,
    });

    const is_ours = options.browser == .zig;
    const engine_commit = if (is_ours) try git(arena, io, options.engine, &.{ "rev-parse", "HEAD" }) else null;
    const engine_modified = if (is_ours) (try git(arena, io, options.engine, &.{ "status", "--porcelain" })).len > 0 else null;

    var disk: Disk = .{ .io = io, .root = options.checkout };
    const tests = try collect(arena, disk.files(), listing, options.filter);
    if (tests.len == 0) std.process.fatal("no test matches the selection", .{});
    std.debug.print("{d} tests\n", .{tests.len});

    var shared: Shared = .{
        .io = io,
        .gpa = std.heap.smp_allocator,
        .options = options,
        .scratch = try std.fmt.allocPrint(arena, "{s}.tmp", .{options.out}),
        .tests = tests,
        .records = try arena.alloc(Record, tests.len),
    };
    const cwd = std.Io.Dir.cwd();
    // Everything temporary lies next to the report and is removed afterwards.
    try cwd.createDir(io, shared.scratch, .default_dir);
    // Fontconfig does not resolve relative names against the working directory.
    shared.scratch = try cwd.realPathFileAlloc(io, shared.scratch, arena);
    const outcome = shared.run(arena, disk.files());
    removeTree(io, shared.scratch);
    outcome catch |err| std.process.fatal("run aborted at {s}: {s}", .{ shared.failed_at, @errorName(err) });

    const report = try results.writeReport(arena, .{
        .format = results.format_name,
        .browser = options.browser,
        .wpt_commit = checkout.pinned_commit,
        .engine_commit = engine_commit,
        .engine_modified = engine_modified,
        .build_mode = if (is_ours) builtin.mode else null,
        .chrome = if (is_ours) null else paired.chrome.pinned_version,
        .filter = options.filter,
        .results_sha256 = "",
        .elapsed_ms = started.untilNow(io, .awake).toMilliseconds(),
        .jobs = options.jobs,
    }, shared.records);
    try cwd.writeFile(io, .{ .sub_path = options.out, .data = report });

    var buf: [4096]u8 = undefined;
    var stdout = std.Io.File.stdout().writerStreaming(io, &buf);
    var totals: std.enums.EnumArray(results.Outcome, usize) = .initFill(0);
    var blank: usize = 0;
    var with_error: usize = 0;
    for (shared.records) |record| {
        totals.getPtr(record.outcome).* += 1;
        if (record.outcome != .pass) continue;
        blank += @intFromBool(record.blank);
        with_error += @intFromBool(record.uncaught != null);
    }
    for (std.enums.values(results.Outcome)) |o| try stdout.interface.print("{t}={d} ", .{ o, totals.get(o) });
    if (is_ours) try stdout.interface.print("\nof the passes, {d} have a blank picture and {d} an uncaught script error", .{ blank, with_error });
    var reader = try results.Reader.open(arena, report);
    try stdout.interface.print("\nresults_sha256={s}\n", .{reader.header.results_sha256});
    _ = &reader;
    try stdout.interface.flush();
    return 0;
}

fn parseOptions(args: []const [:0]const u8) !Options {
    var options: Options = undefined;
    const fields = @typeInfo(Options).@"struct";
    var seen: [fields.field_names.len]bool = @splat(false);
    var i: usize = 1;
    while (i < args.len) : (i += 2) {
        if (i + 1 == args.len) std.process.fatal("{s} needs a value", .{args[i]});
        const known = inline for (fields.field_names, 0..) |name, n| {
            if (std.mem.eql(u8, args[i], "--" ++ name)) {
                seen[n] = true;
                const T = @FieldType(Options, name);
                @field(options, name) = switch (T) {
                    []const u8 => args[i + 1],
                    results.Browser => std.meta.stringToEnum(T, args[i + 1]) orelse std.process.fatal("unknown browser {s}", .{args[i + 1]}),
                    else => std.fmt.parseInt(T, args[i + 1], 10) catch std.process.fatal("{s} needs a number", .{args[i]}),
                };
                break true;
            }
        } else false;
        if (!known) std.process.fatal("unknown argument {s}", .{args[i]});
    }
    const defaults: Options = .{ .checkout = "", .out = "", .browser = .zig };
    inline for (fields.field_names, 0..) |name, n| {
        if (!seen[n]) {
            if (n < 3) std.process.fatal("--{s} is required", .{name});
            @field(options, name) = @field(defaults, name);
        }
    }
    if (options.jobs == 0 or options.@"deadline-ms" == 0) std.process.fatal("--jobs and --deadline-ms must be positive", .{});
    switch (options.browser) {
        .zig => if (options.zig.len == 0 or options.engine.len == 0) std.process.fatal("--zig and --engine are required", .{}),
        .chrome => if (options.chrome.len == 0) std.process.fatal("--chrome is required", .{}),
    }
    return options;
}

/// Every test of the areas, sorted.
fn collect(arena: std.mem.Allocator, files: web_tests.Files, listing: []const u8, filter: []const u8) ![]Test {
    var out: std.ArrayList(Test) = .empty;
    var entries = std.mem.tokenizeScalar(u8, listing, 0);
    while (entries.next()) |entry| {
        const path = entry["H ".len..];
        if (checkout.areaOf(path) == null or !std.mem.startsWith(u8, path, filter) or plan.isSupport(path)) continue;
        const text = try files.read(arena, path) orelse std.process.fatal("cannot read {s}", .{path});
        const found = plan.classify(arena, files, path, text) catch |err| std.process.fatal("{s}: {s}", .{ path, @errorName(err) });
        switch (found) {
            .support => {},
            .tests => |tests| try out.appendSlice(arena, tests),
        }
    }
    std.mem.sort(Test, out.items, {}, Test.lessThan);
    return out.items;
}

const Shared = struct {
    io: std.Io,
    gpa: std.mem.Allocator,
    options: Options,
    scratch: []const u8,
    tests: []const Test,
    records: []Record,
    server: Server = undefined,
    executable: ?launch.Executable = null,
    fonts_file: []const u8 = "",
    next: std.atomic.Value(usize) = .init(0),
    mutex: std.Io.Mutex = .init,
    failure: ?anyerror = null,
    failed_at: []const u8 = "the start",

    fn run(self: *Shared, arena: std.mem.Allocator, files: web_tests.Files) !void {
        if (self.options.browser == .zig) return self.work(arena);
        const executable: launch.Executable = try .open(arena, self.io, self.options.chrome);
        defer executable.close(self.io);
        if (!std.mem.eql(u8, &executable.sha256, paired.chrome.executable_sha256)) return error.NotThePinnedChrome;
        self.executable = executable;
        try self.writeFonts(arena, files);
        try self.server.start(self.gpa, self.io, files);
        defer self.server.stop();
        try self.work(arena);
    }

    /// Chrome gets the installed fonts and Ahem, as our engine does.
    fn writeFonts(self: *Shared, arena: std.mem.Allocator, files: web_tests.Files) !void {
        const cwd = std.Io.Dir.cwd();
        const directory = try std.fmt.allocPrint(arena, "{s}/fonts", .{self.scratch});
        try cwd.createDir(self.io, directory, .default_dir);
        const ahem = try files.read(arena, "fonts/Ahem.ttf") orelse return error.MissingAhem;
        try cwd.writeFile(self.io, .{ .sub_path = try std.fmt.allocPrint(arena, "{s}/Ahem.ttf", .{directory}), .data = ahem });
        self.fonts_file = try std.fmt.allocPrint(arena, "{s}/fonts.conf", .{self.scratch});
        try cwd.writeFile(self.io, .{ .sub_path = self.fonts_file, .data = try web_tests.fonts.configuration(arena, directory) });
    }

    fn work(self: *Shared, arena: std.mem.Allocator) !void {
        const threads = try arena.alloc(std.Thread, self.options.jobs);
        var started: usize = 0;
        {
            defer for (threads[0..started]) |thread| thread.join();
            errdefer self.next.store(self.tests.len, .monotonic);
            for (threads, 0..) |*thread, i| {
                thread.* = try .spawn(.{ .stack_size = 16 << 20 }, worker, .{ self, i });
                started += 1;
            }
        }
        if (self.failure) |err| return err;
    }

    fn worker(self: *Shared, index: usize) void {
        var at: []const u8 = "the start";
        self.loop(index, &at) catch |err| {
            self.mutex.lockUncancelable(self.io);
            defer self.mutex.unlock(self.io);
            if (self.failure == null) {
                self.failure = err;
                self.failed_at = at;
            }
            // The others stop at their next test.
            self.next.store(self.tests.len, .monotonic);
        };
    }

    fn loop(self: *Shared, index: usize, at: *[]const u8) !void {
        var arena_state: std.heap.ArenaAllocator = .init(self.gpa);
        defer arena_state.deinit();
        const arena = arena_state.allocator();
        const scratch = try std.fmt.allocPrint(self.gpa, "{s}/{d}", .{ self.scratch, index });
        defer self.gpa.free(scratch);
        try std.Io.Dir.cwd().createDir(self.io, scratch, .default_dir);
        const request_path = try std.fmt.allocPrint(self.gpa, "{s}/request.json", .{scratch});
        defer self.gpa.free(request_path);

        const is_chrome = self.options.browser == .chrome;
        var chrome: Chrome = .{
            .gpa = self.gpa,
            .io = self.io,
            .exe = if (self.executable) |e| e.path else "",
            .scratch = scratch,
            .fonts_file = self.fonts_file,
            .ports = if (is_chrome) .{ self.server.port(0), self.server.port(1) } else .{ 0, 0 },
            .process_arena = .init(self.gpa),
            .between = .init(self.gpa),
        };
        defer chrome.stop();
        while (true) {
            const n = self.next.fetchAdd(1, .monotonic);
            if (n >= self.tests.len) return;
            if (n % 1000 == 0 and n > 0) std.debug.print("{d} of {d}\n", .{ n, self.tests.len });
            const t = self.tests[n];
            at.* = t.url;
            const record: Record = if (t.unsupported) |reason|
                .{ .url = t.url, .kind = t.kind, .outcome = .unsupported, .reason = reason }
            else if (is_chrome)
                try chrome.run(arena, t)
            else
                try spawn.run(arena, self.io, .{
                    .exe = self.options.zig,
                    .checkout = self.options.checkout,
                    .request_path = request_path,
                    .deadline_ms = self.options.@"deadline-ms",
                }, t);
            self.records[n] = try record.clone(self.gpa);
            _ = arena_state.reset(.{ .retain_with_limit = 16 << 20 });
        }
    }
};

fn removeTree(io: std.Io, path: []const u8) void {
    // Helpers of a browser may still write for a moment after it ended.
    for (0..50) |_| {
        std.Io.Dir.cwd().deleteTree(io, path) catch {
            io.sleep(.fromMilliseconds(100), .awake) catch return;
            continue;
        };
        return;
    }
    std.debug.print("could not remove {s}\n", .{path});
}

fn git(arena: std.mem.Allocator, io: std.Io, dir: []const u8, args: []const []const u8) ![]const u8 {
    const argv = try std.mem.concat(arena, []const u8, &.{ &.{ "git", "-C", dir }, args });
    const result = std.process.run(arena, io, .{ .argv = argv }) catch |err| std.process.fatal("cannot run git: {s}", .{@errorName(err)});
    if (!result.term.success()) std.process.fatal("git failed in {s}: {s}", .{ dir, std.mem.trim(u8, result.stderr, "\n") });
    return std.mem.trim(u8, result.stdout, "\n");
}

fn readInput(a: std.mem.Allocator, io: std.Io, path: []const u8) ![]const u8 {
    return std.Io.Dir.cwd().readFileAlloc(io, path, a, .limited(1 << 30));
}

/// Runs without a browser, a checkout or a network connection.
fn evaluate(a: std.mem.Allocator, io: std.Io, args: []const []const u8) !void {
    if ((args.len == 5 or args.len == 6) and std.mem.eql(u8, args[0], "wpt")) {
        var reports: [4]results.Reader = undefined;
        for (&reports, args[1..5]) |*reader, path| reader.* = try .open(a, try readInput(a, io, path));
        const dispositions = if (args.len == 6)
            try std.json.parseFromSliceLeaky([]const web_tests.compare.Disposition, a, try readInput(a, io, args[5]), .{})
        else
            &.{};
        return web_tests.compare.evaluate(a, &reports, dispositions);
    }
    if ((args.len == 3 or args.len == 4) and std.mem.eql(u8, args[0], "paired")) {
        const before = try Paired.read(a, try readInput(a, io, args[1]));
        const after = try Paired.read(a, try readInput(a, io, args[2]));
        try after.check(a, before);
        if (args.len == 4) {
            const doc = try std.json.parseFromSliceLeaky(paired.benchmark.report.Document, a, try readInput(a, io, args[3]), .{});
            if (!std.mem.eql(u8, &before.correctness_sha256, &after.correctness_sha256)) return error.ChangedCorrectness;
            try after.checkBenchmark(a, doc);
        }
        return;
    }
    std.debug.print(
        \\evaluate wpt OLD_RETICLE OLD_CHROME NEW_RETICLE NEW_CHROME [DISPOSITIONS.json]
        \\evaluate paired OLD_PAIRED NEW_PAIRED [BENCHMARK.json]
        \\
    , .{});
    return error.InvalidArguments;
}

const Paired = struct {
    format: []const u8,
    complete: bool,
    failure: ?[]const u8,
    correctness_sha256: [64]u8,
    chrome: paired.report.Executable,
    zig: paired.report.Executable,
    viewport: [2]u32,
    altered_zig_page: ?[]const u8 = null,
    chrome_problem: ?[]const u8 = null,
    zig_problem: ?[]const u8 = null,
    machine: paired.report.Machine,
    slices: []const Slice,
    human_agent: ?Actors = null,

    // The producer keeps this comparison outside the main correctness hash.
    const Actors = struct {
        failure: ?[]const u8,
        correctness_sha256: ?[64]u8,
        sides: paired.judge.Names,
        rows: []const struct {
            page: []const u8,
            slice: paired.judge.Slice,
            status: paired.judge.Status,
            detail: []const u8 = "",
            human_evidence_sha256: ?[64]u8,
            agent_evidence_sha256: ?[64]u8,
            human_control_sha256: ?[64]u8 = null,
            agent_control_sha256: ?[64]u8 = null,
        },

        fn verified(self: Actors, a: std.mem.Allocator) ![]const Slice {
            if (self.failure != null or self.correctness_sha256 == null or
                !std.mem.eql(u8, self.sides[0], "human") or !std.mem.eql(u8, self.sides[1], "agent")) return error.InvalidActors;
            const rows = try a.alloc(paired.report.Comparison.Row, self.rows.len);
            const slices = try a.alloc(Slice, self.rows.len);
            for (self.rows, rows, slices) |r, *row, *slice| {
                row.* = .{
                    .page = r.page,
                    .slice = r.slice,
                    .status = r.status,
                    .detail = r.detail,
                    .evidence = .{ r.human_evidence_sha256, r.agent_evidence_sha256 },
                    .control = .{ r.human_control_sha256, r.agent_control_sha256 },
                };
                slice.* = .{
                    .page = r.page,
                    .slice = r.slice,
                    .status = r.status,
                    .chrome_evidence_sha256 = r.human_evidence_sha256,
                    .zig_evidence_sha256 = r.agent_evidence_sha256,
                };
            }
            const comparison: paired.report.Comparison = .{ .member = "human_agent", .what = "", .sides = self.sides, .rows = rows };
            const actual = comparison.hash() orelse return error.InvalidActors;
            if (!std.mem.eql(u8, &actual, &self.correctness_sha256.?)) return error.Damaged;
            return slices;
        }
    };

    const Slice = struct {
        page: []const u8,
        slice: paired.judge.Slice,
        status: paired.judge.Status,
        detail: []const u8 = "",
        chrome_evidence_sha256: ?[64]u8,
        zig_evidence_sha256: ?[64]u8,
        chrome_control_sha256: ?[64]u8 = null,
        zig_control_sha256: ?[64]u8 = null,

        fn comparable(row: Slice) bool {
            return row.status.isPaired() and row.chrome_evidence_sha256 != null and row.zig_evidence_sha256 != null;
        }

        fn key(row: Slice, a: std.mem.Allocator) ![]const u8 {
            return std.fmt.allocPrint(a, "{t}/{s}", .{ row.slice, row.page });
        }
    };

    fn read(a: std.mem.Allocator, data: []const u8) !Paired {
        const input = try std.json.parseFromSliceLeaky(Paired, a, data, .{ .ignore_unknown_fields = true });
        if (!std.mem.eql(u8, input.format, paired.report.format_name) or !input.complete or
            input.failure != null or input.altered_zig_page != null) return error.InvalidComparison;
        const records = try a.alloc(paired.report.SliceRecord, input.slices.len);
        for (records, input.slices) |*record, row| record.* = .{
            .page = row.page,
            .slice = row.slice,
            .status = row.status,
            .detail = row.detail,
            .chrome_evidence = row.chrome_evidence_sha256,
            .zig_evidence = row.zig_evidence_sha256,
            .chrome_control = row.chrome_control_sha256,
            .zig_control = row.zig_control_sha256,
        };
        const report: paired.report.Report = .{
            .chrome = input.chrome,
            .zig = input.zig,
            .machine = input.machine,
            .viewport = input.viewport,
            .chrome_problem = input.chrome_problem,
            .zig_problem = input.zig_problem,
            .records = records,
        };
        const actual = report.correctnessHash() orelse return error.IncompleteComparison;
        if (!std.mem.eql(u8, &actual, &input.correctness_sha256)) return error.Damaged;
        return input;
    }

    fn check(after: Paired, a: std.mem.Allocator, before: Paired) !void {
        if (!std.meta.eql(after.viewport, before.viewport)) return error.DifferentViewport;
        try checkSlices(a, before.slices, after.slices);
        const previous = if (before.human_agent) |actors| try actors.verified(a) else &.{};
        if (after.human_agent) |actors| {
            try checkSlices(a, previous, try actors.verified(a));
        } else if (before.human_agent != null) return error.MissingActors;
    }

    fn checkSlices(a: std.mem.Allocator, baseline: []const Slice, candidate: []const Slice) !void {
        var old: std.StringHashMapUnmanaged(Slice) = .empty;
        for (baseline) |row| {
            const entry = try old.getOrPut(a, try row.key(a));
            if (entry.found_existing) return error.DuplicateSlice;
            entry.value_ptr.* = row;
        }
        var seen: std.StringHashMapUnmanaged(void) = .empty;
        for (candidate) |row| {
            const key = try row.key(a);
            errdefer std.debug.print("paired regression at {s}\n", .{key});
            if ((try seen.getOrPut(a, key)).found_existing) return error.DuplicateSlice;
            const previous = old.get(key);
            if (previous) |p| {
                if (p.status == .equal and row.status != .equal) return error.LostEquality;
                if (p.comparable() and !row.comparable()) return error.LostComparison;
                if (p.status != .unsupported and row.status == .unsupported) return error.Unsupported;
            } else if (!row.comparable()) return error.NewUnpairedSlice;
            if ((row.chrome_evidence_sha256 == null or row.zig_evidence_sha256 == null) and
                (previous == null or (previous.?.chrome_evidence_sha256 != null and row.chrome_evidence_sha256 == null) or
                    (previous.?.zig_evidence_sha256 != null and row.zig_evidence_sha256 == null))) return error.OneSided;
        }
        var keys = old.keyIterator();
        while (keys.next()) |key| if (!seen.contains(key.*)) {
            std.debug.print("missing paired slice {s}\n", .{key.*});
            return error.MissingSlice;
        };
    }

    fn checkBenchmark(self: Paired, a: std.mem.Allocator, doc: paired.benchmark.report.Document) !void {
        if (!std.mem.eql(u8, doc.format, paired.benchmark.report.format_name) or doc.failure != null or
            try doc.problem(a) != null) return error.InvalidBenchmark;
        if (!std.mem.eql(u8, &doc.correctness_sha256, &self.correctness_sha256) or
            !std.mem.eql(u8, &doc.chrome.sha256, &self.chrome.sha256) or !std.mem.eql(u8, &doc.zig.sha256, &self.zig.sha256) or
            !std.meta.eql(doc.viewport, self.viewport)) return error.ChangedCorrectness;
        const plan_mod = paired.benchmark.plan;
        const rows = try a.alloc(plan_mod.Row, self.slices.len);
        for (rows, self.slices) |*row, r| row.* = .{ .page = r.page, .slice = r.slice, .status = r.status };
        const selection = try plan_mod.select(a, rows);
        if (selection.pages.len != doc.plan.pages.len) return error.ChangedSelection;
        for (selection.pages, doc.plan.pages) |expected, actual| {
            if (!std.mem.eql(u8, expected.page, actual.page) or expected.kind != actual.kind or
                !std.mem.eql(u8, &expected.fixture_sha256, &actual.fixture_sha256)) return error.ChangedFixture;
        }
    }
};
