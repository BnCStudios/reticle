const std = @import("std");

pub const prefix = "zig-browser-";

/// The root build runs the package's `test` step and the steps in `also`.
pub const Gate = struct {
    package: []const u8,
    also: []const []const u8 = &.{ "fmt-check", "freestanding" },
    /// The package or one that it depends on fetches pinned dependencies, so its gate needs `-Dvendor-dir`.
    vendored: bool = false,

    /// `zig build test-css` runs the gate of `zig-browser-css`.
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
    .{ .package = "zig-browser-release-gates", .also = &.{ "fmt-check", "audit" }, .vendored = true },
    .{ .package = "zig-browser-html" },
    .{ .package = "zig-browser-css" },
    .{ .package = "zig-browser-js" },
    .{ .package = "zig-browser-layout" },
    .{ .package = "zig-browser-font" },
    .{ .package = "zig-browser-media" },
    .{ .package = "zig-browser-svg" },
    .{ .package = "zig-browser-net" },
    .{ .package = "zig-browser-fetch", .also = &.{"fmt-check"}, .vendored = true },
    .{ .package = "zig-browser-storage" },
    .{ .package = "zig-browser-render" },
    .{ .package = "zig-browser-dom-runtime" },
    .{ .package = "zig-browser-devtools" },
    .{ .package = "zig-browser-engine" },
    .{ .package = "zig-browser-host", .also = &.{"fmt-check"}, .vendored = true },
    .{ .package = "zig-browser-wpt" },
    .{ .package = "zig-browser-paired" },
    .{ .package = "zig-browser-mcp", .also = &.{"fmt-check"}, .vendored = true },
    .{ .package = "zig-browser-cli", .also = &.{"fmt-check"}, .vendored = true },
    .{ .package = "zig-browser-window", .also = &.{"fmt-check"}, .vendored = true },
    .{ .package = "zig-browser-test262", .also = &.{"fmt-check"} },
    .{ .package = "zig-browser-web-tests", .also = &.{"fmt-check"} },
    .{ .package = "zig-browser-scorecard" },
};

pub const excluded = [_]Exclusion{
    .{ .package = "zig-browser-build", .reason = "used by the build.zig of the others, so their gates run it" },
};
