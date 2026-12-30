//! Fails when a source file uses something that `placement.zon` keeps out of its
//! package, or imports something that it does not use.
const std = @import("std");
const jig = @import("jig");
const refs = jig.affected_tests;
const placement = jig.placement;
const static_check = jig.static_check;
const Allocator = std.mem.Allocator;

const contract: placement.contract.Config = @import("placement.zon");
const allowances: placement.scan.AllowanceList = @import("placement.allow.zon");

const File = struct { path: []const u8, text: [:0]const u8 };

pub fn main(init: std.process.Init) !void {
    const a = init.arena.allocator();
    const args = try init.minimal.args.toSlice(a);
    if (args.len != 3) std.process.fatal("usage: browser-audit-sources ROOT PACKAGES", .{});
    var root = try std.Io.Dir.cwd().openDir(init.io, args[1], .{ .iterate = true });
    defer root.close(init.io);
    const vendored = try std.Io.Dir.cwd().realPathFileAlloc(init.io, args[2], a);
    const files = try readFiles(a, init.io, root, vendored);
    var out: std.Io.Writer.Allocating = .init(a);
    if (!try placement.prove.proveConfig(init.gpa, &contract, &out.writer)) {
        std.process.fatal("placement.zon does not catch its own examples:\n{s}", .{out.written()});
    }
    const count = try inspect(std.heap.smp_allocator, init.io, a, files, allowances.allow, &out.writer);
    if (count != 0) {
        std.debug.print("{s}{d} problem(s); the rules are in reticle-release-gates/placement.zon\n", .{ out.written(), count });
        std.process.exit(1);
    }
    std.debug.print("{d} files keep to placement.zon\n", .{files.len});
}

/// Every file below `root` but those in caches, in build output and in the
/// absolute directory `vendored`. Links are not followed.
fn readFiles(a: Allocator, io: std.Io, root: std.Io.Dir, vendored: []const u8) ![]const File {
    var files: std.ArrayList(File) = .empty;
    var pending: std.ArrayList([]const u8) = .empty;
    try pending.append(a, "");
    while (pending.pop()) |parent| {
        var dir = try root.openDir(io, if (parent.len == 0) "." else parent, .{ .iterate = true });
        defer dir.close(io);
        if (std.mem.eql(u8, try dir.realPathFileAlloc(io, ".", a), vendored)) continue;
        var entries = dir.iterate();
        while (try entries.next(io)) |entry| {
            const path = if (parent.len == 0) try a.dupe(u8, entry.name) else try std.fmt.allocPrint(a, "{s}/{s}", .{ parent, entry.name });
            switch (entry.kind) {
                .directory => if (!placement.repo.isSkippedDir(entry.name)) try pending.append(a, path),
                .file => try files.append(a, .{
                    .path = path,
                    .text = if (placement.scan.needsText(path)) try dir.readFileAllocOptions(io, entry.name, a, .limited(static_check.MAX_SOURCE_BYTES), .of(u8), 0) else "",
                }),
                else => {},
            }
        }
    }
    return files.items;
}

/// One of several tasks that share the files.
const Worker = struct {
    arena: std.heap.ArenaAllocator,
    scanner: placement.scan.Scanner,
    imports: static_check.Report,
    failure: ?anyerror = null,
    private: std.ArrayList([]const u8) = .empty,

    fn run(worker: *Worker, files: []const File, next: *std.atomic.Value(usize)) void {
        while (true) {
            const index = next.fetchAdd(1, .monotonic);
            if (index >= files.len) return;
            worker.check(files[index]) catch |err| {
                worker.failure = err;
                return;
            };
        }
    }

    fn check(worker: *Worker, file: File) !void {
        worker.scanner.arena = worker.arena.allocator();
        try worker.scanner.file(file.path, file.text);
        if (!std.mem.endsWith(u8, file.path, ".zig")) return;
        if (try importsPrivate(file)) try worker.private.append(worker.scanner.arena, file.path);
        try static_check.checkSource(worker.scanner.gpa, .{
            .path = file.path,
            // By its own name it would leave out test files.
            .scope_path = "any.zig",
            .text = file.text,
        }, .{ .rules = .{
            .no_direct_io = false,
            .bounded_alloc = false,
            .no_env_flag = false,
            .stateful_invariants = false,
            .no_em_dash = false,
            .undeclared_authority = false,
        } }, &worker.imports);
    }
};

