//! The checkout on disk.

const std = @import("std");
const Files = @import("web_tests").Files;

pub const Disk = struct {
    io: std.Io,
    root: []const u8,

    pub fn files(self: *Disk) Files {
        return .{ .ctx = self, .readFn = read };
    }

    fn read(ctx: *anyopaque, arena: std.mem.Allocator, path: []const u8) anyerror!?[]const u8 {
        const self: *Disk = @ptrCast(@alignCast(ctx));
        const full = try std.fs.path.join(arena, &.{ self.root, path });
        return std.Io.Dir.cwd().readFileAlloc(self.io, full, arena, .limited(64 << 20)) catch |err| switch (err) {
            error.FileNotFound, error.IsDir, error.NotDir, error.NameTooLong, error.BadPathName => null,
            else => err,
        };
    }
};
