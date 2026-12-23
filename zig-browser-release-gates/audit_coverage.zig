//! Fails when a package has a build.zig that no root gate runs, or when its
//! registry entry would skip a check the package offers.
const std = @import("std");
const registry = @import("audit_registry.zig");

const Package = struct {
    name: []const u8,
    build: [:0]const u8,
    manifest: [:0]const u8 = "",
};

const Registry = struct {
    native: []const registry.Gate,
    excluded: []const registry.Exclusion,
};

pub fn main(init: std.process.Init) !void {
    const a = init.arena.allocator();
    var root = try std.Io.Dir.cwd().openDir(init.io, ".", .{ .iterate = true });
    defer root.close(init.io);
    const args = try init.minimal.args.toSlice(a);
    const packages = try findPackages(a, init.io, root, if (args.len > 1) args[1] else null);
    var problems: std.Io.Writer.Allocating = .init(a);
    const count = try check(packages, .{ .native = &registry.native, .excluded = &registry.excluded }, &problems.writer);
    if (count != 0) {
        std.debug.print("{s}{d} problem(s) in zig-browser-release-gates/audit_registry.zig\n", .{ problems.written(), count });
        std.process.exit(1);
    }
    std.debug.print("{d} packages: {d} gated, {d} excluded\n", .{ packages.len, registry.native.len, registry.excluded.len });
}

/// Every directory below `root` with a build.zig, at any depth and whatever its
/// name. Leaves out `vendor` and everything `isSkipped` names. A link counts as a
/// package but is not searched, because it could lead back to its own parent.
fn findPackages(a: std.mem.Allocator, io: std.Io, root: std.Io.Dir, vendor: ?[]const u8) ![]const Package {
    const vendored = if (vendor) |path| try relativeToRoot(a, io, root, path) else null;
    var packages: std.ArrayList(Package) = .empty;
    var pending: std.ArrayList([]const u8) = .empty;
    try pending.append(a, "");
    while (pending.pop()) |parent| {
        var dir = try root.openDir(io, if (parent.len == 0) "." else parent, .{ .iterate = true });
        defer dir.close(io);
        var entries = dir.iterate();
        while (try entries.next(io)) |entry| {
            if (entry.kind != .directory and entry.kind != .sym_link) continue;
            if (isSkipped(entry.name)) continue;
            const path = if (parent.len == 0) try a.dupe(u8, entry.name) else try std.fmt.allocPrint(a, "{s}/{s}", .{ parent, entry.name });
            if (vendored != null and std.mem.eql(u8, path, vendored.?)) continue;
            if (entry.kind == .directory) try pending.append(a, path);
            try packages.append(a, .{
                .name = path,
                .build = try readOptional(a, io, root, path, "build.zig") orelse continue,
                .manifest = try readOptional(a, io, root, path, "build.zig.zon") orelse "",
            });
        }
    }
    std.mem.sort(Package, packages.items, {}, struct {
        fn less(_: void, left: Package, right: Package) bool {
            return std.mem.lessThan(u8, left.name, right.name);
        }
    }.less);
    return packages.items;
}

/// The path as `findPackages` spells it, or null if it is missing or not below `root`.
fn relativeToRoot(a: std.mem.Allocator, io: std.Io, root: std.Io.Dir, path: []const u8) !?[]const u8 {
    const target = root.realPathFileAlloc(io, path, a) catch |err| switch (err) {
        error.FileNotFound => return null,
        else => return err,
    };
    const base = try root.realPathFileAlloc(io, ".", a);
    if (!std.mem.startsWith(u8, target, base) or target.len == base.len or target[base.len] != std.fs.path.sep) return null;
    const relative = target[base.len + 1 ..];
    std.mem.replaceScalar(u8, relative, std.fs.path.sep, '/');
    return relative;
}

/// Caches, build output and fetched dependencies, by the names Zig and npm use.
fn isSkipped(name: []const u8) bool {
    if (name[0] == '.') return true;
    for ([_][]const u8{ "zig-cache", "zig-out", "zig-pkg", "node_modules" }) |skipped| {
        if (std.mem.eql(u8, name, skipped)) return true;
    }
    return false;
}

fn readOptional(a: std.mem.Allocator, io: std.Io, root: std.Io.Dir, package: []const u8, file: []const u8) !?[:0]const u8 {
    const path = try std.fs.path.join(a, &.{ package, file });
    const raw = root.readFileAlloc(io, path, a, .limited(4 * 1024 * 1024)) catch |err| switch (err) {
        error.FileNotFound, error.NotDir => return null,
        else => return err,
    };
    return try a.dupeSentinel(u8, raw, 0);
}

