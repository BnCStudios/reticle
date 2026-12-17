const std = @import("std");
const scoreboard = @import("scoreboard");

pub fn main(init: std.process.Init) !void {
    var buffer: [4096]u8 = undefined;
    var stdout = std.Io.File.stdout().writer(init.io, &buffer);
    try scoreboard.writeJsonReport(&stdout.interface, scoreboard.head_commit, &scoreboard.exact_head_matrix);
    try stdout.interface.flush();
}

test "main references exact head commit" {
    try std.testing.expectEqual(@as(usize, 40), scoreboard.head_commit.len);
}