/// Writes what is wrong, in the order of the paths, and returns the number of problems.
fn inspect(gpa: Allocator, io: std.Io, a: Allocator, files: []const File, allowed: []const placement.scan.Allowance, out: *std.Io.Writer) !usize {
    const workers = try a.alloc(Worker, @max(1, @min(files.len, std.Thread.getCpuCount() catch 1, 8)));
    var ready: usize = 0;
    defer for (workers[0..ready]) |*worker| {
        worker.imports.deinit(gpa);
        worker.arena.deinit();
    };
    for (workers) |*worker| {
        worker.* = .{
            .arena = .init(gpa),
            .scanner = .{ .gpa = gpa, .arena = undefined, .rules = contract.rules },
            .imports = try .init(gpa),
        };
        ready += 1;
    }
    var next: std.atomic.Value(usize) = .init(0);
    var group: std.Io.Group = .init;
    defer group.cancel(io);
    for (workers) |*worker| group.async(io, Worker.run, .{ worker, files, &next });
    try group.await(io);

    var findings: std.ArrayList(placement.scan.Finding) = .empty;
    var unused: std.ArrayList(static_check.Diagnostic) = .empty;
    var count: usize = 0;
    for (workers) |*worker| {
        if (worker.failure) |err| return err;
        try findings.appendSlice(a, worker.scanner.findings.items);
        try unused.appendSlice(a, worker.imports.diagnostics());
        // A report has room for a fixed number of findings, and counts the others.
        count += worker.imports.dropped();
        for (worker.private.items) |path| {
            try out.print("{s}: import the package's public module instead of a private source file\n", .{path});
            count += 1;
        }
    }
    std.mem.sort(static_check.Diagnostic, unused.items, {}, isBefore);
    const problems = try placement.scan.judge(a, contract.rules, findings.items, allowed);
    count += problems.len;
    for (problems) |problem| {
        try out.print("{s}: {s}: {t}, {d} found and {d} allowed in placement.allow.zon\n", .{ problem.path, problem.rule, problem.kind, problem.found, problem.allowed });
        for (problem.findings) |finding| try out.print("  {s}:{d}:{d}: {s}\n", .{ finding.path, finding.line, finding.column, finding.subject });
    }
    for (unused.items) |diagnostic| {
        try diagnostic.writeText(out);
        count += 1;
    }
    return count;
}

fn isBefore(_: void, a: static_check.Diagnostic, b: static_check.Diagnostic) bool {
    return switch (std.mem.order(u8, a.path, b.path)) {
        .lt => true,
        .gt => false,
        .eq => a.line < b.line,
    };
}

fn expectProblems(expected: []const u8, count: usize, files: []const File, allowed: []const placement.scan.Allowance) !void {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    var out: std.Io.Writer.Allocating = .init(arena.allocator());
    const found = try inspect(std.testing.allocator, std.testing.io, arena.allocator(), files, allowed, &out.writer);
    try std.testing.expectEqualStrings(expected, out.written());
    try std.testing.expectEqual(count, found);
}

test "the contract catches every mistake that it plants" {
    var out: std.Io.Writer.Allocating = .init(std.testing.allocator);
    defer out.deinit();
    const proved = try placement.prove.proveConfig(std.testing.allocator, &contract, &out.writer);
    try std.testing.expectEqualStrings("", out.written());
    try std.testing.expect(proved);
}

test "a core package opens no socket and no file, and the packages for that do" {
    const opens = "const Io = @import(\"std\").Io;\npub const S = Io.net.Stream;\npub const D = Io.Dir;\n";
    try expectProblems(
        \\reticle-engine/src/a.zig: files: violation, 1 found and 0 allowed in placement.allow.zon
        \\  reticle-engine/src/a.zig:3:15: std.Io.Dir
        \\reticle-engine/src/a.zig: network: violation, 1 found and 0 allowed in placement.allow.zon
        \\  reticle-engine/src/a.zig:2:15: std.Io.net
        \\reticle-engine/src/a.zig: network.open: violation, 1 found and 0 allowed in placement.allow.zon
        \\  reticle-engine/src/a.zig:2:15: std.Io.net.Stream
        \\
    , 3, &.{.{ .path = "reticle-engine/src/a.zig", .text = opens }}, &.{});
    try expectProblems("", 0, &.{.{ .path = "reticle-window/src/a.zig", .text = opens }}, &.{});
    // A package that nobody has thought of yet is held to every rule.
    try expectProblems(
        \\reticle-new/src/a.zig: files: violation, 1 found and 0 allowed in placement.allow.zon
        \\  reticle-new/src/a.zig:1:15: std.Io.Dir
        \\
    , 1, &.{.{ .path = "reticle-new/src/a.zig", .text = "pub const D = @import(\"std\").Io.Dir;" }}, &.{});
}

