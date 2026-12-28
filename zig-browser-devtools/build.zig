const std = @import("std");

pub fn build(b: *std.Build) void {
    _ = @import("browser_build").library(b, .{
        .name = "devtools",
        .uses = &.{ "html", "css", "layout", "dom_runtime", "render", "js" },
    });
}
