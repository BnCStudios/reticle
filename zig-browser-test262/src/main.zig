//! Runs original Test262 files on our engine and Chrome.

const std = @import("std");
const builtin = @import("builtin");
const test262 = @import("test262");
const spawn = @import("spawn.zig");
const chrome = @import("chrome.zig");
const files = @import("files.zig");
const pool = @import("pool.zig");

const plan = test262.plan;
const syntax = test262.syntax;
const Record = test262.report.Record;

/// Directory of the engine under test in this repository.
const engine_path = "zig-browser-js";

const Options = struct {
    test262: []const u8,
    out: []const u8,
    /// Executable of our engine's process.
    zig: []const u8,
    /// Repository that holds the engine sources, for the report's identity.
    engine: []const u8,
    /// The pinned Chrome. Without it only our engine runs, and the scorecard
    /// refuses the report.
    chrome: []const u8 = "",
    /// An earlier report to compare our engine's results with.
    baseline: []const u8 = "",
    slice: plan.Slice = .bigint,
    /// Keeps only paths that start with this text.
    filter: []const u8 = "",
    jobs: usize = 2,
    @"deadline-ms": u32 = 20_000,
};

pub fn main(init: std.process.Init) !u8 {
    const arena = init.arena.allocator();
    const io = init.io;
    const options = try parseOptions(try init.minimal.args.toSlice(arena));

    const head = try git(arena, io, options.test262, &.{ "rev-parse", "HEAD" });
    const status = try git(arena, io, options.test262, &.{ "status", "--porcelain", "--untracked-files=all", "--ignored" });
    test262.checkout.verify(head, status) catch |err| std.process.fatal("refusing {s}: {s} (need an unmodified checkout of {s})", .{
        options.test262, @errorName(err), test262.checkout.pinned_commit,
    });
    const with_chrome = options.chrome.len > 0;
    if (with_chrome and !std.mem.eql(u8, &try hashFile(arena, io, options.chrome), test262.cdp.pinned_sha256)) std.process.fatal("refusing {s}: not the pinned Chrome {s}", .{ options.chrome, test262.cdp.pinned_version });

    const baseline = if (options.baseline.len == 0) null else std.Io.Dir.cwd().readFileAlloc(io, options.baseline, arena, .limited(256 << 20)) catch |err| std.process.fatal("cannot read {s}: {s}", .{ options.baseline, @errorName(err) });

    // Read before the run: it takes an hour, and the checkout may change meanwhile.
    const engine_commit = try git(arena, io, options.engine, &.{ "rev-parse", "HEAD" });
    const engine_modified = (try git(arena, io, options.engine, &.{ "status", "--porcelain", "--", engine_path, ":(exclude,glob)**/.zig-cache/**", ":(exclude,glob)**/zig-out/**" })).len > 0;
    const zig_tree = try git(arena, io, options.engine, &.{ "rev-parse", "HEAD:" ++ engine_path });

    const started: std.Io.Timestamp = .now(io, .awake);
    const cases = try collect(arena, io, options);
    if (cases.len == 0) std.process.fatal("no test file matches the selection", .{});

    var shared: Shared = .{
        .io = io,
        .gpa = std.heap.smp_allocator,
        .options = options,
        .scratch = try std.fmt.allocPrint(arena, "{s}.tmp", .{options.out}),
        .threads = try arena.alloc(std.Thread, options.jobs),
        .cases = cases,
    };
    // Everything temporary lives next to the report and is removed afterwards.
    files.withScratch(io, shared.scratch, &shared, Shared.run) catch |err| {
        std.debug.print("run aborted at {s}: {s}\n", .{ if (shared.failed_path.len > 0) shared.failed_path else shared.scratch, @errorName(err) });
        return 1;
    };

    const records = try arena.alloc(Record, cases.len);
    for (records, cases) |*record, case| record.* = .{ .path = case.path, .variant = case.variant, .verdicts = case.verdicts };
    const hash = try test262.report.resultsHash(arena, records);

    var out: std.Io.Writer.Allocating = .init(arena);
    try std.json.Stringify.value(.{
        .format = test262.report.format_name,
        .test262_commit = test262.checkout.pinned_commit,
        .slice = options.slice,
        .filter = options.filter,
        .engine_commit = engine_commit,
        .engine_modified = engine_modified,
        .zig_tree = zig_tree,
        .engine_build_mode = builtin.mode,
        .chrome = if (with_chrome) test262.cdp.pinned_version else null,
        .chrome_sha256 = if (with_chrome) test262.cdp.pinned_sha256 else null,
        .deadline_ms = options.@"deadline-ms",
        // Syntax that each target rejects in valid programs.
        .syntax_missing = .{
            .zig = try syntax.names(arena, shared.absent.get(.zig)),
            .chrome = try syntax.names(arena, shared.absent.get(.chrome)),
        },
        .results = records.len,
        .results_sha256 = &hash,
        .elapsed_ms = started.untilNow(io, .awake).toMilliseconds(),
        .jobs = options.jobs,
    }, .{}, &out.writer);
    try out.writer.writeByte('\n');
    for (records) |record| try record.write(&out.writer);
    try std.Io.Dir.cwd().writeFile(io, .{ .sub_path = options.out, .data = out.written() });

    var buf: [4096]u8 = undefined;
    var stdout = std.Io.File.stdout().writerStreaming(io, &buf);
    try test262.report.writeSummary(&stdout.interface, records, with_chrome);
    try stdout.interface.print("results_sha256={s}\n", .{&hash});
    var lost: usize = 0;
    if (baseline) |text| {
        const changes = test262.report.compare(arena, text, records) catch |err| std.process.fatal("{s} is not a whole report of this program: {s}", .{ options.baseline, @errorName(err) });
        for (changes.lost) |r| try stdout.interface.print("no longer passes: {s} ({t}): {s}\n", .{ r.path, r.variant, r.verdicts.get(.zig).reason });
        lost = changes.lost.len;
        try stdout.interface.print("against the baseline: {d} newly pass, {d} no longer pass, {d} not in it\n", .{ changes.gained, lost, changes.unknown });
    }
    try stdout.interface.flush();
    return @intFromBool(lost > 0);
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
                    plan.Slice => std.meta.stringToEnum(T, args[i + 1]) orelse std.process.fatal("unknown slice {s}", .{args[i + 1]}),
                    else => std.fmt.parseInt(T, args[i + 1], 10) catch std.process.fatal("{s} needs a number", .{args[i]}),
                };
                break true;
            }
        } else false;
        if (!known) std.process.fatal("unknown argument {s}", .{args[i]});
    }
    const defaults: Options = .{ .test262 = "", .out = "", .zig = "", .engine = "" };
    inline for (fields.field_names, 0..) |name, n| {
        if (!seen[n]) {
            if (n < 4) std.process.fatal("--{s} is required", .{name});
            @field(options, name) = @field(defaults, name);
        }
    }
    if (options.jobs == 0 or options.@"deadline-ms" == 0) std.process.fatal("--jobs and --deadline-ms must be positive", .{});
    return options;
}

