const std = @import("std");

pub fn build(b: *std.Build) void {
    const lib = @import("browser_build").library(b, .{
        .name = "devtools",
        .uses = &.{ "html", "css", "layout", "dom_runtime", "render", "js" },
    });

    b.installArtifact(b.addExecutable(.{ .name = "zig-browser-devtools", .root_module = b.createModule(.{
        .root_source_file = b.path("src/cli.zig"),
        .target = lib.target,
        .optimize = lib.optimize,
        .imports = lib.imports,
    }) }));
}
