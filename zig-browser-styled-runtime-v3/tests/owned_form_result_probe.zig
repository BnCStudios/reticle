//! Test-only consumer of the same pinned loopback result transport.
const std = @import("std");
const transport = @import("transport");

const page = "<!doctype html><p>Result returned</p>";
const request_path = "/results?q=caf%C3%A9+%26+tea%2B%3F&go=search";

pub fn main(init: std.process.Init) u8 {
    run(init) catch |err| {
        var buffer: [128]u8 = undefined;
        var writer = std.Io.File.stderr().writer(init.io, &buffer);
        writer.interface.print("{s}\n", .{@errorName(err)}) catch return 2;
        writer.interface.flush() catch return 2;
        return 1;
    };
    return 0;
}

fn run(init: std.process.Init) !void {
    const args = try init.minimal.args.toSlice(init.arena.allocator());
    if (args.len != 3) return error.ProbeArgument;
    const port = try std.fmt.parseInt(u16, args[1], 10);
    const blank = std.mem.eql(u8, args[2], "blank");
    const unlisted = std.mem.eql(u8, args[2], "unlisted");
    var digest: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(page, &digest, .{});
    var body: [1024]u8 = undefined;
    const result = try transport.fetchOwnedFormResultAt(init.io, port, .{
        .action_path = "/results",
        .field = .{ .name = "q", .value = if (blank) "" else if (unlisted) "elsewhere" else "café & tea+?" },
        .required = true,
        .submitter = .{ .name = "go", .value = "search" },
        .allowed_exact_target = request_path,
        .response_sha256 = digest,
    }, &body);
    var stdout_buf: [256]u8 = undefined;
    var stdout = std.Io.File.stdout().writer(init.io, &stdout_buf);
    try stdout.interface.writeAll(result.body);
    try stdout.interface.flush();
}
