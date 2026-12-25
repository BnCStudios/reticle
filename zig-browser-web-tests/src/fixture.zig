//! A small checkout in memory, for the package's own tests.

const std = @import("std");
const Files = @import("web_tests").Files;

pub const Entry = struct { []const u8, []const u8 };

pub const Fixture = struct {
    entries: []const Entry,

    pub fn files(self: *const Fixture) Files {
        return .{ .ctx = @constCast(self), .readFn = read };
    }

    fn read(ctx: *anyopaque, _: std.mem.Allocator, path: []const u8) anyerror!?[]const u8 {
        const self: *const Fixture = @ptrCast(@alignCast(ctx));
        for (self.entries) |entry| if (std.mem.eql(u8, entry[0], path)) return entry[1];
        return null;
    }
};
