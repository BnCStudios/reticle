pub const Gate = struct {
    package: []const u8,
    target: []const u8,
};

pub const native = [_]Gate{
    .{ .package = "zig-browser-style", .target = "audit" },
    .{ .package = "zig-browser-layout", .target = "audit" },
    .{ .package = "zig-browser-css-intake", .target = "audit" },
    .{ .package = "zig-browser-styled-runtime-v3", .target = "audit" },
    .{ .package = "zig-headless", .target = "audit" },
    .{ .package = "zig-browser-html-oracle-v6", .target = "audit" },
    .{ .package = "zig-browser-js-core-v4", .target = "audit" },
    .{ .package = "zig-browser-js-dom-v4", .target = "audit" },
    .{ .package = "zig-browser-native-events-v4", .target = "audit" },
    .{ .package = "zig-browser-event-lab-v3", .target = "audit" },
    .{ .package = "zig-browser-runtime-v3", .target = "audit" },
    .{ .package = "zig-browser-session-v3", .target = "audit" },
    .{ .package = "zig-browser-network-history-v3", .target = "audit" },
    .{ .package = "zig-browser-loopback", .target = "audit" },
    .{ .package = "zig-browser-navigation-fixture", .target = "audit" },
    .{ .package = "zig-browser-painted-frame", .target = "audit" },
    .{ .package = "zig-browser-interaction", .target = "audit" },
    .{ .package = "zig-browser-live-form", .target = "audit" },
    .{ .package = "zig-browser-sinebar-v3", .target = "audit" },
};

pub const separate = [_]Gate{
    .{ .package = "zig-browser-styled-runtime-v3", .target = "test-stable" },
    .{ .package = "zig-browser-test-profile-v8", .target = "test-html-fragments" },
    .{ .package = "zig-browser-test-profile-v8", .target = "test-static-render-retention" },
    .{ .package = "zig-browser-test-profile-v8", .target = "test-cssom-retention" },
};
