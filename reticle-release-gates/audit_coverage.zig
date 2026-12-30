//! Fails when a package has a build.zig that no root gate runs, when its
//! registry entry would skip a check the package offers, when two packages pin
//! different commits of one repository, or when a package builds on others than
//! the table in the README says.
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
    const ci = try root.readFileAlloc(init.io, ".github/workflows/ci.yml", a, .limited(1 << 20));
    const release = try root.readFileAlloc(init.io, ".github/workflows/release.yml", a, .limited(1 << 20));
    if (!allocatorCoversRelease(ci, release)) std.process.fatal("allocator tests must cover ReleaseSafe as packaged and ReleaseFast", .{});
    const count = try checkFiles(a, init.io, root, &problems.writer) + try check(packages, .{ .native = &registry.native, .excluded = &registry.excluded }, &problems.writer) +
        try checkPins(a, packages, &problems.writer) +
        try checkTable(a, packages, try root.readFileAlloc(init.io, "README.md", a, .limited(1024 * 1024)), &problems.writer);
    if (count != 0) {
        std.debug.print("{s}{d} problem(s); the gates are in reticle-release-gates/audit_registry.zig, the pins in each build.zig.zon, the table in README.md\n", .{ problems.written(), count });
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
        for ([_][]const u8{ "audit", "fmt-check", "freestanding" }) |step| {
            if (!hasStep(package.build, step) or runsStep(entry, step)) continue;
            try out.print("{s}: has a `{s}` step that its gate does not run\n", .{ package.name, step });
            count += 1;
        }
        if (entry.vendored != fetches(packages, package, packages.len)) {
            try out.print("{s}: `vendored` is {} but build.zig.zon, or that of a dependency, says otherwise\n", .{ package.name, entry.vendored });
            count += 1;
        }
    }
    for (reg.native, 0..) |entry, index| {
        if (!isPresent(packages, entry.package)) {
            try out.print("{s}: is in `native` but has no build.zig\n", .{entry.package});
            count += 1;
        }
        for (reg.native[0..index]) |earlier| {
            if (std.mem.eql(u8, earlier.package, entry.package)) {
                try out.print("{s}: is in `native` twice\n", .{entry.package});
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
    for (entry.also) |other| if (std.mem.eql(u8, other, step)) return true;
    return false;
}

/// `reticle-build` adds some steps for a package that calls its functions.
fn hasStep(source: [:0]const u8, step: []const u8) bool {
    if (names(source, .string_literal, step)) return true;
    const format = std.mem.eql(u8, step, "fmt-check");
    if (format and names(source, .identifier, "formatCheck")) return true;
    if (!format and !(std.mem.eql(u8, step, "freestanding") and !declinesFreestanding(source))) return false;
    return names(source, .identifier, "library");
}

/// Whether a build.zig says `.freestanding = null`, with which `library` makes no such step.
fn declinesFreestanding(source: [:0]const u8) bool {
    var tokens = std.zig.Tokenizer.init(source);
    var matched: usize = 0;
    const wanted = [_][]const u8{ ".", "freestanding", "=", "null" };
    while (true) {
        const token = tokens.next();
        if (token.tag == .eof) return false;
        const text = source[token.loc.start..token.loc.end];
        if (!std.mem.eql(u8, text, wanted[matched])) matched = 0;
        if (std.mem.eql(u8, text, wanted[matched])) matched += 1;
        if (matched == wanted.len) return true;
    }
}

/// Whether a build.zig has `name` as a whole string literal or identifier. A step
/// can take its name from a constant or a table, so this does not look for the
/// `step` call.
fn names(source: [:0]const u8, tag: std.zig.Token.Tag, name: []const u8) bool {
    var tokens = std.zig.Tokenizer.init(source);
    while (true) {
        const token = tokens.next();
        if (token.tag == .eof) return false;
        if (token.tag != tag) continue;
        const text = source[token.loc.start..token.loc.end];
        if (std.mem.eql(u8, if (tag == .string_literal) text[1 .. text.len - 1] else text, name)) return true;
    }
}

/// Whether building the package needs the vendor directory: it or a package of
/// this repository that it depends on has a pinned dependency. `depth` ends a
/// cycle, which Zig itself refuses.
fn fetches(packages: []const Package, package: Package, depth: usize) bool {
    var tokens = std.zig.Tokenizer.init(package.manifest);
    while (true) {
        const token = tokens.next();
        const text = package.manifest[token.loc.start..token.loc.end];
        switch (token.tag) {
            .eof => return false,
            .identifier => if (std.mem.eql(u8, text, "url")) return true,
            .string_literal => {
                var name = std.mem.cutPrefix(u8, text[1 .. text.len - 1], "../") orelse continue;
                while (std.mem.cutPrefix(u8, name, "../")) |rest| name = rest;
                if (depth == 0) continue;
                for (packages) |other| {
                    if (std.mem.eql(u8, other.name, name) and fetches(packages, other, depth - 1)) return true;
                }
            },
            else => {},
        }
    }
}

/// Holds each package in the table of the README to exactly what the table says
/// that it builds on. The other packages are programs for evidence and for the
/// gates: they may use any package, and none of those in the table may use them.
/// Writes one line per problem and returns how many there were.
fn checkTable(a: std.mem.Allocator, packages: []const Package, readme: []const u8, out: *std.Io.Writer) !usize {
    var count: usize = 0;
    var rows: usize = 0;
    for (packages) |package| {
        const quoted = try std.fmt.allocPrint(a, "`{s}`", .{package.name});
        if (std.mem.find(u8, readme, quoted) != null) continue;
        try out.print("{s}: is not in README.md\n", .{package.name});
        count += 1;
    }
    var lines = std.mem.splitScalar(u8, readme, '\n');
    while (lines.next()) |line| {
        if (!std.mem.startsWith(u8, line, "| `" ++ registry.prefix)) continue;
        rows += 1;
        var cells = std.mem.splitScalar(u8, line[1..], '|');
        const name = std.mem.trim(u8, cells.first(), " `");
        _ = cells.next();
        const listed = cells.next() orelse "";
        const package = for (packages) |package| {
            if (std.mem.eql(u8, package.name, name)) break package;
        } else {
            try out.print("{s}: is in the table of README.md but has no build.zig\n", .{name});
            count += 1;
            continue;
        };
        const used = pathDependencies(a, package.manifest) catch |err| switch (err) {
            // `checkPins` reports it.
            error.ParseZon => continue,
            else => return err,
        };
        var wanted: std.ArrayList([]const u8) = .empty;
        var parts = std.mem.tokenizeAny(u8, listed, ", \r");
        while (parts.next()) |part| try wanted.append(a, try std.mem.concat(a, u8, &.{ registry.prefix, part }));
        for (used) |other| if (!contains(wanted.items, other)) {
            try out.print("{s}: build.zig.zon names {s}, but the table in README.md does not\n", .{ name, other });
            count += 1;
        };
        for (wanted.items) |other| if (!contains(used, other)) {
            try out.print("{s}: the table in README.md names {s}, but build.zig.zon does not\n", .{ name, other });
            count += 1;
        };
    }
    if (rows == 0) {
        try out.writeAll("README.md: has no table of packages\n");
        count += 1;
    }
    return count;
}

fn contains(list: []const []const u8, name: []const u8) bool {
    for (list) |other| if (std.mem.eql(u8, other, name)) return true;
    return false;
}

/// The directories of this repository that a manifest depends on, without
/// `reticle-build`, which every package uses for its build.zig.
fn pathDependencies(a: std.mem.Allocator, manifest: [:0]const u8) ![]const []const u8 {
    var found: std.ArrayList([]const u8) = .empty;
    for (try dependenciesOf(a, manifest)) |dependency| {
        const path = dependency.path orelse continue;
        const name = std.mem.cutPrefix(u8, path, "../") orelse path;
        if (!std.mem.eql(u8, name, registry.prefix ++ "build")) try found.append(a, name);
    }
    return found.items;
}

const Pin = struct {
    package: []const u8,
    repository: []const u8,
    commit: []const u8,
};

/// Writes one line for each package that pins a repository at another commit than
/// the first package that pins it, and returns how many lines there were.
fn checkPins(a: std.mem.Allocator, packages: []const Package, out: *std.Io.Writer) !usize {
    var count: usize = 0;
    var pins: std.ArrayList(Pin) = .empty;
    for (packages) |package| {
        if (package.manifest.len == 0) continue;
        const first = pins.items.len;
        appendPins(a, package, &pins) catch |err| switch (err) {
            error.ParseZon => {
                try out.print("{s}: cannot read the dependencies in its build.zig.zon\n", .{package.name});
                count += 1;
            },
            else => return err,
        };
        for (pins.items[first..], first..) |pin, index| {
            const earlier = for (pins.items[0..index]) |other| {
                if (std.ascii.eqlIgnoreCase(other.repository, pin.repository)) break other;
            } else continue;
            if (std.mem.eql(u8, earlier.commit, pin.commit)) continue;
            try out.print("{s}: pins {s} at {s}, but {s} pins it at {s}\n", .{ pin.package, pin.repository, pin.commit, earlier.package, earlier.commit });
            count += 1;
        }
    }
    return count;
}

fn appendPins(a: std.mem.Allocator, package: Package, pins: *std.ArrayList(Pin)) !void {
    for (try dependenciesOf(a, package.manifest)) |dependency| {
        try pins.append(a, try pinOf(a, package.name, dependency.url orelse continue));
    }
}

const dependenciesOf = registry.dependenciesOf;

/// Splits `git+URL#COMMIT`, a forge's `URL/archive/COMMIT.tar.gz` or GitHub's
/// `codeload.github.com/OWNER/NAME/tar.gz/COMMIT`. Any other URL is a repository
/// of its own, so only the same URL can clash with it.
fn pinOf(a: std.mem.Allocator, package: []const u8, url: []const u8) !Pin {
    const hash = std.mem.findScalar(u8, url, '#') orelse url.len;
    const query = std.mem.findScalar(u8, url[0..hash], '?') orelse hash;
    var repository = url[0..query];
    var commit: []const u8 = if (hash < url.len) url[hash + 1 ..] else "no commit";
    const codeload = "https://codeload.github.com/";
    if (hash < url.len) {
        // The commit is known.
    } else if (std.ascii.startsWithIgnoreCase(repository, codeload)) {
        var parts = std.mem.splitScalar(u8, repository[codeload.len..], '/');
        const owner = parts.first();
        const name = parts.next() orelse "";
        // The archive format comes before the commit.
        if (parts.next() != null and parts.rest().len > 0) {
            commit = parts.rest();
            repository = try std.fmt.allocPrint(a, "https://github.com/{s}/{s}", .{ owner, name });
        }
    } else if (std.mem.findPos(u8, repository, nameEnd(repository), "/archive/")) |archive| {
        commit = repository[archive + "/archive/".len ..];
        repository = repository[0..archive];
        for ([_][]const u8{ ".tar.gz", ".tar.xz", ".tar.zst", ".tgz", ".zip" }) |extension| commit = std.mem.cutSuffix(u8, commit, extension) orelse commit;
    }
    repository = std.mem.cutPrefix(u8, repository, "git+") orelse repository;
    repository = std.mem.trimEnd(u8, repository, "/");
    repository = std.mem.cutSuffix(u8, repository, ".git") orelse repository;
    return .{ .package = package, .repository = repository, .commit = commit };
}

/// Where `https://HOST/OWNER/NAME` ends in `url`. What follows can contain any word.
fn nameEnd(url: []const u8) usize {
    var end = if (std.mem.find(u8, url, "://")) |scheme| scheme + "://".len else 0;
    for (0..3) |i| end = std.mem.findScalarPos(u8, url, end + @intFromBool(i > 0), '/') orelse return url.len;
    return end;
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
    const packages = [_]Package{.{ .name = "reticle-new", .build = plain_build }};
    try expectProblems("reticle-new: has a build.zig but is in neither `native` nor `excluded`\n", &packages, .{ .native = &.{}, .excluded = &.{} });
    const gate: registry.Gate = .{ .package = "reticle-new" };
    const exclusion: registry.Exclusion = .{ .package = "reticle-new", .reason = "needs a corpus" };
    try expectProblems("", &packages, .{ .native = &.{gate}, .excluded = &.{} });
    try expectProblems("", &packages, .{ .native = &.{}, .excluded = &.{exclusion} });
    try expectProblems("reticle-new: is in both `native` and `excluded`\n", &packages, .{ .native = &.{gate}, .excluded = &.{exclusion} });
}

test "a gate must run every check the package offers" {
    const packages = [_]Package{
        .{ .name = "reticle-a", .build = full_build },
        .{ .name = "reticle-b", .build = "b.step(\"audit\", \"\"); b.step(\"test\", \"\");" },
        .{ .name = "reticle-c", .build = "const name = \"freestanding\"; b.step(name, \"\");" },
        .{ .name = "reticle-d", .build = "@import(\"browser_build\").library(b, .{ .name = \"d\" });" },
        .{ .name = "reticle-e", .build = "package.formatCheck(b, &.{\"src\"});" },
        .{ .name = "reticle-f", .build = "package.library(b, .{ .name = \"f\", .freestanding = null });" },
        .{ .name = "reticle-g", .build = "package.library(b, .{ .freestanding = \"null\", .tests = null }); // .freestanding = null" },
    };
    const lazy = [_]registry.Gate{
        .{ .package = "reticle-a", .also = &.{"fmt-check"} },
        .{ .package = "reticle-b", .also = &.{} },
        .{ .package = "reticle-c", .also = &.{} },
        .{ .package = "reticle-d", .also = &.{} },
        .{ .package = "reticle-e", .also = &.{} },
        .{ .package = "reticle-f", .also = &.{} },
        .{ .package = "reticle-g", .also = &.{"fmt-check"} },
    };
    try expectProblems(
        \\reticle-a: has a `freestanding` step that its gate does not run
        \\reticle-b: has a `audit` step that its gate does not run
        \\reticle-c: has a `freestanding` step that its gate does not run
        \\reticle-d: has a `fmt-check` step that its gate does not run
        \\reticle-d: has a `freestanding` step that its gate does not run
        \\reticle-e: has a `fmt-check` step that its gate does not run
        \\reticle-f: has a `fmt-check` step that its gate does not run
        \\reticle-g: has a `freestanding` step that its gate does not run
        \\
    , &packages, .{ .native = &lazy, .excluded = &.{} });
    const complete = [_]registry.Gate{
        .{ .package = "reticle-a" },
        .{ .package = "reticle-b", .also = &.{"audit"} },
        .{ .package = "reticle-c", .also = &.{"freestanding"} },
        .{ .package = "reticle-d" },
        .{ .package = "reticle-e", .also = &.{"fmt-check"} },
        .{ .package = "reticle-f", .also = &.{"fmt-check"} },
        .{ .package = "reticle-g" },
    };
    try expectProblems("", &packages, .{ .native = &complete, .excluded = &.{} });
}

test "vendored must match the manifest" {
    const packages = [_]Package{
        .{ .name = "reticle-a", .build = plain_build, .manifest = ".{ .dependencies = .{ .x = .{ .url = \"\" } } }" },
        .{ .name = "reticle-b", .build = plain_build, .manifest = ".{ .dependencies = .{}, .paths = .{\"url\"} } // url" },
        .{ .name = "reticle-c", .build = plain_build, .manifest = manifestWith(".b = .{ .path = \"../reticle-b\" }, .d = .{ .path = \"../reticle-d\" }") },
        .{ .name = "reticle-d", .build = plain_build, .manifest = manifestWith(".a = .{ .path = \"../reticle-a\" }") },
        .{ .name = "reticle-e", .build = plain_build, .manifest = manifestWith(".b = .{ .path = \"../reticle-b\" }, .e = .{ .path = \"../reticle-e\" }") },
    };
    const wrong = [_]registry.Gate{
        .{ .package = "reticle-a" },
        .{ .package = "reticle-b", .vendored = true },
        .{ .package = "reticle-c" },
        .{ .package = "reticle-d", .vendored = true },
        .{ .package = "reticle-e" },
    };
    try expectProblems(
        \\reticle-a: `vendored` is false but build.zig.zon, or that of a dependency, says otherwise
        \\reticle-b: `vendored` is true but build.zig.zon, or that of a dependency, says otherwise
        \\reticle-c: `vendored` is false but build.zig.zon, or that of a dependency, says otherwise
        \\
    , &packages, .{ .native = &wrong, .excluded = &.{} });
}

fn expectPinProblems(expected: []const u8, packages: []const Package) !void {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var out: std.Io.Writer.Allocating = .init(arena.allocator());
    const count = try checkPins(arena.allocator(), packages, &out.writer);
    try std.testing.expectEqualStrings(expected, out.written());
    try std.testing.expectEqual(std.mem.count(u8, expected, "\n"), count);
}

fn manifestWith(comptime dependencies: []const u8) [:0]const u8 {
    return ".{ .name = .a, .version = \"0.1.0\", .dependencies = .{" ++ dependencies ++ "}, .paths = .{\"src\"} }";
}

test "two packages must not pin different commits of one repository" {
    const old = manifestWith(".burin = .{ .url = \"git+https://example.org/x/burin#aaa\", .hash = \"h\" }, .near = .{ .path = \"../near\" }");
    const new = manifestWith(".@\"re-named\" = .{ .hash = \"h\", .url = \"git+https://example.org/x/burin#bbb\", .lazy = true }");
    const other = manifestWith(".burin = .{ .url = \"git+https://example.org/y/burin#ccc\" }, .sluice = .{ .url = \"git+https://example.org/x/sluice#ddd\" }");
    try expectPinProblems("", &.{
        .{ .name = "a", .build = plain_build, .manifest = old },
        .{ .name = "b", .build = plain_build, .manifest = old },
        .{ .name = "c", .build = plain_build, .manifest = other },
        .{ .name = "d", .build = plain_build, .manifest = manifestWith("") },
        .{ .name = "e", .build = plain_build, .manifest = ".{ .name = .e }" },
        .{ .name = "f", .build = plain_build },
    });
    try expectPinProblems(
        \\c: pins https://example.org/x/burin at bbb, but a pins it at aaa
        \\d: pins https://example.org/x/burin at bbb, but a pins it at aaa
        \\
    , &.{
        .{ .name = "a", .build = plain_build, .manifest = old },
        .{ .name = "b", .build = plain_build, .manifest = other },
        .{ .name = "c", .build = plain_build, .manifest = new },
        .{ .name = "d", .build = plain_build, .manifest = new },
    });
    try expectPinProblems("a: pins https://example.org/x/burin at bbb, but a pins it at aaa\n", &.{
        .{ .name = "a", .build = plain_build, .manifest = manifestWith(".one = .{ .url = \"git+https://example.org/x/burin#aaa\" }, .two = .{ .url = \"git+https://example.org/x/burin#bbb\" }") },
    });
}

test "a package builds on exactly what the table says" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const readme =
        \\| `reticle-net` | URLs | |
        \\| `reticle-fetch` | requests | net |
        \\| `reticle-engine` | the browser | css, net |
        \\| `reticle-gone` | nothing | |
        \\Evidence: `reticle-wpt`, `reticle-build`.
    ;
    const build = ".browser_build = .{ .path = \"../reticle-build\" }";
    const net = ", .net = .{ .path = \"../reticle-net\" }";
    const engine = ", .engine = .{ .path = \"../reticle-engine\" }";
    const packages = [_]Package{
        .{ .name = "reticle-build", .build = plain_build, .manifest = manifestWith("") },
        .{ .name = "reticle-engine", .build = plain_build, .manifest = manifestWith(build ++ net ++ ", .fetch = .{ .path = \"../reticle-fetch\" }") },
        .{ .name = "reticle-fetch", .build = plain_build, .manifest = manifestWith(build ++ net ++ ", .sluice = .{ .url = \"git+https://example.org/x/sluice#ddd\" }") },
        .{ .name = "reticle-net", .build = plain_build, .manifest = manifestWith(build ++ engine) },
        .{ .name = "reticle-new", .build = plain_build, .manifest = manifestWith(build ++ engine) },
        .{ .name = "reticle-wpt", .build = plain_build, .manifest = manifestWith(build ++ engine) },
    };
    var out: std.Io.Writer.Allocating = .init(a);
    const count = try checkTable(a, &packages, readme, &out.writer);
    try std.testing.expectEqualStrings(
        \\reticle-new: is not in README.md
        \\reticle-net: build.zig.zon names reticle-engine, but the table in README.md does not
        \\reticle-engine: build.zig.zon names reticle-fetch, but the table in README.md does not
        \\reticle-engine: the table in README.md names reticle-css, but build.zig.zon does not
        \\reticle-gone: is in the table of README.md but has no build.zig
        \\
    , out.written());
    try std.testing.expectEqual(5, count);
    out.clearRetainingCapacity();
    try std.testing.expectEqual(1, try checkTable(a, &.{}, "# No table", &out.writer));
}

test "one repository has several spellings" {
    const first: Package = .{ .name = "a", .build = plain_build, .manifest = manifestWith(".x = .{ .url = \"git+https://github.com/x/burin#aaa\" }") };
    inline for (.{
        .{ "git+https://github.com/x/burin.git#", "" },
        .{ "git+https://github.com/x/burin/#", "" },
        .{ "git+https://github.com/x/burin?ref=main#", "" },
        .{ "https://github.com/x/burin/archive/", ".tar.gz" },
        .{ "https://github.com/x/burin/archive/", ".zip?download=1" },
        .{ "https://codeload.github.com/x/burin/tar.gz/", "" },
        .{ "https://codeload.github.com/x/burin/zip/", "?token=1" },
    }) |spelling| {
        const same = manifestWith(".x = .{ .url = \"" ++ spelling[0] ++ "aaa" ++ spelling[1] ++ "\" }");
        const other = manifestWith(".x = .{ .url = \"" ++ spelling[0] ++ "bbb" ++ spelling[1] ++ "\" }");
        try expectPinProblems("", &.{ first, .{ .name = "b", .build = plain_build, .manifest = same } });
        try expectPinProblems("b: pins https://github.com/x/burin at bbb, but a pins it at aaa\n", &.{ first, .{ .name = "b", .build = plain_build, .manifest = other } });
    }
    // A repository and a part of a branch can be called "archive".
    const archive: Package = .{ .name = "a", .build = plain_build, .manifest = manifestWith(".x = .{ .url = \"git+https://github.com/x/archive#aaa\" }") };
    inline for (.{
        .{ "https://codeload.github.com/x/archive/tar.gz/", "bbb", "" },
        .{ "https://github.com/x/archive/archive/", "bbb", ".tar.gz" },
        .{ "https://github.com/x/archive/archive/", "refs/heads/archive/release", ".tar.gz" },
    }) |parts| {
        const url = parts[0] ++ parts[1] ++ parts[2];
        try expectPinProblems("b: pins https://github.com/x/archive at " ++ parts[1] ++ ", but a pins it at aaa\n", &.{ archive, .{ .name = "b", .build = plain_build, .manifest = manifestWith(".x = .{ .url = \"" ++ url ++ "\" }") } });
    }
    try expectPinProblems("b: pins https://GitHub.com/X/Burin at bbb, but a pins it at aaa\n", &.{ first, .{ .name = "b", .build = plain_build, .manifest = manifestWith(".x = .{ .url = \"git+https://GitHub.com/X/Burin#bbb\" }") } });
    try expectPinProblems("b: pins https://github.com/x/burin at no commit, but a pins it at aaa\n", &.{ first, .{ .name = "b", .build = plain_build, .manifest = manifestWith(".x = .{ .url = \"git+https://github.com/x/burin\" }") } });
}

test "a manifest that cannot be read is a problem" {
    for ([_][:0]const u8{
        ".{ .dependencies = .{",
        ".{ .dependencies = \"none\" }",
        ".{ .dependencies = .{ .x = .{ .url = 1 } } }",
    }) |manifest| {
        try expectPinProblems("a: cannot read the dependencies in its build.zig.zon\n", &.{.{ .name = "a", .build = plain_build, .manifest = manifest }});
    }
}

test "stale, repeated and incomplete entries are problems" {
    const packages = [_]Package{
        .{ .name = "reticle-a", .build = plain_build },
        .{ .name = "reticle-c", .build = plain_build },
    };
    const gates = [_]registry.Gate{
        .{ .package = "reticle-a" },
        .{ .package = "reticle-a" },
        .{ .package = "reticle-gone" },
        .{ .package = "reticle-c" },
    };
    const exclusions = [_]registry.Exclusion{.{ .package = "reticle-old", .reason = "" }};
    try expectProblems(
        \\reticle-a: is in `native` twice
        \\reticle-gone: is in `native` but has no build.zig
        \\reticle-old: is in `excluded` but has no build.zig
        \\reticle-old: is excluded without a reason
        \\
    , &packages, .{ .native = &gates, .excluded = &exclusions });
}

test "step names are found in code, not in comments or longer strings" {
    try std.testing.expect(hasStep("b.step( \"audit\", \"\")", "audit"));
    try std.testing.expect(hasStep("const names = .{\"audit\"};", "audit"));
    try std.testing.expect(!hasStep("// b.step(\"audit\", \"\")", "audit"));
    try std.testing.expect(!hasStep("b.step(\"audit-map\", \"Run the audit\");", "audit"));
    try std.testing.expect(!hasStep("b.addLibrary(.{ .name = \"library\" }); // library", "freestanding"));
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

const Inventory = struct {
    max_legacy_remove: u32,
    entries: []const struct {
        path: []const u8,
        category: enum { platform_shim, fixture },
        reason: []const u8,
    },
};

fn checkFiles(a: std.mem.Allocator, io: std.Io, root: std.Io.Dir, out: *std.Io.Writer) !usize {
    const tracked = try std.process.run(a, io, .{
        .argv = &.{ "git", "ls-files", "--cached", "-z" },
        .cwd = .{ .dir = root },
        .stdout_limit = .limited(32 << 20),
    });
    if (!tracked.term.success()) {
        std.debug.print("git ls-files: {s}\n", .{tracked.stderr});
        return error.NoInventory;
    }
    const source = try root.readFileAllocOptions(io, "non_zig_allow.zon", a, .limited(4 << 20), .of(u8), 0);
    var diagnostics: std.zon.parse.Diagnostics = undefined;
    const inventory = std.zon.parse.fromSlice(Inventory, .{ .gpa = a, .arena = a, .source = source, .diagnostics = &diagnostics }) catch |err| {
        if (err == error.ParseZon) diagnostics.log("non_zig_allow.zon");
        return err;
    };
    return checkInventory(a, tracked.stdout, inventory, out);
}

fn checkInventory(a: std.mem.Allocator, tracked: []const u8, inventory: Inventory, out: *std.Io.Writer) !usize {
    var paths: std.StringHashMapUnmanaged(void) = .empty;
    var tracked_names = std.mem.tokenizeScalar(u8, tracked, 0);
    while (tracked_names.next()) |path| {
        if (std.mem.endsWith(u8, path, ".zig") or std.mem.endsWith(u8, path, ".zon")) continue;
        try paths.put(a, path, {});
    }
    var problems: usize = 0;
    for (inventory.entries) |entry| {
        if (!paths.remove(entry.path)) {
            try out.print("{s}: duplicate or untracked non_zig_allow.zon entry\n", .{entry.path});
            problems += 1;
        }
        if (std.mem.trim(u8, entry.reason, &std.ascii.whitespace).len == 0) {
            try out.print("{s}: no reason in non_zig_allow.zon\n", .{entry.path});
            problems += 1;
        }
    }
    var missing = paths.keyIterator();
    while (missing.next()) |path| try out.print("{s}: missing from non_zig_allow.zon\n", .{path.*});
    return problems + paths.count();
}

test "tracked files and non-Zig entries correspond exactly and have reasons" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var out: std.Io.Writer.Allocating = .init(a);
    const inventory: Inventory = .{ .max_legacy_remove = 0, .entries = &.{.{ .path = "a", .category = .fixture, .reason = "input" }} };
    try std.testing.expectEqual(0, try checkInventory(a, "a\x00b.zig\x00c.zon\x00", inventory, &out.writer));
    try std.testing.expectEqual(1, try checkInventory(a, "a\x00new\x00", inventory, &out.writer));
    try std.testing.expectEqual(1, try checkInventory(a, "", inventory, &out.writer));
    try std.testing.expectEqual(1, try checkInventory(a, "a\x00", .{ .max_legacy_remove = 0, .entries = &.{.{ .path = "a", .category = .platform_shim, .reason = " \t" }} }, &out.writer));
}

/// Match the workflow's block layout. A step's keys can be in either order,
/// but directory and command must belong to the same step.
fn allocatorCoversRelease(ci: []const u8, release: []const u8) bool {
    var build = std.mem.splitScalar(u8, release, '\n');
    while (build.next()) |line| {
        const args = std.mem.cutPrefix(u8, std.mem.trim(u8, line, " \r"), "run: zig build ") orelse continue;
        var words = std.mem.tokenizeScalar(u8, args, ' ');
        while (words.next()) |word| {
            if (std.mem.eql(u8, word, "-Doptimize=ReleaseSafe")) break;
        } else continue;
        break;
    } else return false;

    const job = "\n  allocator:\n";
    const start = std.mem.indexOf(u8, ci, job) orelse return false;
    var lines = std.mem.splitScalar(u8, ci[start + job.len ..], '\n');
    var section: enum { other, strategy, matrix, steps } = .other;
    var safe = false;
    var fast = false;
    var runs = false;
    var step: ?AllocatorStep = null;
    while (lines.next()) |line| {
        const text = std.mem.trim(u8, line, " \r");
        if (text.len == 0 or text[0] == '#') continue;
        if (!std.mem.startsWith(u8, line, "    ")) break;
        if (!std.mem.startsWith(u8, line, "      ")) {
            if (step) |s| runs = runs or s.valid();
            step = null;
            section = if (std.mem.eql(u8, text, "strategy:")) .strategy else if (std.mem.eql(u8, text, "steps:")) .steps else .other;
            continue;
        }
        if (section == .strategy or section == .matrix) {
            if (!std.mem.startsWith(u8, line, "        ")) {
                section = if (std.mem.eql(u8, text, "matrix:")) .matrix else .strategy;
                continue;
            }
            if (section != .matrix) continue;
            const list = std.mem.cutPrefix(u8, line, "        optimize: [") orelse continue;
            const end = std.mem.indexOfScalar(u8, list, ']') orelse return false;
            var modes = std.mem.tokenizeAny(u8, list[0..end], ", ");
            while (modes.next()) |mode| {
                safe = safe or std.mem.eql(u8, mode, "ReleaseSafe");
                fast = fast or std.mem.eql(u8, mode, "ReleaseFast");
            }
        } else if (section == .steps) {
            if (std.mem.cutPrefix(u8, line, "      -")) |first| {
                if (first.len != 0 and !std.ascii.isWhitespace(first[0])) return false;
                if (step) |s| runs = runs or s.valid();
                step = .{};
                step.?.field(std.mem.trimStart(u8, first, " \t"));
            } else {
                const key = std.mem.cutPrefix(u8, line, "        ") orelse return false;
                if (step) |*s| s.field(key) else return false;
            }
        }
    }
    if (step) |s| runs = runs or s.valid();
    return safe and fast and runs;
}

const AllocatorStep = struct {
    cli: bool = false,
    tests: bool = false,
    conditional: bool = false,

    fn valid(self: AllocatorStep) bool {
        return self.cli and self.tests and !self.conditional;
    }

    fn field(self: *AllocatorStep, key: []const u8) void {
        const text = std.mem.trimEnd(u8, key, " \r");
        if (std.mem.startsWith(u8, text, "if:") or std.mem.startsWith(u8, text, "continue-on-error:")) self.conditional = true;
        if (std.mem.cutPrefix(u8, text, "working-directory: ")) |dir| self.cli = std.mem.eql(u8, dir, "reticle-cli");
        const args = std.mem.cutPrefix(u8, text, "run: zig build test ") orelse return;
        var words = std.mem.tokenizeScalar(u8, args, ' ');
        var mode = false;
        var filter = false;
        while (words.next()) |word| {
            if (std.mem.eql(u8, word, "-Doptimize=${{")) {
                if (!std.mem.eql(u8, words.next() orelse return, "matrix.optimize") or
                    !std.mem.eql(u8, words.next() orelse return, "}}")) return;
                mode = true;
            } else if (std.mem.eql(u8, word, "-Dtest-filter=memory.")) {
                filter = true;
            } else if (std.mem.eql(u8, word, "--summary")) {
                if (!std.mem.eql(u8, words.next() orelse return, "all")) return;
            } else if (!std.mem.eql(u8, word, "-j1")) return;
        }
        self.tests = mode and filter;
    }
};

test "the allocator job exercises the packaged mode even when measuring ReleaseFast" {
    const job = "\n  allocator:\n    strategy:\n      matrix:\n        optimize: [";
    const command = "]\n    steps:\n      - working-directory: reticle-cli\n        run: zig build test -Doptimize=${{ matrix.optimize }} -Dtest-filter=memory.";
    const run = command ++ "\n";
    const release = "        run: zig build -Doptimize=ReleaseSafe\n";
    try std.testing.expect(!allocatorCoversRelease(job ++ "ReleaseSafe, ReleaseFast" ++ command ++ "nonexistent\n", release));
    try std.testing.expect(allocatorCoversRelease(job ++ "ReleaseSafe, ReleaseFast" ++ run, release));
    try std.testing.expect(!allocatorCoversRelease(job ++ "ReleaseFast" ++ run, release));
    try std.testing.expect(!allocatorCoversRelease(job ++ "ReleaseSafe, ReleaseFast" ++ run, "# " ++ release));
}

test "the CLI directory and allocator command belong to one workflow step" {
    const modes = "\n  allocator:\n    strategy:\n      matrix:\n        optimize: [ReleaseSafe, ReleaseFast]\n    steps:\n";
    const dir = "working-directory: reticle-cli\n";
    const run = "run: zig build test -j1 -Doptimize=${{ matrix.optimize }} -Dtest-filter=memory. --summary all\n";
    const release = "        run: zig build -Doptimize=ReleaseSafe -Dtarget=linux\n";
    try std.testing.expect(!allocatorCoversRelease(modes ++ "      - name: prepare\n        " ++ dir ++ "        run: pwd\n      - name: tests\n        " ++ run, release));
    try std.testing.expect(allocatorCoversRelease(modes ++ "      - " ++ run ++ "        " ++ dir, release));
    try std.testing.expect(allocatorCoversRelease(modes ++ "      - " ++ dir ++ "        " ++ run, release));
    const prepare = modes ++ "      - name: prepare\n        " ++ dir ++ "        run: pwd\n";
    inline for (.{ "      -\n", "      -   \n", "      - # tests\n" }) |boundary| {
        const next = prepare ++ boundary ++ "        " ++ run;
        try std.testing.expect(!allocatorCoversRelease(next, release));
        try std.testing.expect(allocatorCoversRelease(next ++ "        " ++ dir, release));
    }
}
