//! What the tests install instead of the browser. It repeats its arguments and its input and ends with 7.

const std = @import("std");

pub fn main(init: std.process.Init) !u8 {
    const args = try init.minimal.args.toSlice(init.arena.allocator());
    var buffer: [1024]u8 = undefined;
    var out = std.Io.File.stdout().writerStreaming(init.io, &buffer);
    for (args[1..]) |arg| try out.interface.print("[{s}]", .{arg});
    if (args.len == 2 and std.mem.eql(u8, args[1], "version")) {
        try out.interface.flush();
        return 0;
    }
    var input_buffer: [1024]u8 = undefined;
    var input = std.Io.File.stdin().readerStreaming(init.io, &input_buffer);
    _ = try input.interface.streamRemaining(&out.interface);
    try out.interface.flush();
    return 7;
}
