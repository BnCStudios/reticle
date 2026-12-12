//! CSS touch-action is a non-inherited computed value, not pointer-events.
//! Direct pan/zoom constraints intersect only over proved ancestor spaces.
//! The existing initial recorder has no active direct manipulation stream.
const std = @import("std");

pub const Error = error{ UnsupportedValue, UnprovedGesturePath, UnsupportedActiveGesture };
pub const Permissions = packed struct(u8) {
    left: bool = false,
    right: bool = false,
    up: bool = false,
    down: bool = false,
    pinch: bool = false,
    timed_zoom: bool = false,
    padding: u2 = 0,

    fn both(a: Permissions, b: Permissions) Permissions {
        return @bitCast(@as(u8, @bitCast(a)) & @as(u8, @bitCast(b)));
    }
};
pub const Value = union(enum) {
    auto,
    none,
    manipulation,
    directional: Permissions,

    pub fn parse(raw: []const u8) Error!Value {
        var parts = std.mem.tokenizeAny(u8, raw, " \t\r\n\x0c");
        const first = parts.next() orelse return error.UnsupportedValue;
        for ([_]struct { []const u8, Value }{
            .{ "auto", .auto }, .{ "none", .none }, .{ "manipulation", .manipulation },
        }) |word| if (std.ascii.eqlIgnoreCase(first, word[0])) {
            if (parts.next() != null) return error.UnsupportedValue;
            return word[1];
        };
        var p: Permissions = .{};
        var token: ?[]const u8 = first;
        while (token) |s| : (token = parts.next()) {
            if (std.ascii.eqlIgnoreCase(s, "pinch-zoom")) {
                if (p.pinch) return error.UnsupportedValue;
                p.pinch = true;
                continue;
            }
            if (std.ascii.eqlIgnoreCase(s, "pan-x") or std.ascii.eqlIgnoreCase(s, "pan-left") or std.ascii.eqlIgnoreCase(s, "pan-right")) {
                if (p.left or p.right) return error.UnsupportedValue;
                p.left = !std.ascii.eqlIgnoreCase(s, "pan-right");
                p.right = !std.ascii.eqlIgnoreCase(s, "pan-left");
                continue;
            }
            if (std.ascii.eqlIgnoreCase(s, "pan-y") or std.ascii.eqlIgnoreCase(s, "pan-up") or std.ascii.eqlIgnoreCase(s, "pan-down")) {
                if (p.up or p.down) return error.UnsupportedValue;
                p.up = !std.ascii.eqlIgnoreCase(s, "pan-down");
                p.down = !std.ascii.eqlIgnoreCase(s, "pan-up");
                continue;
            }
            return error.UnsupportedValue;
        }
        // Chrome serializes the same complete continuous behavior as the
        // shorthand keyword without silently enabling timed double zoom.
        if (p.left and p.right and p.up and p.down and p.pinch) return .manipulation;
        return .{ .directional = p };
    }

    pub fn permissions(self: Value) Permissions {
        return switch (self) {
            .auto => .{ .left = true, .right = true, .up = true, .down = true, .pinch = true, .timed_zoom = true },
            .none => .{},
            .manipulation => .{ .left = true, .right = true, .up = true, .down = true, .pinch = true },
            .directional => |p| p,
        };
    }
};

/// In hit-to-document order. Every entry needs an actual applicability
/// and coordinate-space proof; no inference from transparent pixels.
pub const Ancestor = struct {
    value: Value = .auto,
    subject: enum { applies, not_applicable, unknown },
    axes: enum { ordinary, reflected_x, reflected_y, reflected_both, unknown } = .ordinary,
    scroll: enum { ordinary, inclusive_container, unknown } = .ordinary,
};

