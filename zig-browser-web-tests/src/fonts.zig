//! What fontconfig reads for Chrome: the installed fonts and one directory more.

const std = @import("std");
const markup = @import("markup.zig");

/// `directory` has to be absolute.
pub fn configuration(arena: std.mem.Allocator, directory: []const u8) ![]const u8 {
    std.debug.assert(std.fs.path.isAbsolute(directory));
    return std.fmt.allocPrint(arena,
        \\<?xml version="1.0"?>
        \\<!DOCTYPE fontconfig SYSTEM "fonts.dtd">
        \\<fontconfig>
        \\<include>/etc/fonts/fonts.conf</include>
        \\<dir>{s}</dir>
        \\</fontconfig>
        \\
    , .{try markup.escape(arena, directory)});
}
