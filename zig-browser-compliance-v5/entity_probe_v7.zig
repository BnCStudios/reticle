const std = @import("std");
const refs = @import("text_refs");
pub fn main(init: std.process.Init) !void {
    const alloc = init.arena.allocator();
    var ib: [4096]u8 = undefined;
    var infile = std.Io.File.stdin().reader(init.io, &ib);
    const all = try infile.interface.allocRemaining(alloc, .limited(4 * 1024 * 1024));
    const parsed = try std.json.parseFromSlice([]const []const u8, alloc, all, .{});
    const output = try alloc.alloc([2][]const u8, parsed.value.len);
    for (parsed.value, output) |fixture, *pair| pair.* = .{
        try refs.decode(alloc, fixture, .data),
        try refs.decode(alloc, fixture, .attribute),
    };
    var ob: [4096]u8 = undefined;
    var out = std.Io.File.stdout().writer(init.io, &ob);
    try std.json.Stringify.value(output, .{}, &out.interface);
    try out.interface.flush();
}
