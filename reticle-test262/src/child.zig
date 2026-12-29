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

const Files = struct {
    io: std.Io,
    arena: std.mem.Allocator,
    root: []const u8,

    fn read(ctx: *anyopaque, path: []const u8) anyerror![]const u8 {
        const self: *Files = @ptrCast(@alignCast(ctx));
        const full = try std.fs.path.join(self.arena, &.{ self.root, path });
        return std.Io.Dir.cwd().readFileAlloc(self.io, full, self.arena, .limited(16 << 20));
    }
};

pub fn main(init: std.process.Init) !void {
    const arena = init.arena.allocator();
    const args = try init.minimal.args.toSlice(arena);
    if (args.len != 2) return error.ExpectedRequestPath;
    try std.posix.setrlimit(.AS, .{ .cur = max_address_space, .max = max_address_space });
    try std.posix.setrlimit(.STACK, .{ .cur = stack_size, .max = stack_size });

    const text = try std.Io.Dir.cwd().readFileAlloc(init.io, args[1], arena, .limited(64 << 20));
    const request = try std.json.parseFromSliceLeaky(wire.Request, arena, text, .{});
    var files: Files = .{ .io = init.io, .arena = arena, .root = request.root };
    const response = try engine.runWithClock(arena, request, .{ .ctx = &files, .read = Files.read }, .ofComputer(&init.io));

    var buf: [4096]u8 = undefined;
    var stdout = std.Io.File.stdout().writerStreaming(init.io, &buf);
    try std.json.Stringify.value(response, .{}, &stdout.interface);
    try stdout.interface.flush();
}
