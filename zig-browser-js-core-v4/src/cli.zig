const std = @import("std");
const vm = @import("vm.zig");

pub fn main(init: std.process.Init) u8 {
    run(init) catch |err| {
        var buffer: [128]u8 = undefined;
        var out = std.Io.File.stderr().writer(init.io, &buffer);
        out.interface.print("zig-js-core: {s}\n", .{@errorName(err)}) catch {};
        out.interface.flush() catch {};
        return 1;
    };
    return 0;
}
fn run(init: std.process.Init) !void {
    const args = try init.minimal.args.toSlice(init.arena.allocator());
    if ((args.len != 2 and args.len != 4) or !std.mem.eql(u8, args[1], "eval")) return error.ExpectedEval;
    var steps: usize = vm.default_steps;
    if (args.len == 4) {
        if (!std.mem.eql(u8, args[2], "--steps") or args[3].len == 0) return error.ExpectedStepLimit;
        for (args[3]) |byte| if (!std.ascii.isDigit(byte)) return error.ExpectedStepLimit;
        steps = std.fmt.parseInt(usize, args[3], 10) catch return error.ExpectedStepLimit;
    }
    var ib: [4096]u8 = undefined;
    var reader = std.Io.File.stdin().reader(init.io, &ib);
    const script = try reader.interface.allocRemaining(init.arena.allocator(), .limited(vm.max_source + 1));
    var state: vm.State = .{};
    const output = try state.runBudget(script, null, steps);
    var ob: [4096]u8 = undefined;
    var writer = std.Io.File.stdout().writer(init.io, &ob);
    const out = &writer.interface;
    switch (output) {
        .undefined => try std.json.Stringify.value(.{ .kind = "undefined" }, .{}, out),
        .symbol => try std.json.Stringify.value(.{ .kind = "symbol" }, .{}, out),
        .null => try std.json.Stringify.value(.{ .kind = "null" }, .{}, out),
        .boolean => |v| try std.json.Stringify.value(.{ .kind = "boolean", .value = v }, .{}, out),
        .string => |s| try std.json.Stringify.value(.{ .kind = "string", .value = try s.utf8() }, .{}, out),
        // Never serialize a VM-owned heap reference to the caller.
        .object => try std.json.Stringify.value(.{ .kind = "object" }, .{}, out),
        .callable => try std.json.Stringify.value(.{ .kind = "function" }, .{}, out),
        .bigint => {
            var decimal: [vm.bigint_decimal_capacity]u8 = undefined;
            try std.json.Stringify.value(.{ .kind = "bigint", .value = try state.formatBigInt(output, &decimal) }, .{}, out);
        },
        .number => |v| {
            if (std.math.isFinite(v)) {
                try std.json.Stringify.value(.{ .kind = "number", .value = v }, .{}, out);
            } else {
                try std.json.Stringify.value(.{ .kind = "number", .special = if (std.math.isNan(v)) "NaN" else if (v > 0) "Infinity" else "-Infinity" }, .{}, out);
            }
        },
    }
    try out.writeByte('\n');
    try out.flush();
}