const Case = struct {
    path: []const u8,
    variant: plan.Variant,
    verdicts: test262.report.Verdicts = .initFill(.{ .outcome = .unsupported, .reason = "not run" }),
};

/// Every selected file in every variant, sorted. The list comes from the
/// pinned commit, and all of `test` and `harness` must match it on disk.
fn collect(arena: std.mem.Allocator, io: std.Io, options: Options) ![]Case {
    var cases: std.ArrayList(Case) = .empty;
    const listing = try git(arena, io, options.test262, &.{ "ls-tree", "-r", "-z", test262.checkout.pinned_commit, "--", "harness", "test" });
    const entries = test262.checkout.parseTree(arena, listing) catch |err| std.process.fatal("git ls-tree: {s}", .{@errorName(err)});
    var file_arena: std.heap.ArenaAllocator = .init(std.heap.smp_allocator);
    defer file_arena.deinit();
    for (entries) |entry| {
        _ = file_arena.reset(.retain_capacity);
        const text = files.readVerified(file_arena.allocator(), io, options.test262, entry) catch |err| {
            std.process.fatal("refusing {s}: {s}: {s} (need a complete checkout of {s})", .{ options.test262, entry.path, @errorName(err), test262.checkout.pinned_commit });
        };
        const path = entry.path;
        if (!std.mem.startsWith(u8, path, "test/") or !plan.isTestFile(path) or !std.mem.startsWith(u8, path, options.filter)) continue;
        const meta = test262.meta.parse(file_arena.allocator(), text) catch |err| std.process.fatal("{s}: {s}", .{ path, @errorName(err) });
        if (!plan.selected(options.slice, path, &meta)) continue;
        const variants = plan.variants(&meta);
        for (variants.slice()) |variant| try cases.append(arena, .{ .path = path, .variant = variant });
    }
    std.mem.sort(Case, cases.items, {}, struct {
        fn lessThan(_: void, a: Case, b: Case) bool {
            return Record.lessThan({}, .{ .path = a.path, .variant = a.variant, .verdicts = undefined }, .{ .path = b.path, .variant = b.variant, .verdicts = undefined });
        }
    }.lessThan);
    return cases.items;
}

