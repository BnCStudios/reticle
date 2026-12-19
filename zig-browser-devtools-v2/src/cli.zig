const std = @import("std");
const devtools = @import("devtools_v2");

const max_script_bytes: usize = 8 * 1024 * 1024;

pub fn main(init: std.process.Init) !void {
    const allocator = init.gpa;
    const io = init.io;

    var script_path: ?[]const u8 = null;
    var args_it = init.minimal.args.iterate();
    _ = args_it.next(); // program name
    if (args_it.next()) |arg| {
        if (!std.mem.eql(u8, arg, "-")) {
            script_path = arg;
        }
    }

    const input_bytes: []u8 = if (script_path) |path|
        try std.Io.Dir.cwd().readFileAlloc(io, path, allocator, .limited(max_script_bytes))
    else blk: {
        var rbuf: [4096]u8 = undefined;
        var reader = std.Io.File.stdin().reader(io, &rbuf);
        break :blk try reader.interface.allocRemaining(allocator, .limited(max_script_bytes));
    };
    defer allocator.free(input_bytes);

    var sess = try devtools.DevToolsSession.init(allocator, .{});
    defer sess.deinit();

    var wbuf: [4096]u8 = undefined;
    var stdout_writer = std.Io.File.stdout().writer(io, &wbuf);

    var lines = std.mem.splitScalar(u8, input_bytes, '\n');
    while (lines.next()) |raw_line| {
        const line = std.mem.trim(u8, raw_line, " \t\r");
        if (line.len == 0) continue;

        const resp = try sess.handleMessage(line);
        defer allocator.free(resp);
        try stdout_writer.interface.writeAll(resp);
        try stdout_writer.interface.writeByte('\n');

        while (sess.events.popFront()) |ev| {
            defer allocator.free(ev);
            try stdout_writer.interface.writeAll(ev);
            try stdout_writer.interface.writeByte('\n');
        }
    }
    try stdout_writer.interface.flush();
}
