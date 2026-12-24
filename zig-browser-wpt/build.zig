const std = @import("std");

pub fn build(b: *std.Build) void {
    const lib = @import("browser_build").library(b, .{
        .name = "wpt",
        .uses = &.{ "html", "css", "layout", "svg", "render", "js", "dom_runtime", "storage", "devtools", "engine" },
    });

    const program = b.addExecutable(.{ .name = "zig-browser-wpt", .root_module = b.createModule(.{
        .root_source_file = b.path("src/main.zig"),
        .target = lib.target,
        .optimize = lib.optimize,
        .imports = lib.imports,
    }) });
    b.installArtifact(program);

    const run = b.addRunArtifact(program);
    if (b.option(bool, "json", "Print the scorecard as JSON") orelse false) run.addArg("--json");
    if (b.option(bool, "deterministic", "Leave the benchmarks out of the scorecard") orelse false) run.addArg("--deterministic");
    if (b.option([]const u8, "baseline", "Saved JSON scorecard to compare with")) |path| run.addArgs(&.{ "--baseline", path });
    b.step("run", "Run the authored cases and benchmarks").dependOn(&run.step);

    const regenerate = b.addRunArtifact(program);
    regenerate.addArg("--baseline-json");
    const write = b.addUpdateSourceFiles();
    write.addCopyFileToSource(regenerate.captureStdOut(.{}), "src/baseline_scorecard.json");
    b.step("update-baseline", "Regenerate src/baseline_scorecard.json; fails if any case fails").dependOn(&write.step);

    const verify = b.step("verify-refs", "Check related_upstream blob IDs against pinned WPT and Test262 checkouts");
    const wpt_source = b.option([]const u8, "wpt-source", "WPT checkout for verify-refs");
    const test262_source = b.option([]const u8, "test262-source", "Test262 checkout for verify-refs");
    if (wpt_source != null and test262_source != null) {
        const run_verify = b.addRunArtifact(b.addExecutable(.{ .name = "verify-refs", .root_module = b.createModule(.{
            .root_source_file = b.path("src/verify_refs.zig"),
            .target = lib.target,
            .optimize = lib.optimize,
            .imports = lib.imports,
        }) }));
        run_verify.addArgs(&.{ wpt_source.?, test262_source.? });
        run_verify.has_side_effects = true;
        verify.dependOn(&run_verify.step);
    } else {
        verify.dependOn(&b.addFail("verify-refs requires -Dwpt-source=<dir> and -Dtest262-source=<dir>").step);
    }
}