pub fn allowedAtStart(path: []const Ancestor, complete_document_chain: bool) Error!Permissions {
    if (path.len == 0 or !complete_document_chain) return error.UnprovedGesturePath;
    var pans: Permissions = Value.permissions(.auto);
    var zoom: Permissions = pans;
    var scroll_found = false;
    for (path) |node| {
        if (node.subject == .unknown or node.axes == .unknown or node.scroll == .unknown)
            return error.UnprovedGesturePath;
        if (node.subject == .applies) {
            var allowed = node.value.permissions();
            if (node.axes == .reflected_x or node.axes == .reflected_both) {
                const left = allowed.left;
                allowed.left = allowed.right;
                allowed.right = left;
            }
            if (node.axes == .reflected_y or node.axes == .reflected_both) {
                const up = allowed.up;
                allowed.up = allowed.down;
                allowed.down = up;
            }
            if (!scroll_found) pans = pans.both(allowed);
            zoom = zoom.both(allowed);
        }
        scroll_found = scroll_found or node.scroll == .inclusive_container;
    }
    if (!scroll_found) return error.UnprovedGesturePath;
    pans.pinch = zoom.pinch;
    pans.timed_zoom = zoom.timed_zoom;
    return pans;
}

pub const Initial = struct {
    generation: u64,

    pub const Demand = enum { presentation, direct_pointer_start, direct_pointer_continue, synthetic_active_pointer };
    pub fn seal(generation: u64, fresh_scripts_off: bool, pointer_outside: bool, untouched_initial_viewport: bool, navigation_continuation: bool) Error!Initial {
        if (generation == 0 or !fresh_scripts_off or !pointer_outside or !untouched_initial_viewport or navigation_continuation)
            return error.UnsupportedActiveGesture;
        return .{ .generation = generation };
    }
    pub fn admit(self: Initial, generation: u64, demand: Demand) Error!void {
        if (self.generation != generation or demand != .presentation) return error.UnsupportedActiveGesture;
    }
};

test "manipulation allows continuous pan/pinch but never timed multi-tap zoom" {
    const active = try Value.parse("MANIPULATION");
    try std.testing.expectEqual(Value.manipulation, try Value.parse("pan-y pinch-zoom pan-x"));
    try std.testing.expect(active.permissions().pinch and active.permissions().up);
    try std.testing.expect(!active.permissions().timed_zoom and Value.permissions(.auto).timed_zoom);
    for ([_][]const u8{ "none pan-y", "pan-left pan-right", "pan-x pan-right", "pan-y pan-up", "pinch-zoom pinch-zoom" }) |invalid|
        try std.testing.expectError(error.UnsupportedValue, Value.parse(invalid));
}
test "ancestor pan stops at inclusive scroll container; zoom and signed directions retain real constraints" {
    const path = [_]Ancestor{
        .{ .value = try Value.parse("pan-left pinch-zoom"), .subject = .applies, .axes = .reflected_x },
        .{ .value = .manipulation, .subject = .applies, .scroll = .inclusive_container },
        .{ .value = .none, .subject = .applies },
    };
    const allowed = try allowedAtStart(&path, true);
    try std.testing.expect(!allowed.left and allowed.right and !allowed.up and !allowed.pinch and !allowed.timed_zoom);
    try std.testing.expectError(error.UnprovedGesturePath, allowedAtStart(&path, false));
    const unproved = [_]Ancestor{.{ .subject = .unknown, .scroll = .inclusive_container }};
    try std.testing.expectError(error.UnprovedGesturePath, allowedAtStart(&unproved, true));
}
test "initial retained value cannot open an active or stale direct interaction" {
    const scope = try Initial.seal(4, true, true, true, false);
    try scope.admit(4, .presentation);
    try std.testing.expectError(error.UnsupportedActiveGesture, scope.admit(5, .presentation));
    try std.testing.expectError(error.UnsupportedActiveGesture, scope.admit(4, .direct_pointer_start));
    try std.testing.expectError(error.UnsupportedActiveGesture, scope.admit(4, .direct_pointer_continue));
    try std.testing.expectError(error.UnsupportedActiveGesture, Initial.seal(4, true, true, true, true));
}
