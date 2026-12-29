const std = @import("std");

pub fn build(b: *std.Build) void {
    _ = @import("browser_build").library(b, .{
        .name = "pdf",
        .uses = &.{ "font", "html", "layout", "render" },
    });
}
