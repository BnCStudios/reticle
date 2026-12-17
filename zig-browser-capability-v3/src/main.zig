const std = @import("std");
const boundary = @import("boundary");

const CliError = error{InvalidCommand};

pub fn main(init: std.process.Init) u8 {
    run(init) catch |err| {
        var buffer: [256]u8 = undefined;
        var stderr = std.Io.File.stderr().writer(init.io, &buffer);
        if (err == error.InvalidCommand) {
            stderr.interface.writeAll("usage: zig-browser-capability demo\n") catch {};
        } else {
            stderr.interface.print("zig-browser-capability: {s}\n", .{@errorName(err)}) catch {};
        }
        stderr.interface.flush() catch {};
        return if (err == error.InvalidCommand) 2 else 1;
    };
    return 0;
}

fn run(init: std.process.Init) !void {
    const args = try init.minimal.args.toSlice(init.arena.allocator());
    if (args.len != 2 or !std.mem.eql(u8, args[1], "demo")) return error.InvalidCommand;
    const report = try boundary.runSyntheticDemo();
    var buffer: [1024]u8 = undefined;
    var stdout = std.Io.File.stdout().writer(init.io, &buffer);
    try std.json.Stringify.value(report, .{}, &stdout.interface);
    try stdout.interface.writeByte('\n');
    try stdout.interface.flush();
}