const Shared = struct {
    io: std.Io,
    gpa: std.mem.Allocator,
    options: Options,
    scratch: []const u8,
    threads: []std.Thread,
    cases: []Case,
    absent: std.enums.EnumArray(plan.Target, syntax.Set) = .initFill(.empty),
    next: std.atomic.Value(usize) = .init(0),
    mutex: std.Io.Mutex = .init,
    failure: ?anyerror = null,
    failed_path: []const u8 = "",

    fn targets(self: *const Shared) []const plan.Target {
        return if (self.options.chrome.len > 0) &.{ .zig, .chrome } else &.{.zig};
    }

    fn run(self: *Shared) !void {
        try probe(self);
        try pool.run(self.threads, self);
        if (self.failure) |err| return err;
    }

    pub fn spawn(self: *Shared, index: usize) std.Thread.SpawnError!std.Thread {
        return .spawn(.{ .stack_size = 16 << 20 }, worker, .{ self, index });
    }

    /// Workers stop at their next file.
    pub fn stop(self: *Shared) void {
        self.next.store(self.cases.len, .monotonic);
    }
};

/// Finds the syntax that each target cannot parse in a valid program.
fn probe(shared: *Shared) !void {
    var arena_state: std.heap.ArenaAllocator = .init(shared.gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const scratch = try std.fmt.allocPrint(shared.gpa, "{s}/probe", .{shared.scratch});
    defer shared.gpa.free(scratch);
    try std.Io.Dir.cwd().createDir(shared.io, scratch, .default_dir);
    const request_path = try std.fmt.allocPrint(shared.gpa, "{s}/request.json", .{scratch});
    defer shared.gpa.free(request_path);
    var browser = newBrowser(shared, scratch);
    defer browser.stop();

    for (syntax.families, 0..) |family, i| for (family.probes) |text| for (shared.targets()) |target| {
        _ = arena_state.reset(.retain_capacity);
        shared.failed_path = family.name;
        const observation: test262.judge.Observation = if (family.module and target != .chrome)
            .{ .unsupported = plan.no_modules }
        else
            try runText(shared, arena, target, request_path, &browser, .{
                .path = chrome.probe_path,
                .text = text,
                .harness = &.{},
                .strict = false,
                .is_module = family.module,
                .is_async = false,
            });
        // Too slow is not the same as unable; a guess would change results.
        if (observation == .timeout) return error.ProbeTimeout;
        if (!syntax.parsed(observation)) shared.absent.getPtr(target).set(i);
    };
    shared.failed_path = "";
}

fn newBrowser(shared: *Shared, scratch: []const u8) chrome.Chrome {
    return .{
        .gpa = shared.gpa,
        .io = shared.io,
        .exe = shared.options.chrome,
        .checkout = shared.options.test262,
        .scratch = scratch,
        .deadline_ms = shared.options.@"deadline-ms",
    };
}

fn worker(shared: *Shared, index: usize) void {
    var case_path: []const u8 = "";
    work(shared, index, &case_path) catch |err| {
        shared.mutex.lockUncancelable(shared.io);
        defer shared.mutex.unlock(shared.io);
        if (shared.failure == null) {
            shared.failure = err;
            shared.failed_path = case_path;
        }
        shared.stop();
    };
}

fn work(shared: *Shared, index: usize, case_path: *[]const u8) !void {
    var arena_state: std.heap.ArenaAllocator = .init(shared.gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const scratch = try std.fmt.allocPrint(shared.gpa, "{s}/{d}", .{ shared.scratch, index });
    defer shared.gpa.free(scratch);
    try std.Io.Dir.cwd().createDir(shared.io, scratch, .default_dir);
    const request_path = try std.fmt.allocPrint(shared.gpa, "{s}/request.json", .{scratch});
    defer shared.gpa.free(request_path);

    var browser = newBrowser(shared, scratch);
    defer browser.stop();
    while (true) {
        const n = shared.next.fetchAdd(1, .monotonic);
        if (n >= shared.cases.len) return;
        if (n % 2000 == 0 and n > 0) std.debug.print("{d} of {d}\n", .{ n, shared.cases.len });
        _ = arena_state.reset(.retain_capacity);
        const case = &shared.cases[n];
        case_path.* = case.path;
        for (shared.targets()) |target| {
            const verdict = try runCase(shared, arena, case, target, request_path, &browser);
            case.verdicts.set(target, .{ .outcome = verdict.outcome, .reason = try shared.gpa.dupe(u8, verdict.reason) });
        }
    }
}

fn runCase(shared: *Shared, arena: std.mem.Allocator, case: *const Case, target: plan.Target, request_path: []const u8, browser: *chrome.Chrome) !test262.judge.Verdict {
    const text = try readFile(shared, arena, case.path);
    const meta = try test262.meta.parse(arena, text);
    const names = try plan.harnessFiles(arena, &meta);
    const harness = try arena.alloc(test262.wire.Source, names.len);
    const sources = try arena.alloc([]const u8, names.len + 1);
    sources[0] = text;
    for (names, harness, sources[1..]) |name, *file, *source| {
        file.* = .{ .name = name, .text = try readFile(shared, arena, try std.fmt.allocPrint(arena, "harness/{s}", .{name})) };
        source.* = file.text;
    }
    const observation: test262.judge.Observation = if (try plan.unsupported(arena, target, case.path, &meta, sources)) |reason|
        .{ .unsupported = reason }
    else
        try runText(shared, arena, target, request_path, browser, .{
            .path = case.path,
            .text = text,
            .harness = harness,
            .strict = case.variant.isStrict(),
            .is_module = case.variant == .module,
            .is_async = meta.has(.async),
        });
    const absent = if (meta.negative == null) null else syntax.firstCommon(
        shared.absent.get(target),
        try syntax.used(arena, text, meta.features),
    );
    return test262.judge.judge(arena, &meta, absent, observation);
}

const Program = struct {
    path: []const u8,
    text: []const u8,
    harness: []const test262.wire.Source,
    strict: bool,
    is_module: bool,
    is_async: bool,
};

fn runText(shared: *Shared, arena: std.mem.Allocator, target: plan.Target, request_path: []const u8, browser: *chrome.Chrome, program: Program) !test262.judge.Observation {
    return switch (target) {
        .chrome => browser.observe(arena, .{
            .path = program.path,
            .harness = program.harness,
            .text = if (program.strict) try std.mem.concat(arena, u8, &.{ plan.strict_prefix, program.text }) else program.text,
            .is_module = program.is_module,
            .is_async = program.is_async,
        }),
        .zig => spawn.observe(arena, shared.io, .{
            .exe = shared.options.zig,
            .request_path = request_path,
            .deadline_ms = shared.options.@"deadline-ms",
        }, .{
            .harness = program.harness,
            .test_file = .{ .name = program.path, .text = program.text },
            .strict = program.strict,
        }),
    };
}

fn readFile(shared: *Shared, arena: std.mem.Allocator, path: []const u8) ![]const u8 {
    const full = try std.fs.path.join(arena, &.{ shared.options.test262, path });
    return std.Io.Dir.cwd().readFileAlloc(shared.io, full, arena, .limited(16 << 20));
}

fn git(arena: std.mem.Allocator, io: std.Io, dir: []const u8, args: []const []const u8) ![]const u8 {
    const argv = try std.mem.concat(arena, []const u8, &.{ &.{ "git", "-C", dir }, args });
    const result = std.process.run(arena, io, .{ .argv = argv }) catch |err| std.process.fatal("cannot run git: {s}", .{@errorName(err)});
    if (!result.term.success()) std.process.fatal("git failed in {s}: {s}", .{ dir, std.mem.trim(u8, result.stderr, "\n") });
    return std.mem.trim(u8, result.stdout, "\n");
}

fn hashFile(arena: std.mem.Allocator, io: std.Io, path: []const u8) ![64]u8 {
    const file = std.Io.Dir.cwd().openFile(io, path, .{}) catch |err| std.process.fatal("cannot open {s}: {s}", .{ path, @errorName(err) });
    defer file.close(io);
    var hasher: std.crypto.hash.sha2.Sha256 = .init(.{});
    const buf = try arena.alloc(u8, 1 << 20);
    while (true) {
        const n = file.readStreaming(io, &.{buf}) catch |err| switch (err) {
            error.EndOfStream => break,
            else => |e| return e,
        };
        hasher.update(buf[0..n]);
    }
    return std.fmt.bytesToHex(hasher.finalResult(), .lower);
}
