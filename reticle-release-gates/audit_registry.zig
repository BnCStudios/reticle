const std = @import("std");

pub const prefix = "reticle-";

/// The root build runs the package's `test` step and the steps in `also`.
pub const Gate = struct {
    package: []const u8,
    also: []const []const u8 = &.{ "fmt-check", "freestanding" },
    /// The package or one that it depends on fetches pinned dependencies, so its gate needs `-Dvendor-dir`.
    vendored: bool = false,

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
    .{ .package = "reticle-html" },
    .{ .package = "reticle-css" },
    .{ .package = "reticle-js" },
    .{ .package = "reticle-layout" },
    .{ .package = "reticle-font" },
    .{ .package = "reticle-media" },
    .{ .package = "reticle-svg" },
    .{ .package = "reticle-net" },
    .{ .package = "reticle-fetch", .also = &.{"fmt-check"}, .vendored = true },
    .{ .package = "reticle-storage" },
    .{ .package = "reticle-render" },
    .{ .package = "reticle-dom-runtime" },
    .{ .package = "reticle-devtools" },
    .{ .package = "reticle-engine" },
    .{ .package = "reticle-host", .also = &.{"fmt-check"}, .vendored = true },
    .{ .package = "reticle-wpt" },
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
