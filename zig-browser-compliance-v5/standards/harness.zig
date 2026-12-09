const std = @import("std");
const vm = @import("vm");

const Harness = struct {
    assertions: usize = 0,
    failed: bool = false,

    fn heapVerdict(ctx: *anyopaque, passed: bool) bool {
        const self: *Harness = @ptrCast(@alignCast(ctx));
        self.assertions += 1;
        if (!passed) self.failed = true;
        return passed;
    }

    fn call(ctx: *anyopaque, name: []const u8, args: []const vm.Value, view: vm.View) ?vm.Value {
        const self: *Harness = @ptrCast(@alignCast(ctx));
        const assertion = std.meta.stringToEnum(enum {
            assert,
            @"assert.sameValue",
            @"assert.notSameValue",
        }, name) orelse return null;
        const needed: usize = if (assertion == .assert) 1 else 2;
        if (args.len < needed or args.len > needed + 1) return null;
        self.assertions += 1;
        const matches = switch (assertion) {
            .assert => args[0] == .boolean and args[0].boolean,
            .@"assert.sameValue", .@"assert.notSameValue" => blk: {
                const equal = view.same(args[0], args[1]) catch break :blk false;
                break :blk equal == (assertion == .@"assert.sameValue");
            },
        };
        if (!matches) {
            self.failed = true;
            return null;
        }
        return .undefined;
    }
};

pub fn main(init: std.process.Init) u8 {
    run(init) catch return 2;
    return 0;
}

fn run(init: std.process.Init) !void {
    const args = try init.minimal.args.toSlice(init.arena.allocator());
    const diagnostics = args.len >= 2 and std.mem.eql(u8, args[1], "--phase-json");
    const property_helper = diagnostics and args.len == 3 and std.mem.eql(u8, args[2], "--property-helper");
    if (args.len != 1 and !(diagnostics and args.len == 2) and !property_helper) return error.UnexpectedArguments;
    var input_buffer: [4096]u8 = undefined;
    var input = std.Io.File.stdin().reader(init.io, &input_buffer);
    const source = try input.interface.allocRemaining(init.arena.allocator(), .limited(vm.max_source + 1));
    var output_buffer: [512]u8 = undefined;
    var output = std.Io.File.stdout().writer(init.io, &output_buffer);
    var harness: Harness = .{};
    var state: vm.State = .{};
    var phase: ?vm.FailurePhase = null;
    const result = state.runBudgetWithPhase(source, .{ .ctx = &harness, .call_with_view = Harness.call, .test262_errors = true, .test262_property_helper = property_helper, .fixture_heap_verdict = Harness.heapVerdict, .inspect_js_code_units = true }, vm.default_steps, &phase);
    const error_name = if (result) |_| null else |err| @errorName(err);
    if (diagnostics) {
        try std.json.Stringify.value(.{
            .error_name = error_name,
            .assertions = harness.assertions,
            .assertion_failed = harness.failed,
            .phase = if (phase) |value| @tagName(value) else null,
        }, .{}, &output.interface);
    } else {
        try std.json.Stringify.value(.{
            .error_name = error_name,
            .assertions = harness.assertions,
            .assertion_failed = harness.failed,
        }, .{}, &output.interface);
    }
    try output.interface.writeByte('\n');
    try output.interface.flush();
}