/// Writes one line per problem and returns how many there were.
fn check(packages: []const Package, reg: Registry, out: *std.Io.Writer) !usize {
    var count: usize = 0;
    for (packages) |package| {
        const gate = findGate(reg.native, package.name);
        const excluded = isExcluded(reg.excluded, package.name);
        if (gate == null and !excluded) {
            try out.print("{s}: has a build.zig but is in neither `native` nor `excluded`\n", .{package.name});
            count += 1;
        }
        if (gate != null and excluded) {
            try out.print("{s}: is in both `native` and `excluded`\n", .{package.name});
            count += 1;
        }
        const entry = gate orelse continue;
        if (!runsTests(entry)) {
            try out.print("{s}: its gate runs no `test` or `test-*` step\n", .{package.name});
            count += 1;
        }
        // An `audit` gate names the other checks too: its build.zig could stop
        // running one of them, and nothing here would show it.
        for ([_][]const u8{ "audit", "test", "fmt-check", "freestanding" }) |step| {
            if (!namesStep(package.build, step) or runsStep(entry, step)) continue;
            try out.print("{s}: has a `{s}` step that its gate does not run\n", .{ package.name, step });
            count += 1;
        }
        if (entry.vendored != fetches(package.manifest)) {
            try out.print("{s}: `vendored` is {} but build.zig.zon says otherwise\n", .{ package.name, entry.vendored });
            count += 1;
        }
    }
    for (reg.native, 0..) |entry, index| {
        if (!isPresent(packages, entry.package)) {
            try out.print("{s}: is in `native` but has no build.zig\n", .{entry.package});
            count += 1;
        }
        const lane = entry.lane orelse {
            try out.print("{s}: has no lane\n", .{entry.package});
            count += 1;
            continue;
        };
        for (reg.native[0..index]) |earlier| {
            if (std.mem.eql(u8, earlier.package, entry.package)) {
                try out.print("{s}: is in `native` twice\n", .{entry.package});
                count += 1;
            }
            if (earlier.lane != null and std.mem.eql(u8, earlier.lane.?, lane)) {
                try out.print("{s}: shares lane `{s}` with {s}\n", .{ entry.package, lane, earlier.package });
                count += 1;
            }
        }
    }
    for (reg.excluded) |entry| {
        if (!isPresent(packages, entry.package)) {
            try out.print("{s}: is in `excluded` but has no build.zig\n", .{entry.package});
            count += 1;
        }
        if (entry.reason.len == 0) {
            try out.print("{s}: is excluded without a reason\n", .{entry.package});
            count += 1;
        }
    }
    return count;
}

fn findGate(gates: []const registry.Gate, package: []const u8) ?registry.Gate {
    for (gates) |gate| if (std.mem.eql(u8, gate.package, package)) return gate;
    return null;
}

fn isExcluded(exclusions: []const registry.Exclusion, package: []const u8) bool {
    for (exclusions) |entry| if (std.mem.eql(u8, entry.package, package)) return true;
    return false;
}

fn isPresent(packages: []const Package, name: []const u8) bool {
    for (packages) |package| if (std.mem.eql(u8, package.name, name)) return true;
    return false;
}

fn runsStep(entry: registry.Gate, step: []const u8) bool {
    if (std.mem.eql(u8, entry.target, step)) return true;
    for (entry.also) |other| if (std.mem.eql(u8, other, step)) return true;
    return false;
}

/// Formatting and compile checks alone do not gate a package. An `audit` step does
/// not count: its build.zig could stop running the tests, and nothing would show it.
fn runsTests(entry: registry.Gate) bool {
    if (isTestStep(entry.target)) return true;
    for (entry.also) |step| if (isTestStep(step)) return true;
    return false;
}

fn isTestStep(step: []const u8) bool {
    return std.mem.eql(u8, step, "test") or std.mem.startsWith(u8, step, "test-");
}

/// Whether a build.zig has `name` as a whole string literal. A step can take its
/// name from a constant or a table, so this does not look for the `step` call.
fn namesStep(source: [:0]const u8, name: []const u8) bool {
    var tokens = std.zig.Tokenizer.init(source);
    while (true) {
        const token = tokens.next();
        if (token.tag == .eof) return false;
        if (token.tag != .string_literal) continue;
        if (std.mem.eql(u8, source[token.loc.start + 1 .. token.loc.end - 1], name)) return true;
    }
}

/// Whether a build.zig.zon has a dependency with a `.url`.
fn fetches(manifest: [:0]const u8) bool {
    var tokens = std.zig.Tokenizer.init(manifest);
    while (true) {
        const token = tokens.next();
        if (token.tag == .eof) return false;
        if (token.tag == .identifier and std.mem.eql(u8, manifest[token.loc.start..token.loc.end], "url")) return true;
    }
}

