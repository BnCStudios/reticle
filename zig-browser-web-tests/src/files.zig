//! Where the runner gets the files of the checkout from.

const std = @import("std");

pub const Files = struct {
    ctx: *anyopaque,
    /// Null when there is no such file.
    readFn: *const fn (ctx: *anyopaque, arena: std.mem.Allocator, path: []const u8) anyerror!?[]const u8,

    /// `path` starts at the root of the checkout, without a slash.
    pub fn read(self: Files, arena: std.mem.Allocator, path: []const u8) !?[]const u8 {
        if (!isInside(path)) return null;
        return self.readFn(self.ctx, arena, path);
    }
};

/// Whether the path stays in the directory it starts from, on every system.
fn isInside(path: []const u8) bool {
    if (path.len == 0 or path[0] == '/' or std.mem.indexOfAny(u8, path, "\\\x00") != null) return false;
    var parts = std.mem.splitScalar(u8, path, '/');
    while (parts.next()) |part| if (std.mem.eql(u8, part, "..")) return false;
    return true;
}
