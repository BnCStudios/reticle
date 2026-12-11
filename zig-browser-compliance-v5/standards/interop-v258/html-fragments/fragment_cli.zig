const std = @import("std");
const parser = @import("tree");

pub fn main(init: std.process.Init) !void {
    const allocator = init.arena.allocator();
    const args = try init.minimal.args.toSlice(allocator);
    if (args.len != 4 or !std.mem.eql(u8, args[1], "snapshot-fragment") or !std.mem.eql(u8, args[2], "html"))
        return error.BadArguments;
    var input_buf: [4096]u8 = undefined;
    var input = std.Io.File.stdin().reader(init.io, &input_buf);
    const source = try input.interface.allocRemaining(allocator, .limited(4096));
    var output_buf: [4096]u8 = undefined;
    var output = std.Io.File.stdout().writer(init.io, &output_buf);
    const out = &output.interface;
    const rows = try parser.parseFragmentDom(allocator, source, .{ .nodes = 4096, .depth = 128 }, .{.local_name = args[3]});
    try std.json.Stringify.value(.{ .schema = 2, .nodes = rows }, .{}, out);
    try out.writeByte('\n');
    try out.flush();
}
