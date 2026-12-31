const testing = @import("std").testing;
const EngineOptions = @import("engine").engine.EngineOptions;
const js = @import("js");
const DevToolsSession = @import("devtools").DevToolsSession;

const loop = "(function(){let x=0;for(let i=0;i<9000;i++)x+=i;return x;})()";

fn countLeaf(ctx: *anyopaque, _: js.jit.Op) ?js.jit.Leaf {
    const calls: *usize = @ptrCast(@alignCast(ctx));
    calls.* += 1;
    return null;
}

fn leafCalls(options: EngineOptions) !usize {
    var calls: usize = 0;
    var opts = options;
    opts.limits.js.code_memory = .{ .ctx = &calls, .leaf = countLeaf };
    var vm = try js.Engine.init(testing.allocator, opts.scriptLimits(0));
    defer vm.deinit();
    try testing.expectEqual(40_495_500, (try vm.eval(loop)).number);
    return calls;
}

test "JIT policy only consults code memory on explicit non-private opt-in" {
    try testing.expect((try leafCalls(.{ .allow_jit = true })) > 0);
    try testing.expectEqual(0, try leafCalls(.{}));
    try testing.expectEqual(0, try leafCalls(.{ .allow_jit = true, .is_private = true }));
}

test "JIT policy keeps standalone DevTools sessions off" {
    var calls: usize = 0;
    var session = try DevToolsSession.init(testing.allocator, .{
        .js = .{ .code_memory = .{ .ctx = &calls, .leaf = countLeaf } },
    });
    defer session.deinit();
    try testing.expectEqual(40_495_500, (try session.js.eval(loop)).number);
    try testing.expectEqual(0, calls);
    try testing.expect(session.limits.js.code_memory == null);
}
