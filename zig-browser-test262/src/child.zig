//! Engine process: reads one request file, runs it, prints one response.

const std = @import("std");
const wire = @import("test262").wire;
const engine = @import("engine");

/// Stops runaway allocation in one file from exhausting the machine.
const max_address_space = 4 << 30;

/// The usual size of a Linux main thread's stack. It is set here because the
/// inherited limit varies (`zig build` raises it), and with it the depth at
/// which an engine overflows.
const stack_size = 8 << 20;

pub fn main(init: std.process.Init) !void {
    const arena = init.arena.allocator();
    const args = try init.minimal.args.toSlice(arena);
    if (args.len != 2) return error.ExpectedRequestPath;
    try std.posix.setrlimit(.AS, .{ .cur = max_address_space, .max = max_address_space });
    try std.posix.setrlimit(.STACK, .{ .cur = stack_size, .max = stack_size });

    const text = try std.Io.Dir.cwd().readFileAlloc(init.io, args[1], arena, .limited(64 << 20));
    const request = try std.json.parseFromSliceLeaky(wire.Request, arena, text, .{});
    const response = try engine.run(arena, request);

    var buf: [4096]u8 = undefined;
    var stdout = std.Io.File.stdout().writerStreaming(init.io, &buf);
    try std.json.Stringify.value(response, .{}, &stdout.interface);
    try stdout.interface.flush();
}
