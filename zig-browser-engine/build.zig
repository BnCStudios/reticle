const std = @import("std");

pub fn build(b: *std.Build) void {
    const lib = @import("browser_build").library(b, .{
        .name = "engine",
        .uses = &.{ "dom_runtime", "render", "js", "html", "css", "layout", "media", "net", "storage", "devtools" },
        .tests = &.{
            "src/tests.zig",
            "src/tests_modern_dom_css.zig",
            "src/tests_computed_style.zig",
            "src/tests_input.zig",
            "src/tests_dispatch.zig",
            "src/tests_memory.zig",
            "src/tests_dom.zig",
            "src/tests_element_style.zig",
            "src/tests_style_sheets.zig",
            "src/tests_host_objects.zig",
            "src/tests_csp.zig",
            "src/tests_focus.zig",
            "src/tests_document.zig",
        },
    });

    // Other packages also build this one for targets without an operating system.
    if (lib.target.result.os.tag == .freestanding) return;
    const program = b.addExecutable(.{ .name = "zig-browser-engine", .root_module = b.createModule(.{
        .root_source_file = b.path("src/main.zig"),
        .target = lib.target,
        .optimize = lib.optimize,
        .imports = lib.imports,
    }) });
    b.installArtifact(program);
    b.step("run", "Run the command line program").dependOn(&b.addRunArtifact(program).step);
}
