//! Immutable target-to-root route for one authenticated physical activation.
//! No synthetic dispatch, event object, or mutable tree access in this layer.
const std = @import("std");

pub const Target = union(enum) { element: u16, document };
pub const Route = struct {
    nodes: [65]Target = undefined,
    count: usize = 0,

    pub fn add(self: *Route, target: Target) error{InvalidEventRoute}!void {
        if (self.count >= self.nodes.len or
            (self.count == 0 and target != .element) or
            (self.count > 0 and self.nodes[self.count - 1] == .document)) return error.InvalidEventRoute;
        for (self.slice()) |node| if (std.meta.eql(node, target)) return error.InvalidEventRoute;
        self.nodes[self.count] = target;
        self.count += 1;
    }

    pub fn valid(self: *const Route) bool {
        if (self.count == 0 or self.count > self.nodes.len or self.nodes[0] != .element) return false;
        for (self.slice(), 0..) |target, i| {
            if (target == .document and i + 1 != self.count) return false;
            for (self.nodes[0..i]) |seen| if (std.meta.eql(seen, target)) return false;
        }
        return true;
    }

    pub fn slice(self: *const Route) []const Target {
        return self.nodes[0..self.count];
    }
};

test "invalid or duplicate event routes fail validation" {
    var route: Route = .{};
    try std.testing.expect(!route.valid());
    try route.add(.{ .element = 3 });
    try route.add(.{ .element = 2 });
    try route.add(.document);
    try std.testing.expect(route.valid());
    try std.testing.expectError(error.InvalidEventRoute, route.add(.{ .element = 1 }));
    route.nodes[1] = .{ .element = 3 };
    try std.testing.expect(!route.valid());
    route.count = route.nodes.len + 1;
    try std.testing.expect(!route.valid());
}
