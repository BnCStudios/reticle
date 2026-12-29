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
    .{ .package = "reticle-js", .selects = true },
    .{ .package = "reticle-layout", .selects = true },
    .{ .package = "reticle-font", .selects = true },
    .{ .package = "reticle-media", .selects = true },
    .{ .package = "reticle-svg", .selects = true },
    .{ .package = "reticle-net", .selects = true },
    .{ .package = "reticle-fetch", .also = &.{"fmt-check"}, .vendored = true },
    .{ .package = "reticle-storage", .selects = true },
    .{ .package = "reticle-render", .selects = true },
    .{ .package = "reticle-pdf", .selects = true },
    .{ .package = "reticle-dom-runtime", .selects = true },
    .{ .package = "reticle-devtools", .selects = true },
    .{ .package = "reticle-engine", .selects = true },
    .{ .package = "reticle-host", .also = &.{"fmt-check"}, .vendored = true, .selects = true },
    .{ .package = "reticle-wpt", .selects = true },
    .{ .package = "reticle-paired" },
    .{ .package = "reticle-mcp", .also = &.{"fmt-check"}, .vendored = true },
    .{ .package = "reticle-cli", .also = &.{"fmt-check"}, .vendored = true },
    .{ .package = "packaging", .also = &.{"fmt-check"}, .vendored = true },
    .{ .package = "reticle-window", .also = &.{"fmt-check"}, .vendored = true },
    .{ .package = "reticle-test262", .also = &.{"fmt-check"} },
    .{ .package = "reticle-web-tests", .also = &.{"fmt-check"} },
    .{ .package = "reticle-scorecard" },
};

pub const excluded = [_]Exclusion{
    .{ .package = "reticle-build", .reason = "used by the build.zig of the others, so their gates run it" },
};
