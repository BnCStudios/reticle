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
    // The v2 engine line and its tools.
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
    // Runs both JS engines.
    .{ .package = "zig-browser-test262-v1", .target = "test", .also = &.{"fmt-check"}, .lane = "test262" },
    // The v3/v4 engine line, its tools and the packages it shares.
    .{ .package = "zig-browser-style", .target = "audit", .also = &.{"test"}, .lane = "style" },
    .{ .package = "zig-browser-layout", .target = "audit", .also = &.{"test"}, .lane = "layout", .sources = "." },
    .{ .package = "zig-browser-css-intake", .target = "audit", .also = &.{"test"}, .lane = "css-intake" },
    .{ .package = "zig-browser-styled-runtime-v3", .target = "audit", .also = &.{ "test", "freestanding" }, .lane = "styled-runtime", .vendored = true },
    .{ .package = "zig-headless", .target = "audit", .also = &.{"test"}, .lane = "headless", .vendored = true },
    .{ .package = "zig-browser-html-oracle-v6", .target = "audit", .also = &.{"test"}, .lane = "html" },
    .{ .package = "zig-browser-js-core-v4", .target = "audit", .also = &.{"test"}, .lane = "js-core" },
    .{ .package = "zig-browser-js-dom-v4", .target = "audit", .also = &.{"test"}, .lane = "js-dom", .vendored = true },
    .{ .package = "zig-browser-native-events-v4", .target = "audit", .also = &.{ "test", "freestanding" }, .lane = "native-events" },
    .{ .package = "zig-browser-event-lab-v3", .target = "audit", .also = &.{"test"}, .lane = "event-lab" },
    .{ .package = "zig-browser-runtime-v3", .target = "audit", .also = &.{"test"}, .lane = "runtime", .vendored = true },
    .{ .package = "zig-browser-session-v3", .target = "audit", .also = &.{ "test", "freestanding" }, .lane = "session", .vendored = true },
    .{ .package = "zig-browser-network-history-v3", .target = "audit", .also = &.{"test"}, .lane = "network-history", .vendored = true },
    .{ .package = "zig-browser-loopback", .target = "audit", .also = &.{"test"}, .lane = "loopback", .vendored = true },
    .{ .package = "zig-browser-navigation-fixture", .target = "audit", .also = &.{"test"}, .lane = "navigation-fixture", .vendored = true },
    .{ .package = "zig-browser-painted-frame", .target = "audit", .also = &.{"test"}, .lane = "painted-frame", .vendored = true },
    .{ .package = "zig-browser-interaction", .target = "audit", .also = &.{"test"}, .lane = "interaction" },
    .{ .package = "zig-browser-live-form", .target = "audit", .also = &.{"test"}, .lane = "live-form" },
    .{ .package = "zig-browser-sinebar-v3", .target = "audit", .also = &.{"test"}, .lane = "sinebar", .vendored = true },
    .{ .package = "zig-browser-styled-flow", .target = "audit", .also = &.{"test"}, .lane = "styled-flow", .sources = "." },
    .{ .package = "zig-browser-worker-v3", .target = "audit", .also = &.{"test"}, .lane = "worker" },
    .{ .package = "zig-browser-scorecard", .target = "audit", .also = audit_checks, .lane = "scorecard" },
    .{ .package = "zig-browser-capability-v3", .target = "audit", .also = &.{"test"}, .lane = "capability", .vendored = true },
    .{ .package = "zig-browser-display-v1", .target = "test", .also = &.{"fmt-check"}, .lane = "display", .vendored = true },
    .{ .package = "zig-browser-e2e-v1", .target = "audit", .also = &.{ "test-unit", "test-e2e", "fmt-check", "freestanding" }, .lane = "e2e", .vendored = true },
    // `install` builds the Test262 harness, which nothing else compiles.
    .{ .package = "zig-browser-compliance-v5/standards", .target = "test-compat-ledger", .also = &.{"install"}, .lane = "compat-ledger", .sources = "compat_ledger_check.zig" },
};

pub const excluded = [_]Exclusion{
    .{ .package = "zig-browser-test-profile-v8", .reason = "its steps drive Python and need a pinned Chromium, WPT or Test262 checkout, or a prior build; see `separate`" },
};

pub const separate = [_]Gate{
    .{ .package = "zig-browser-styled-runtime-v3", .target = "test-stable" },
    .{ .package = "zig-browser-test-profile-v8", .target = "test-html-fragments" },
    .{ .package = "zig-browser-test-profile-v8", .target = "test-static-render-retention" },
    .{ .package = "zig-browser-test-profile-v8", .target = "test-cssom-retention" },
};
