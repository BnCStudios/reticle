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
    const packages = try findPackages(a, init.io, root);
    var problems: std.Io.Writer.Allocating = .init(a);
    const count = try check(packages, .{ .native = &registry.native, .excluded = &registry.excluded }, &problems.writer);
    if (count != 0) {
        std.debug.print("{s}{d} problem(s) in zig-browser-release-gates/audit_registry.zig\n", .{ problems.written(), count });
        std.process.exit(1);
    }
    std.debug.print("{d} packages: {d} gated, {d} excluded\n", .{ packages.len, registry.native.len, registry.excluded.len });
}

/// Every directory in `root` with a build.zig, whatever its name. Dot
/// directories hold caches and tools.
fn findPackages(a: std.mem.Allocator, io: std.Io, root: std.Io.Dir) ![]const Package {
    var packages: std.ArrayList(Package) = .empty;
    var entries = root.iterate();
    while (try entries.next(io)) |entry| {
        if (entry.kind == .file or entry.name[0] == '.') continue;
        const name = try a.dupe(u8, entry.name);
        try packages.append(a, .{
            .name = name,
            .build = try readOptional(a, io, root, name, "build.zig") orelse continue,
            .manifest = try readOptional(a, io, root, name, "build.zig.zon") orelse "",
        });
    }
    std.mem.sort(Package, packages.items, {}, struct {
        fn less(_: void, left: Package, right: Package) bool {
            return std.mem.lessThan(u8, left.name, right.name);
        }
    }.less);
    return packages.items;
}

fn readOptional(a: std.mem.Allocator, io: std.Io, root: std.Io.Dir, package: []const u8, file: []const u8) !?[:0]const u8 {
    const path = try std.fs.path.join(a, &.{ package, file });
    const raw = root.readFileAlloc(io, path, a, .limited(4 * 1024 * 1024)) catch |err| switch (err) {
        error.FileNotFound => return null,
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
        // An `audit` gate names the other checks too: its build.zig could stop
        // running one of them, and nothing here would show it.
        for ([_][]const u8{ "audit", "fmt-check", "freestanding" }) |step| {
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
        .{ .name = "zig-browser-c", .build = "b.step(\"audit\", \"\"); const name = \"freestanding\"; b.step(name, \"\");" },
    };
    const lazy = [_]registry.Gate{
        .{ .package = "zig-browser-a", .target = "test", .lane = "a", .also = &.{"fmt-check"} },
        .{ .package = "zig-browser-b", .target = "test", .lane = "b" },
        .{ .package = "zig-browser-c", .target = "audit", .lane = "c" },
    };
    try expectProblems(
        \\zig-browser-a: has a `freestanding` step that its gate does not run
        \\zig-browser-b: has a `audit` step that its gate does not run
        \\zig-browser-c: has a `freestanding` step that its gate does not run
        \\
    , &packages, .{ .native = &lazy, .excluded = &.{} });
    const complete = [_]registry.Gate{
        .{ .package = "zig-browser-a", .target = "test", .lane = "a", .also = &.{ "fmt-check", "freestanding" } },
        .{ .package = "zig-browser-b", .target = "audit", .lane = "b" },
        .{ .package = "zig-browser-c", .target = "audit", .lane = "c", .also = &.{"freestanding"} },
    };
    try expectProblems("", &packages, .{ .native = &complete, .excluded = &.{} });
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

test "every root directory with a build.zig is a package, whatever its name" {
    const io = std.testing.io;
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var tmp = std.testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    for ([_][]const u8{ "zig-renderer", "docs", ".zig-cache" }) |name| try tmp.dir.createDir(io, name, .default_dir);
    for ([_][]const u8{ "build.zig", "zig-renderer/build.zig", "docs/readme.md", ".zig-cache/build.zig" }) |path| {
        try tmp.dir.writeFile(io, .{ .sub_path = path, .data = plain_build });
    }
    const packages = try findPackages(arena.allocator(), io, tmp.dir);
    try std.testing.expectEqual(1, packages.len);
    try std.testing.expectEqualStrings("zig-renderer", packages[0].name);
    try std.testing.expectEqualStrings(plain_build, packages[0].build);
}
