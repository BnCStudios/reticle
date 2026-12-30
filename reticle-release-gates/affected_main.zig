//! `zig build affected`: runs the tests that the changes since a commit can reach.
const std = @import("std");
const affected = @import("affected.zig");
const registry = @import("audit_registry.zig");
const Allocator = std.mem.Allocator;
const Dir = std.Io.Dir;

const usage = "usage: browser-affected ZIG ROOT BASE JOBS VENDOR|- [--plan]";
const git_limit: std.Io.Limit = .limited(256 * 1024 * 1024);

pub fn main(init: std.process.Init) !void {
    const arena = init.arena.allocator();
    const args = try init.minimal.args.toSlice(arena);
    const only_plan = args.len == 7 and std.mem.eql(u8, args[6], "--plan");
    if (args.len != 6 and !only_plan) std.process.fatal(usage, .{});
    var root = try Dir.cwd().openDir(init.io, args[2], .{});
    defer root.close(init.io);
    const run: Run = .{ .arena = arena, .io = init.io, .root = root, .configuration = try configHash(init.io, args) };

    // Not `init.gpa`: that one checks every use here, which takes most of the time.
    const choices = run.choose(std.heap.smp_allocator, args[3]) catch |err| switch (err) {
        error.CannotTell => try affected.everything(arena, init.io, &registry.native, root, "there is nothing to compare with"),
        else => |e| return e,
    };
    printPlan(choices, only_plan);
    if (only_plan) return;

    const jobs = try std.fmt.parseInt(u8, args[4], 10);
    if (jobs == 0 or jobs > 16) return error.InvalidPackageJobs;
    const cpus = std.Thread.getCpuCount() catch 1;
    const memory = std.process.totalSystemMemory() catch 0;
    const budget = @max(1, @min(8, (memory >> 30) * 2 / 3));
    const limit = @max(1, @min(4, cpus / jobs));
    var pending: std.ArrayList(Running) = .empty;
    defer for (pending.items) |*task| task.child.kill(init.io);
    var used: usize = 0;
    var failed: usize = 0;
    var done: usize = 0;
    for (choices) |*choice| {
        if (choice.isEmpty()) continue;
        while (pending.items.len > 0 and (pending.items.len >= limit or used + choice.gate.memory_gib > budget)) {
            var first = pending.orderedRemove(0);
            failed += try first.finish(init.io);
            used -= first.gate.memory_gib;
        }
        done += 1;
        var env = try init.environ_map.clone(arena);
        const command = try commandFor(arena, choice, args[1], jobs, args[5], &env);
        std.debug.print("\n{s}\n", .{choice.gate.package});
        var dir = try root.openDir(init.io, choice.gate.package, .{});
        defer dir.close(init.io);
        try pending.ensureUnusedCapacity(arena, 1);
        const child = try std.process.spawn(init.io, .{
            .argv = command,
            .cwd = .{ .dir = dir },
            .environ_map = &env,
            .stdin = .ignore,
        });
        pending.appendAssumeCapacity(.{ .gate = choice.gate, .child = child });
        used += choice.gate.memory_gib;
    }
    while (pending.pop()) |task| {
        var last = task;
        failed += try last.finish(init.io);
    }
    std.debug.print("\n{d} of {d} gates failed\n", .{ failed, done });
    if (failed != 0) std.process.exit(1);
}

const Running = struct {
    gate: registry.Gate,
    child: std.process.Child,

    fn finish(self: *Running, io: std.Io) !usize {
        const passed = (try self.child.wait(io)).success();
        std.debug.print("{s}: {s}\n", .{ self.gate.package, if (passed) "passed" else "FAILED" });
        return @intFromBool(!passed);
    }
};

