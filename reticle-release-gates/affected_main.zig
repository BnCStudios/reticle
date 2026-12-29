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
    const run: Run = .{ .arena = arena, .io = init.io, .root = root };

    // Not `init.gpa`: that one checks every use here, which takes most of the time.
    const choices = run.choose(std.heap.smp_allocator, args[3]) catch |err| switch (err) {
        error.CannotTell => try affected.everything(arena, init.io, &registry.native, root, "there is nothing to compare with"),
        else => |e| return e,
    };
    printPlan(choices, only_plan);
    if (only_plan) return;

    var failed: usize = 0;
    var done: usize = 0;
    for (choices) |*choice| {
        if (choice.isEmpty()) continue;
        done += 1;
        var env = try init.environ_map.clone(arena);
        const command = try commandFor(arena, choice, args[1], args[4], args[5], &env);
        std.debug.print("\n{s}\n", .{choice.gate.package});
        var child = try std.process.spawn(init.io, .{
            .argv = command,
            .cwd = .{ .dir = try root.openDir(init.io, choice.gate.package, .{}) },
            .environ_map = &env,
            .stdin = .ignore,
        });
        const passed = (try child.wait(init.io)).success();
        failed += @intFromBool(!passed);
        std.debug.print("{s}: {s}\n", .{ choice.gate.package, if (passed) "passed" else "FAILED" });
    }
    std.debug.print("\n{d} of {d} gates failed\n", .{ failed, done });
    if (failed != 0) std.process.exit(1);
}

const Run = struct {
    arena: Allocator,
    io: std.Io,
    root: Dir,

    /// `CannotTell` when git does not know what changed; then everything has to run.
    fn choose(run: Run, gpa: Allocator, base: []const u8) ![]affected.Choice {
        const found = try run.git(&.{ "merge-base", base, "HEAD" });
        const commit = std.mem.trim(u8, found, "\r\n");
        var changed: std.ArrayList([]const u8) = .empty;
        for ([_][]const u8{
            try run.git(&.{ "diff", "--name-only", "--no-renames", "--no-ext-diff", "-z", commit, "--" }),
            try run.git(&.{ "ls-files", "--others", "--exclude-standard", "-z" }),
        }) |list| {
            var paths = std.mem.tokenizeScalar(u8, list, 0);
            while (paths.next()) |path| try changed.append(run.arena, path);
        }
        std.debug.print("{d} files differ from {s}, where this branch left {s}\n", .{ changed.items.len, commit[0..@min(commit.len, 10)], base });

        // The files of that commit, which may be gone from here.
        const place = ".zig-cache/affected";
        const archive = try run.git(&.{ "archive", "--format=tar", commit });
        run.root.deleteTree(run.io, place) catch |err| std.debug.print("{s}: {t}\n", .{ place, err });
        var before = try run.root.createDirPathOpen(run.io, place, .{});
        defer before.close(run.io);
        defer run.root.deleteTree(run.io, place) catch {};
        var reader: std.Io.Reader = .fixed(archive);
        try std.tar.extract(run.io, before, &reader, .{ .mode_mode = .ignore });
        return affected.choose(run.arena, gpa, run.io, &registry.native, .{ .before = before, .after = run.root, .changed = changed.items });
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

fn commandFor(arena: Allocator, choice: *const affected.Choice, zig: []const u8, jobs: []const u8, vendor: []const u8, env: *std.process.Environ.Map) ![]const []const u8 {
    var command: std.ArrayList([]const u8) = .empty;
    try command.appendSlice(arena, &.{ zig, "build" });
    const is_all = choice.whole != null or choice.files.items.len == choice.file_count;
    if (is_all or choice.files.items.len != 0) try command.append(arena, "test");
    try command.appendSlice(arena, choice.gate.also);
    try command.appendSlice(arena, &.{ "-Doptimize=ReleaseSafe", try std.fmt.allocPrint(arena, "-j{s}", .{jobs}), "--summary", "all" });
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
