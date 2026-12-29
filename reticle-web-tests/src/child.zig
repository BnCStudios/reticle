//! Our engine's process: reads one test, runs it, prints the result.

const std = @import("std");
const web_tests = @import("web_tests");
const engine_mod = @import("engine");
const page = @import("page.zig");
const spawn = @import("spawn.zig");
const Disk = @import("disk.zig").Disk;

/// Stops runaway allocation in one test from exhausting the machine.
const max_address_space = 1 << 30;

/// Ends a test that computes for too long. Unlike the time on a clock, this
/// hardly depends on what else the machine does.
const max_cpu_seconds = 30;

/// The usual size of a Linux main thread's stack. The inherited limit varies,
/// and with it the depth at which an engine overflows.
const stack_size = 8 << 20;

pub const Request = struct {
    checkout: []const u8,
    it: web_tests.plan.Test,
};

pub fn main(init: std.process.Init) !void {
    const arena = init.arena.allocator();
    const args = try init.minimal.args.toSlice(arena);
    if (args.len != 2) return error.ExpectedRequestPath;
    try std.posix.setrlimit(.AS, .{ .cur = max_address_space, .max = max_address_space });
    try spawn.limitComputing(max_cpu_seconds);
    try std.posix.setrlimit(.STACK, .{ .cur = stack_size, .max = stack_size });

    const text = try std.Io.Dir.cwd().readFileAlloc(init.io, args[1], arena, .limited(16 << 20));
    const request = try std.json.parseFromSliceLeaky(Request, arena, text, .{});
    var disk: Disk = .{ .io = init.io, .root = request.checkout };

    const fonts = try engine_mod.InstalledFonts.create(init.gpa, init.io);
    defer fonts.destroy();
    // Many tests need this font and expect it to be installed.
    try fonts.library.addBytes(try disk.files().read(arena, "fonts/Ahem.ttf") orelse return error.MissingAhem);
    var host: page.Host = .{ .gpa = init.gpa, .arena = arena, .files = disk.files(), .fonts = &fonts.library };
    const record = try host.run(request.it);

    var buf: [64 << 10]u8 = undefined;
    var stdout = std.Io.File.stdout().writerStreaming(init.io, &buf);
    try record.write(&stdout.interface);
    try stdout.interface.flush();
}