const Run = struct {
    arena: Allocator,
    io: std.Io,
    root: Dir,
    configuration: Hash,

    fn changes(run: Run, commit: []const u8) !std.ArrayList([]const u8) {
        var changed: std.ArrayList([]const u8) = .empty;
        for ([_][]const u8{
            try run.git(&.{ "diff", "--name-only", "--no-renames", "--no-ext-diff", "-z", commit, "--" }),
            try run.git(&.{ "ls-files", "--others", "--exclude-standard", "-z" }),
        }) |list| {
            var paths = std.mem.tokenizeScalar(u8, list, 0);
            while (paths.next()) |path| try changed.append(run.arena, path);
        }
        return changed;
    }

    /// `CannotTell` when git does not know what changed; then everything has to run.
    fn choose(run: Run, gpa: Allocator, base: []const u8) ![]affected.Choice {
        const found = try run.git(&.{ "merge-base", base, "HEAD" });
        const commit = std.mem.trim(u8, found, "\r\n");
        const changed = try run.changes(commit);
        std.debug.print("{d} files differ from {s}, where this branch left {s}\n", .{ changed.items.len, commit[0..@min(commit.len, 10)], base });

        if (changed.items.len == 0) return &.{};
        var cache = try run.root.createDirPathOpen(run.io, ".zig-cache/affected-v2", .{});
        defer cache.close(run.io);
        const name = try run.key(commit, changed.items);
        if (try readPlan(run.arena, run.io, cache, name)) |plan| return plan;

        var random: [16]u8 = undefined;
        run.io.random(&random);
        const scratch = "work-" ++ std.fmt.bytesToHex(random, .lower);
        try cache.createDir(run.io, scratch, .default_dir);
        defer cache.deleteTree(run.io, scratch) catch {};
        var work = try cache.openDir(run.io, scratch, .{});
        defer work.close(run.io);
        var before = cache.openDir(run.io, commit, .{ .follow_symlinks = false }) catch |err| switch (err) {
            error.FileNotFound => blk: {
                const archive = try run.git(&.{ "archive", "--format=tar", commit });
                var reader: std.Io.Reader = .fixed(archive);
                {
                    var staging = try work.createDirPathOpen(run.io, "base", .{});
                    defer staging.close(run.io);
                    try std.tar.extract(run.io, staging, &reader, .{ .mode_mode = .ignore });
                }
                break :blk try publishBase(run.io, work, cache, commit);
            },
            else => |e| return e,
        };
        defer before.close(run.io);
        const choices = try affected.choose(run.arena, gpa, run.io, &registry.native, .{ .before = before, .after = run.root, .changed = changed.items });
        // Do not publish a plan for files edited while the graph was loading.
        const again = try run.changes(commit);
        if (!std.mem.eql(u8, name, try run.key(commit, again.items))) return error.CannotTell;
        try writePlan(run.arena, run.io, work, cache, name, choices);
        return choices;
    }

    /// The commit covers unchanged sources, manifests and pinned dependencies.
    /// The planner executable covers jig, the registry and the native target.
    /// Cache selections only. All selected commands still go through Zig's
    /// own build cache, which also tracks the actual files in the vendor tree.
    fn key(run: Run, commit: []const u8, changed: []const []const u8) ![]const u8 {
        var hash = run.configuration;
        field(&hash, commit);
        for (changed) |path| {
            field(&hash, path);
            const bytes = run.root.readFileAlloc(run.io, path, std.heap.smp_allocator, .limited(256 << 20)) catch |err| switch (err) {
                error.FileNotFound, error.NotDir => {
                    hash.update("D");
                    continue;
                },
                error.OutOfMemory, error.Canceled => |e| return e,
                else => return error.CannotTell,
            };
            defer std.heap.smp_allocator.free(bytes);
            hash.update("F");
            field(&hash, bytes);
        }
        var sum: [32]u8 = undefined;
        hash.final(&sum);
        return std.fmt.allocPrint(run.arena, "plan-{s}", .{std.fmt.bytesToHex(sum, .lower)});
    }

    fn git(run: Run, args: []const []const u8) ![]const u8 {
        const argv = try std.mem.concat(run.arena, []const u8, &.{ &.{ "git", "--no-optional-locks" }, args });
        const result = std.process.run(run.arena, run.io, .{ .argv = argv, .cwd = .{ .dir = run.root }, .stdout_limit = git_limit }) catch |err| switch (err) {
            error.OutOfMemory, error.Canceled => |e| return e,
            else => {
                std.debug.print("git {s}: {t}\n", .{ args[0], err });
                return error.CannotTell;
            },
        };
        if (result.term.success()) return result.stdout;
        std.debug.print("git {s}: {s}\n", .{ args[0], result.stderr });
        return error.CannotTell;
    }
};

fn printPlan(choices: []const affected.Choice, with_files: bool) void {
    var chosen: usize = 0;
    var tests: usize = 0;
    var gates: usize = 0;
    for (choices) |*choice| {
        chosen += choice.chosen;
        tests += choice.tests;
        if (choice.isEmpty()) continue;
        gates += 1;
        std.debug.print("{s}: {d} of {d} tests", .{ choice.gate.package, choice.chosen, choice.tests });
        if (choice.whole) |reason| {
            std.debug.print(", the whole gate: {s}\n", .{reason});
        } else std.debug.print(", in {d} of {d} files\n", .{ choice.files.items.len, choice.file_count });
        if (with_files and choice.whole == null) for (choice.files.items) |path| std.debug.print("  {s}\n", .{path});
    }
    std.debug.print("{d} of {d} tests, {d} of {d} gates\n", .{ chosen, tests, gates, choices.len });
}

