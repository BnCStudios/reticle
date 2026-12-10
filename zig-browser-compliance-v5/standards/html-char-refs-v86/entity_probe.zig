const std = @import("std");
const refs = @import("refs");

pub fn main(init: std.process.Init) !void {
    var inbuf: [4096]u8 = undefined;
    var outbuf: [4096]u8 = undefined;
    var stdin = std.Io.File.stdin().reader(init.io, &inbuf);
    var stdout = std.Io.File.stdout().writer(init.io, &outbuf);
    const allocator = init.arena.allocator();
    const input = try stdin.interface.allocRemaining(allocator, .limited(2 * 1024 * 1024));
    var lines = std.mem.splitScalar(u8, input, '\n');
    while (lines.next()) |line| {
        if (line.len == 0) continue;
        if (line.len < 2 or line[1] != '\t') return error.InvalidInput;
        const mode: refs.Mode = switch (line[0]) {
            'd' => .data,
            'a' => .attribute,
            'r' => .rcdata,
            's' => .raw_text,
            else => return error.InvalidInput,
        };
        const decoded = try refs.decode(allocator, line[2..], mode);
        for (decoded) |c| try stdout.interface.print("{x:0>2}", .{c});
        try stdout.interface.writeByte('\n');
    }
    try stdout.interface.flush();
}
