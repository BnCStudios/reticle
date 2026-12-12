pub const Gate = struct {
    package: []const u8,
    target: []const u8,
    lane: ?[]const u8 = null,
};

pub const native = [_]Gate{
    .{ .package = "zig-browser-style", .target = "audit", .lane = "style" },
    .{ .package = "zig-browser-layout", .target = "audit", .lane = "layout" },
    .{ .package = "zig-browser-css-intake", .target = "audit", .lane = "css-intake" },
    .{ .package = "zig-browser-styled-runtime-v3", .target = "audit", .lane = "styled-runtime" },
    .{ .package = "zig-headless", .target = "audit", .lane = "headless" },
    .{ .package = "zig-browser-html-oracle-v6", .target = "audit", .lane = "html" },
    .{ .package = "zig-browser-js-core-v4", .target = "audit", .lane = "js-core" },
    .{ .package = "zig-browser-js-dom-v4", .target = "audit", .lane = "js-dom" },
    .{ .package = "zig-browser-native-events-v4", .target = "audit", .lane = "native-events" },
    .{ .package = "zig-browser-event-lab-v3", .target = "audit", .lane = "event-lab" },
    .{ .package = "zig-browser-runtime-v3", .target = "audit", .lane = "runtime" },
    .{ .package = "zig-browser-session-v3", .target = "audit", .lane = "session" },
    .{ .package = "zig-browser-network-history-v3", .target = "audit", .lane = "network-history" },
    .{ .package = "zig-browser-loopback", .target = "audit", .lane = "loopback" },
    .{ .package = "zig-browser-navigation-fixture", .target = "audit", .lane = "navigation-fixture" },
    .{ .package = "zig-browser-painted-frame", .target = "audit", .lane = "painted-frame" },
    .{ .package = "zig-browser-interaction", .target = "audit", .lane = "interaction" },
    .{ .package = "zig-browser-live-form", .target = "audit", .lane = "live-form" },
    .{ .package = "zig-browser-sinebar-v3", .target = "audit", .lane = "sinebar" },
};

pub const separate = [_]Gate{
    .{ .package = "zig-browser-styled-runtime-v3", .target = "test-stable" },
    .{ .package = "zig-browser-test-profile-v8", .target = "test-html-fragments" },
    .{ .package = "zig-browser-test-profile-v8", .target = "test-static-render-retention" },
    .{ .package = "zig-browser-test-profile-v8", .target = "test-cssom-retention" },
};
