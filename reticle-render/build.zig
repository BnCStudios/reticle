const std = @import("std");

pub fn build(b: *std.Build) void {
    _ = @import("browser_build").library(b, .{
        .name = "render",
        .uses = &.{ "html", "css", "font", "layout", "media", "svg" },
        .tests = &.{ "src/tests.zig", "src/box_tests.zig", "src/outline_svg_tests.zig", "src/color_scheme_tests.zig" },
    });
}
