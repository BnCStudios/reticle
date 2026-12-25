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
    const options = try parseOptions(try init.minimal.args.toSlice(arena));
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
