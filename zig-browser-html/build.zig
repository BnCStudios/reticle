const std = @import("std");

pub fn build(b: *std.Build) void {
    _ = @import("browser_build").library(b, .{ .name = "html", .tests = &.{ "src/root.zig", "src/tests.zig", "src/fragment_tests.zig", "src/open_parser_tests.zig" } });
}