test "an allowance is exact" {
    const files = [_]File{.{ .path = "reticle-font/src/a.zig", .text = "pub const D = @import(\"std\").Io.Dir;" }};
    const once = [_]placement.scan.Allowance{.{ .rule = "files", .path = files[0].path, .count = 1, .reason = "fonts" }};
    try expectProblems("", 0, &files, &once);
    var twice = once;
    twice[0].count = 2;
    try expectProblems(
        \\reticle-font/src/a.zig: files: stale, 1 found and 2 allowed in placement.allow.zon
        \\  reticle-font/src/a.zig:1:15: std.Io.Dir
        \\
    , 1, &files, &twice);
}

test "an unused import is a problem in every file, also in tests" {
    const text = "const std = @import(\"std\");\nconst css = @import(\"css\");\ntest { _ = css; }\n";
    try expectProblems(
        \\reticle-new/src/a.zig:1:7: [unused-import] unused @import binding; delete it: std
        \\reticle-new/src/tests.zig:1:7: [unused-import] unused @import binding; delete it: std
        \\
    , 2, &.{
        .{ .path = "reticle-new/src/a.zig", .text = text },
        .{ .path = "reticle-new/src/tests.zig", .text = text },
    }, &.{});
}

test "the packages in a directory below the root are not files of the repository" {
    const io = std.testing.io;
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var tmp = std.testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    for ([_][]const u8{ "src", "deps/jig", "zig-pkg/jig", ".zig-cache" }) |dir| {
        try tmp.dir.createDirPath(io, dir);
        try tmp.dir.writeFile(io, .{ .sub_path = try std.fmt.allocPrint(a, "{s}/a.zig", .{dir}), .data = "// text" });
    }
    const files = try readFiles(a, io, tmp.dir, try tmp.dir.realPathFileAlloc(io, "deps", a));
    try std.testing.expectEqual(1, files.len);
    try std.testing.expectEqualStrings("src/a.zig", files[0].path);
    try std.testing.expectEqualStrings("// text", files[0].text);
    try std.testing.expectEqual(2, (try readFiles(a, io, tmp.dir, "")).len);
}

/// Resolve literal paths just as the planner does, including escapes and "..".
/// Named modules (including test adapters) are wired by the package build.
fn importsPrivate(file: File) !bool {
    const dir = std.fs.path.dirnamePosix(file.path) orelse "";
    var imports = refs.ReferenceIterator.init(file.text);
    while (try imports.next()) |ref| {
        if (ref.kind != .import) continue;
        if (!std.mem.endsWith(u8, ref.text, ".zig") and !std.mem.endsWith(u8, ref.text, ".zon")) continue;
        var buf: [refs.MAX_PATH_BYTES]u8 = undefined;
        const path = refs.resolvePath(&buf, dir, ref.text) catch return true;
        const slash = std.mem.indexOfScalar(u8, path, '/') orelse continue;
        const package = path[0..slash];
        if (!std.mem.startsWith(u8, package, "reticle-")) continue;
        if (std.mem.startsWith(u8, file.path, path[0 .. slash + 1])) continue;
        const relative = path[slash + 1 ..];
        if (!std.mem.startsWith(u8, relative, "src/") or std.mem.eql(u8, relative, "src/root.zig")) continue;
        return true;
    }
    return false;
}

test "other packages can import exports and named adapters but not private source" {
    const path = "reticle-cli/src/tests.zig";
    try std.testing.expect(try importsPrivate(.{ .path = path, .text = "const x = @import(\"../../reticle-host/src/./test_server.zig\");" }));
    for ([_][:0]const u8{
        "const x = @import(\"../../reticle-host/src/root.zig\");",
        "const x = @import(\"site\");",
        "const x = @import(\"../src/local.zig\");",
        "// @import(\"../../reticle-host/src/secret.zig\")",
    }) |source| try std.testing.expect(!try importsPrivate(.{ .path = path, .text = source }));
}
