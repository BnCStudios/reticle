//! Stands in for an engine process that misbehaves in a chosen way.

const std = @import("std");

pub fn main(init: std.process.Init) !u8 {
    const arena = init.arena.allocator();
    const args = try init.minimal.args.toSlice(arena);
    const request = try std.Io.Dir.cwd().readFileAlloc(init.io, args[1], arena, .limited(1 << 20));
    const stdout = std.Io.File.stdout();
    if (std.mem.indexOf(u8, request, "PANIC") != null) @panic("fixture panic");
    if (std.mem.indexOf(u8, request, "HANG") != null) while (true) try init.io.sleep(.fromSeconds(1), .awake);
    if (std.mem.indexOf(u8, request, "FLOOD") != null) while (true) try stdout.writeStreamingAll(init.io, &@as([4096]u8, @splat('x')));
    if (std.mem.indexOf(u8, request, "GARBAGE") != null) try stdout.writeStreamingAll(init.io, "{\"result\":");
    if (std.mem.indexOf(u8, request, "EXIT") != null) return 3;
    return 0;
}
