pub const Gate = struct {
    package: []const u8,
    target: []const u8,
    lane: ?[]const u8 = null,
    /// Further steps to run with `target`. An `audit` gate lists the package's
    /// `test`, `fmt-check` and `freestanding` steps too.
    also: []const []const u8 = &.{},
    /// The package fetches pinned dependencies, so its gate needs `-Dvendor-dir`.
    vendored: bool = false,
    /// Zig sources to format-check, relative to the package.
    sources: []const u8 = "src",
};

/// A package that no root gate runs, and why.
pub const Exclusion = struct {
    package: []const u8,
    reason: []const u8,
};

const checks: []const []const u8 = &.{ "fmt-check", "freestanding" };
const audit_checks: []const []const u8 = &.{ "test", "fmt-check", "freestanding" };

// `audit` runs these in order and stops at the first failure; `audit-each` runs
// them all. To add a package, add one line; `zig build audit-coverage` says what
// is missing.
pub const native = [_]Gate{
    .{ .package = "zig-browser-html-v2", .target = "test", .also = checks, .lane = "html-v2" },
    .{ .package = "zig-browser-css-v2", .target = "test", .also = checks, .lane = "css-v2" },
    .{ .package = "zig-browser-js-v2", .target = "test", .also = checks, .lane = "js-v2" },
    .{ .package = "zig-browser-layout-v2", .target = "test", .also = checks, .lane = "layout-v2" },
    .{ .package = "zig-browser-font-v1", .target = "test", .also = checks, .lane = "font" },
    .{ .package = "zig-browser-media-v1", .target = "audit", .also = audit_checks, .lane = "media" },
    .{ .package = "zig-browser-svg-v1", .target = "test", .also = checks, .lane = "svg" },
    .{ .package = "zig-browser-net-v1", .target = "test", .also = checks, .lane = "net" },
    .{ .package = "zig-browser-storage-v2", .target = "test", .also = checks, .lane = "storage" },
    .{ .package = "zig-browser-render-v2", .target = "test", .also = checks, .lane = "render" },
    .{ .package = "zig-browser-dom-runtime-v2", .target = "test", .also = checks, .lane = "dom-runtime" },
    .{ .package = "zig-browser-devtools-v2", .target = "test", .also = checks, .lane = "devtools" },
    .{ .package = "zig-browser-engine-v2", .target = "test", .also = checks, .lane = "engine" },
    .{ .package = "zig-browser-wpt-v2", .target = "test", .also = checks, .lane = "wpt" },
    .{ .package = "zig-browser-paired-v1", .target = "test", .also = checks, .lane = "paired" },
    .{ .package = "zig-browser-window-v1", .target = "test", .also = &.{"fmt-check"}, .lane = "window", .vendored = true },
    .{ .package = "zig-browser-test262-v1", .target = "test", .also = &.{"fmt-check"}, .lane = "test262" },
    .{ .package = "zig-browser-scorecard", .target = "audit", .also = audit_checks, .lane = "scorecard" },
};

pub const excluded = [_]Exclusion{};