fn expectProblems(expected: []const u8, packages: []const Package, reg: Registry) !void {
    var out: std.Io.Writer.Allocating = .init(std.testing.allocator);
    defer out.deinit();
    const count = try check(packages, reg, &out.writer);
    try std.testing.expectEqualStrings(expected, out.written());
    try std.testing.expectEqual(std.mem.count(u8, expected, "\n"), count);
}

const plain_build = "b.step(\"test\", \"\");";
const full_build = "b.step(\"test\", \"\"); b.step(\"fmt-check\", \"\"); b.step( \"freestanding\", \"\");";

test "an unregistered package is a problem until it is gated or excluded" {
    const packages = [_]Package{.{ .name = "zig-browser-new", .build = plain_build }};
    try expectProblems("zig-browser-new: has a build.zig but is in neither `native` nor `excluded`\n", &packages, .{ .native = &.{}, .excluded = &.{} });
    const gate: registry.Gate = .{ .package = "zig-browser-new", .target = "test", .lane = "new" };
    const exclusion: registry.Exclusion = .{ .package = "zig-browser-new", .reason = "needs a corpus" };
    try expectProblems("", &packages, .{ .native = &.{gate}, .excluded = &.{} });
    try expectProblems("", &packages, .{ .native = &.{}, .excluded = &.{exclusion} });
    try expectProblems("zig-browser-new: is in both `native` and `excluded`\n", &packages, .{ .native = &.{gate}, .excluded = &.{exclusion} });
}

test "a gate must run every check the package offers" {
    const packages = [_]Package{
        .{ .name = "zig-browser-a", .build = full_build },
        .{ .name = "zig-browser-b", .build = "b.step(\"audit\", \"\"); b.step(\"test\", \"\");" },
        .{ .name = "zig-browser-c", .build = "b.step(\"audit\", \"\"); b.step(\"test-unit\", \"\"); const name = \"freestanding\"; b.step(name, \"\");" },
    };
    const lazy = [_]registry.Gate{
        .{ .package = "zig-browser-a", .target = "test", .lane = "a", .also = &.{"fmt-check"} },
        .{ .package = "zig-browser-b", .target = "test", .lane = "b" },
        .{ .package = "zig-browser-c", .target = "audit", .lane = "c", .also = &.{"test-unit"} },
    };
    try expectProblems(
        \\zig-browser-a: has a `freestanding` step that its gate does not run
        \\zig-browser-b: has a `audit` step that its gate does not run
        \\zig-browser-c: has a `freestanding` step that its gate does not run
        \\
    , &packages, .{ .native = &lazy, .excluded = &.{} });
    const complete = [_]registry.Gate{
        .{ .package = "zig-browser-a", .target = "test", .lane = "a", .also = &.{ "fmt-check", "freestanding" } },
        .{ .package = "zig-browser-b", .target = "audit", .lane = "b", .also = &.{"test"} },
        .{ .package = "zig-browser-c", .target = "audit", .lane = "c", .also = &.{ "test-unit", "freestanding" } },
    };
    try expectProblems("", &packages, .{ .native = &complete, .excluded = &.{} });
}

test "a gate must run tests" {
    const packages = [_]Package{
        .{ .name = "zig-browser-a", .build = full_build },
        .{ .name = "zig-browser-b", .build = "b.step(\"audit\", \"\"); b.step(\"test\", \"\");" },
        .{ .name = "zig-browser-c", .build = "b.step(\"prove\", \"\");" },
        .{ .name = "zig-browser-d", .build = "b.step(\"test-ledger\", \"\");" },
    };
    const gates = [_]registry.Gate{
        .{ .package = "zig-browser-a", .target = "fmt-check", .lane = "a", .also = &.{"freestanding"} },
        .{ .package = "zig-browser-b", .target = "audit", .lane = "b" },
        .{ .package = "zig-browser-c", .target = "prove", .lane = "c" },
        .{ .package = "zig-browser-d", .target = "install", .lane = "d", .also = &.{"test-ledger"} },
    };
    try expectProblems(
        \\zig-browser-a: its gate runs no `test` or `test-*` step
        \\zig-browser-a: has a `test` step that its gate does not run
        \\zig-browser-b: its gate runs no `test` or `test-*` step
        \\zig-browser-b: has a `test` step that its gate does not run
        \\zig-browser-c: its gate runs no `test` or `test-*` step
        \\
    , &packages, .{ .native = &gates, .excluded = &.{} });
}

