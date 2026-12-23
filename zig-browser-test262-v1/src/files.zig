//! File access of the runner that has to hold up when something goes wrong.

const std = @import("std");
const Entry = @import("test262").checkout.Entry;

/// Content of one file of the checkout, compared with the pinned tree.
pub fn readVerified(arena: std.mem.Allocator, io: std.Io, root: []const u8, entry: Entry) ![]const u8 {
    const path = try std.fs.path.join(arena, &.{ root, entry.path });
    const text: ?[]const u8 = std.Io.Dir.cwd().readFileAlloc(io, path, arena, .limited(16 << 20)) catch |err| switch (err) {
        error.FileNotFound => null,
        else => |e| return e,
    };
    try entry.verify(text);
    return text.?;
}

/// Creates `path`, calls `body(context)` and removes `path` on every return.
pub fn withScratch(io: std.Io, path: []const u8, context: anytype, comptime body: fn (@TypeOf(context)) anyerror!void) !void {
    try std.Io.Dir.cwd().createDir(io, path, .default_dir);
    defer removeTree(io, path);
    try body(context);
}

fn removeTree(io: std.Io, path: []const u8) void {
    // Browser helpers may still be writing for a moment after the main exit.
    for (0..50) |_| {
        std.Io.Dir.cwd().deleteTree(io, path) catch {
            io.sleep(.fromMilliseconds(100), .awake) catch return;
            continue;
        };
        return;
    }
    std.debug.print("could not remove {s}\n", .{path});
}
