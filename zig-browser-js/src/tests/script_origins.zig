//! What the embedder learns of the script that calls `import()`.

const std = @import("std");
const js = @import("../root.zig");

const testing = std.testing;

/// Answers no request, but notes who asks.
const Asked = struct {
    hosts: std.ArrayList(?usize) = .empty,

    fn load(ctx: *anyopaque, request: *js.modules.Load) js.Error!void {
        const self: *Asked = @ptrCast(@alignCast(ctx));
        try self.hosts.append(testing.allocator, request.host);
    }

    fn expect(self: *Asked, expected: []const ?usize) !void {
        try testing.expectEqualSlices(?usize, expected, self.hosts.items);
        self.hosts.clearRetainingCapacity();
    }
};

test "import() tells for which script it asks, however late that runs" {
    var asked: Asked = .{};
    defer asked.hosts.deinit(testing.allocator);
    var engine = try js.Engine.init(testing.allocator, .{ .heap = .{ .stress = true } });
    defer engine.deinit();
    engine.setCodePolicy(js.CodePolicy.always);
    engine.setModuleLoader(.{ .ctx = &asked, .load = Asked.load });
    _ = try engine.evalFrom(
        \\import('a'); eval("import('a')"); (0, eval)("import('a')"); Function("import('a')")();
        \\var later = () => { import('a'); }, made = Function("import('a')"), walk = (function* () { import('a'); })();
        \\Promise.resolve().then(() => { import('a'); });
        \\(async () => { await 1; import('a'); })();
    , .{ .host = 7 });
    try asked.expect(&.{ 7, 7, 7, 7 });
    try engine.drainMicrotasks();
    try asked.expect(&.{ 7, 7 });
    _ = try engine.evalFrom("later(); made(); walk.next(); import('a')", .{ .host = 8, .has_muted_errors = true });
    try asked.expect(&.{ 7, 7, 7, 8 });
    _ = try engine.eval("import('a'); later()");
    try asked.expect(&.{ null, 7 });
}

test "an event handler from the markup belongs to the script that calls it, if any" {
    var asked: Asked = .{};
    defer asked.hosts.deinit(testing.allocator);
    var engine = try js.Engine.init(testing.allocator, .{ .heap = .{ .stress = true } });
    defer engine.deinit();
    engine.setModuleLoader(.{ .ctx = &asked, .load = Asked.load });
    const vm = &engine.inner;
    const handler = try vm.functionWithin("onclick", "event", "import('a')", &.{});
    try engine.setGlobal("handler", handler);
    _ = try vm.callVisible(handler, .undefined, &.{});
    try asked.expect(&.{null});
    _ = try engine.evalFrom("handler()", .{ .host = 3 });
    try asked.expect(&.{3});
}