test "vendored must match the manifest" {
    const packages = [_]Package{
        .{ .name = "zig-browser-a", .build = plain_build, .manifest = ".{ .dependencies = .{ .x = .{ .url = \"\" } } }" },
        .{ .name = "zig-browser-b", .build = plain_build, .manifest = ".{ .dependencies = .{}, .paths = .{\"url\"} } // url" },
    };
    const wrong = [_]registry.Gate{
        .{ .package = "zig-browser-a", .target = "test", .lane = "a" },
        .{ .package = "zig-browser-b", .target = "test", .lane = "b", .vendored = true },
    };
    try expectProblems(
        \\zig-browser-a: `vendored` is false but build.zig.zon says otherwise
        \\zig-browser-b: `vendored` is true but build.zig.zon says otherwise
        \\
    , &packages, .{ .native = &wrong, .excluded = &.{} });
}

test "stale, repeated and incomplete entries are problems" {
    const packages = [_]Package{
        .{ .name = "zig-browser-a", .build = plain_build },
        .{ .name = "zig-browser-c", .build = plain_build },
    };
    const gates = [_]registry.Gate{
        .{ .package = "zig-browser-a", .target = "test", .lane = "a" },
        .{ .package = "zig-browser-a", .target = "test", .lane = "a2" },
        .{ .package = "zig-browser-gone", .target = "test", .lane = "a" },
        .{ .package = "zig-browser-c", .target = "test" },
    };
    const exclusions = [_]registry.Exclusion{.{ .package = "zig-browser-old", .reason = "" }};
    try expectProblems(
        \\zig-browser-a: is in `native` twice
        \\zig-browser-gone: is in `native` but has no build.zig
        \\zig-browser-gone: shares lane `a` with zig-browser-a
        \\zig-browser-c: has no lane
        \\zig-browser-old: is in `excluded` but has no build.zig
        \\zig-browser-old: is excluded without a reason
        \\
    , &packages, .{ .native = &gates, .excluded = &exclusions });
}

test "step names are found in code, not in comments or longer strings" {
    try std.testing.expect(namesStep("b.step( \"audit\", \"\")", "audit"));
    try std.testing.expect(namesStep("const names = .{\"audit\"};", "audit"));
    try std.testing.expect(!namesStep("// b.step(\"audit\", \"\")", "audit"));
    try std.testing.expect(!namesStep("b.step(\"audit-map\", \"Run the audit\");", "audit"));
}

test "every directory with a build.zig is a package, at any depth" {
    const io = std.testing.io;
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var tmp = std.testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    for ([_][]const u8{
        "",
        "zig-renderer/",
        "zig-renderer/tools/deep/",
        "reports/standards/",
        "deps/burin/",
        "other/deps/burin/",
        ".zig-cache/o/",
        "zig-renderer/.zig-cache/o/",
        "zig-renderer/zig-pkg/dep/",
        "zig-renderer/zig-out/copy/",
        "zig-renderer/node_modules/dep/",
        "zig-cache/o/",
    }) |dir| {
        try tmp.dir.createDirPath(io, if (dir.len == 0) "." else dir);
        try tmp.dir.writeFile(io, .{ .sub_path = try std.fmt.allocPrint(arena.allocator(), "{s}build.zig", .{dir}), .data = plain_build });
    }
    try tmp.dir.writeFile(io, .{ .sub_path = "reports/readme.md", .data = plain_build });
    try tmp.dir.symLink(io, "../zig-renderer", "reports/link", .{ .is_directory = true });
    try tmp.dir.symLink(io, "readme.md", "reports/file-link", .{});

    const absolute = try tmp.dir.realPathFileAlloc(io, "deps", arena.allocator());
    for ([_][]const u8{ "deps", "./deps/", absolute }) |vendor| {
        const packages = try findPackages(arena.allocator(), io, tmp.dir, vendor);
        try expectNames(&.{ "other/deps/burin", "reports/link", "reports/standards", "zig-renderer", "zig-renderer/tools/deep" }, packages);
        try std.testing.expectEqualStrings(plain_build, packages[0].build);
    }
    for ([_]?[]const u8{ null, ".", "missing", "/" }) |vendor| {
        const packages = try findPackages(arena.allocator(), io, tmp.dir, vendor);
        try expectNames(&.{ "deps/burin", "other/deps/burin", "reports/link", "reports/standards", "zig-renderer", "zig-renderer/tools/deep" }, packages);
    }
}

fn expectNames(expected: []const []const u8, packages: []const Package) !void {
    try std.testing.expectEqual(expected.len, packages.len);
    for (expected, packages) |name, package| try std.testing.expectEqualStrings(name, package.name);
}
