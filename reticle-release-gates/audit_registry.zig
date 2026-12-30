const std = @import("std");

pub const prefix = "reticle-";

/// The root build runs the package's `test` step and the steps in `also`.
pub const Gate = struct {
    package: []const u8,
    also: []const []const u8 = &.{ "fmt-check", "freestanding" },
    /// The package or one that it depends on fetches pinned dependencies, so its gate needs `-Dvendor-dir`.
    vendored: bool = false,
    /// `test` only runs the tests that `library` of reticle-build adds, so `zig build affected`
    /// may pick some of them. Not for tests that start built programs or compile other files.
    selects: bool = false,

    /// Budget per package, including simultaneous test roots. The CLI itself
    /// orders its two engine compiles so only one needs to fit at a time.
    memory_gib: u8 = 1,
    /// Additional named modules which are neither library roots nor pins.
    adapters: []const Adapter = &.{},
    pub const Adapter = struct { name: []const u8, path: []const u8 };

    pub fn command(gate: Gate, a: std.mem.Allocator, zig: []const u8, jobs: u8, tests: bool) ![]const []const u8 {
        if (jobs == 0 or jobs > 16) return error.InvalidPackageJobs;
        var args: std.ArrayList([]const u8) = .empty;
        try args.appendSlice(a, &.{ zig, "build" });
        if (tests) try args.append(a, "test");
        try args.appendSlice(a, gate.also);
        try args.appendSlice(a, &.{ "-Doptimize=ReleaseSafe", try std.fmt.allocPrint(a, "-j{d}", .{jobs}), "--summary", "all" });
        return args.items;
    }

    /// `zig build test-css` runs the gate of `reticle-css`.
    pub fn lane(gate: Gate) []const u8 {
        return std.mem.cutPrefix(u8, gate.package, prefix) orelse gate.package;
    }
};

/// A package that no root gate runs, and why.
pub const Exclusion = struct {
    package: []const u8,
    reason: []const u8,
};

// `audit` runs these in order and stops at the first failure; `audit-each` runs
// them all. To add a package, add one line; `zig build audit-coverage` says what
// is missing.
pub const native = [_]Gate{
    .{ .package = "reticle-release-gates", .also = &.{ "fmt-check", "audit" }, .vendored = true },
    .{ .package = "reticle-html", .selects = true },
    .{ .package = "reticle-css", .selects = true },
    .{ .package = "reticle-exec", .also = &.{"fmt-check"} },
    .{ .package = "reticle-js", .memory_gib = 3, .selects = true },
    .{ .package = "reticle-layout", .selects = true },
    .{ .package = "reticle-font", .selects = true },
    .{ .package = "reticle-media", .selects = true },
    .{ .package = "reticle-svg", .selects = true },
    .{ .package = "reticle-net", .selects = true },
    .{ .package = "reticle-fetch", .also = &.{"fmt-check"}, .vendored = true },
    .{ .package = "reticle-storage", .selects = true },
    .{ .package = "reticle-render", .memory_gib = 3, .selects = true },
    .{ .package = "reticle-pdf", .selects = true },
    .{ .package = "reticle-dom-runtime", .selects = true },
    .{ .package = "reticle-devtools", .selects = true },
    .{ .package = "reticle-engine", .memory_gib = 6, .selects = true },
    .{ .package = "reticle-host", .memory_gib = 3, .adapters = &.{.{ .name = "site", .path = "src/test_server.zig" }}, .also = &.{"fmt-check"}, .vendored = true, .selects = true },
    .{ .package = "reticle-wpt", .memory_gib = 3, .selects = true },
    .{ .package = "reticle-paired", .memory_gib = 6, .adapters = &.{.{ .name = "launch", .path = "src/launch.zig" }} },
    .{ .package = "reticle-mcp", .memory_gib = 3, .also = &.{"fmt-check"}, .vendored = true },
    .{ .package = "reticle-cli", .memory_gib = 3, .also = &.{"fmt-check"}, .vendored = true },
    .{ .package = "packaging", .memory_gib = 3, .also = &.{"fmt-check"}, .vendored = true },
    .{ .package = "reticle-window", .memory_gib = 6, .also = &.{"fmt-check"}, .vendored = true },
    .{ .package = "reticle-test262", .memory_gib = 3, .also = &.{"fmt-check"} },
    .{ .package = "reticle-web-tests", .memory_gib = 6, .also = &.{ "fmt-check", "runner" } },
    .{ .package = "reticle-scorecard" },
};

pub const excluded = [_]Exclusion{
    .{ .package = "reticle-build", .reason = "used by the build.zig of the others, so their gates run it" },
};

comptime {
    @setEvalBranchQuota(50000);
    for (native, 0..) |gate, i| {
        if (gate.memory_gib == 0 or gate.lane().len == 0) @compileError("invalid gate budget or lane");
        for (native[0..i]) |previous| {
            if (std.mem.eql(u8, gate.lane(), previous.lane())) @compileError("duplicate audit lane");
        }
    }
}

pub const Dependency = struct { name: []const u8 = "", url: ?[]const u8 = null, path: ?[]const u8 = null };

pub fn dependenciesOf(a: std.mem.Allocator, source: [:0]const u8) ![]const Dependency {
    const zon = std.zon.parse;
    const Node = std.zig.Zoir.Node;
    const tree = try std.zig.Ast.parse(a, source, .{ .mode = .zon });
    const zoir = try std.zig.ZonGen.generate(a, tree, .{});
    if (zoir.hasCompileErrors()) return error.ParseZon;
    var diagnostics: zon.Diagnostics = undefined;
    var options: zon.FromZoirOptions = .{
        .arena = a,
        .ast = &tree,
        .zoir = &zoir,
        .diagnostics = &diagnostics,
        .ignore_unknown_fields = true,
    };
    const manifest = try zon.fromZoir(struct { dependencies: ?Node.Index = null }, options);
    const fields = switch ((manifest.dependencies orelse return &.{}).get(&zoir)) {
        .struct_literal => |literal| literal,
        .empty_literal => return &.{},
        else => return error.ParseZon,
    };
    const dependencies = try a.alloc(Dependency, fields.names.len);
    for (dependencies, 0..) |*dependency, index| {
        options.node = fields.vals.at(@intCast(index));
        dependency.* = try zon.fromZoir(Dependency, options);
        dependency.name = fields.names[index].get(&zoir);
    }
    return dependencies;
}