fn commandFor(arena: Allocator, choice: *const affected.Choice, zig: []const u8, jobs: u8, vendor: []const u8, env: *std.process.Environ.Map) ![]const []const u8 {
    var command: std.ArrayList([]const u8) = .empty;
    const is_all = choice.whole != null or choice.files.items.len == choice.file_count;
    try command.appendSlice(arena, try choice.gate.command(arena, zig, jobs, is_all or choice.files.items.len != 0));
    if (!is_all) for (choice.files.items) |path| {
        try command.append(arena, try std.fmt.allocPrint(arena, "-Dtest-filter={s}", .{try affected.filterOf(arena, path)}));
    };
    if (choice.gate.vendored and !std.mem.eql(u8, vendor, "-")) {
        try command.appendSlice(arena, &.{ "--system", vendor });
        // As in the root build.zig.
        try env.put("ZIG_GLOBAL_CACHE_DIR", "../.zig-cache/vendored-gates");
    }
    return command.items;
}

const Hash = std.crypto.hash.Blake3;

fn field(hash: *Hash, bytes: []const u8) void {
    var size: [8]u8 = undefined;
    std.mem.writeInt(u64, &size, bytes.len, .little);
    hash.update(&size);
    hash.update(bytes);
}

fn configHash(io: std.Io, args: []const []const u8) !Hash {
    var hash: Hash = .init(.{});
    for (args[0..2]) |path| {
        const bytes = try Dir.cwd().readFileAlloc(io, path, std.heap.smp_allocator, .limited(1 << 30));
        defer std.heap.smp_allocator.free(bytes);
        field(&hash, bytes);
    }
    for (args[4..6]) |arg| field(&hash, arg);
    return hash;
}

/// Publishing a complete directory is atomic. Another writer for this commit
/// may win. A failed writer owns only its own scratch directory.
pub fn publishBase(io: std.Io, work: Dir, cache: Dir, commit: []const u8) !Dir {
    work.rename("base", cache, commit, io) catch |err| switch (err) {
        error.DirNotEmpty, error.AccessDenied => {},
        else => |e| return e,
    };
    return cache.openDir(io, commit, .{ .follow_symlinks = false });
}

const Saved = struct {
    tests: usize,
    chosen: usize,
    files: []const []const u8,
    file_count: usize,
    has_checks: bool,
    whole: ?[]const u8,
};

fn writePlan(a: Allocator, io: std.Io, work: Dir, cache: Dir, name: []const u8, choices: []const affected.Choice) !void {
    const rows = try a.alloc(Saved, choices.len);
    for (rows, choices) |*row, c| row.* = .{
        .tests = c.tests,
        .chosen = c.chosen,
        .files = c.files.items,
        .file_count = c.file_count,
        .has_checks = c.has_checks,
        .whole = c.whole,
    };
    const bytes = try std.json.Stringify.valueAlloc(a, rows, .{});
    var sum: [32]u8 = undefined;
    Hash.hash(bytes, &sum, .{});
    try work.writeFile(io, .{ .sub_path = "plan", .data = try std.mem.concat(a, u8, &.{ &sum, bytes }) });
    try work.rename("plan", cache, name, io);
}

fn readPlan(a: Allocator, io: std.Io, cache: Dir, name: []const u8) !?[]affected.Choice {
    const data = cache.readFileAlloc(io, name, a, .limited(16 << 20)) catch |err| switch (err) {
        error.FileNotFound => return null,
        else => |e| return e,
    };
    if (data.len < 32) return null;
    var sum: [32]u8 = undefined;
    Hash.hash(data[32..], &sum, .{});
    if (!std.mem.eql(u8, data[0..32], &sum)) return null;
    const rows = std.json.parseFromSliceLeaky([]Saved, a, data[32..], .{}) catch return null;
    if (rows.len != registry.native.len) return null;
    const choices = try a.alloc(affected.Choice, rows.len);
    for (choices, rows, registry.native) |*choice, row, gate| {
        choice.* = .{ .gate = gate, .tests = row.tests, .chosen = row.chosen, .file_count = row.file_count, .has_checks = row.has_checks, .whole = row.whole };
        try choice.files.appendSlice(a, row.files);
    }
    return choices;
}
