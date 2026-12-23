const std = @import("std");

const Import = std.Build.Module.Import;

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    const checkout = b.option([]const u8, "test262", "Absolute path of an unmodified checkout of the pinned Test262 commit");
    const chrome = b.option([]const u8, "chrome", "Absolute path of the pinned Chrome headless-shell executable");
    const out = b.option([]const u8, "out", "Absolute path of the NDJSON report to write");
    const slice = b.option([]const u8, "slice", "bigint (default) or all of test/language and test/built-ins") orelse "bigint";
    const filter = b.option([]const u8, "filter", "Run only paths that start with this text") orelse "";
    const jobs = b.option(usize, "jobs", "Files to run at once (default 2)") orelse 2;
    const deadline = b.option(usize, "deadline-ms", "Wall time allowed per file, variant and target (default 20000)") orelse 20_000;
    const elsewhere = b.option([]const u8, "engines", "Absolute path of another checkout of this repository to take the engine sources from");
    const engines: std.Build.LazyPath = if (elsewhere) |path| .{ .cwd_relative = path } else b.path("..");

    const core: Import = .{ .name = "test262", .module = b.createModule(.{
        .root_source_file = b.path("src/root.zig"),
        .target = target,
        .optimize = optimize,
    }) };

    var children: [2]*std.Build.Step.Compile = undefined;
    var adapters: [2]*std.Build.Module = undefined;
    inline for (.{ "v2", "v4" }, .{ "js_v2", "js_v4" }, .{ "zig-browser-js-v2/src/root.zig", "zig-browser-js-core-v4/src/vm.zig" }, 0..) |name, import, source, i| {
        const engine = b.createModule(.{
            .root_source_file = engines.path(b, source),
            .target = target,
            .optimize = optimize,
        });
        adapters[i] = b.createModule(.{
            .root_source_file = b.path("src/engine_" ++ name ++ ".zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{ core, .{ .name = import, .module = engine } },
        });
        children[i] = b.addExecutable(.{ .name = "test262-" ++ name, .root_module = b.createModule(.{
            .root_source_file = b.path("src/child.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{ core, .{ .name = "engine", .module = adapters[i] } },
        }) });
        b.installArtifact(children[i]);
    }
    const runner = b.addExecutable(.{ .name = "test262", .root_module = b.createModule(.{
        .root_source_file = b.path("src/main.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{core},
    }) });
    b.installArtifact(runner);

    const run_step = b.step("test262", "Run original Test262 files on both engines and Chrome (-Dtest262, -Dchrome, -Dout)");
    if (isAbsolute(checkout) and isAbsolute(chrome) and isAbsolute(out)) {
        const run = b.addRunArtifact(runner);
        run.addArgs(&.{ "--test262", checkout.?, "--chrome", chrome.?, "--out", out.?, "--slice", slice, "--filter", filter });
        run.addArgs(&.{ "--jobs", b.fmt("{d}", .{jobs}), "--deadline-ms", b.fmt("{d}", .{deadline}) });
        run.addArg("--engines");
        run.addDirectoryArg(engines);
        run.addArg("--v2");
        run.addArtifactArg(children[0]);
        run.addArg("--v4");
        run.addArtifactArg(children[1]);
        run.stdio = .inherit;
        run.has_side_effects = true;
        run_step.dependOn(&run.step);
    } else {
        run_step.dependOn(&b.addFail("Supply absolute -Dtest262, -Dchrome and -Dout").step);
    }

    const fixture = b.addExecutable(.{ .name = "test262-fixture", .root_module = b.createModule(.{
        .root_source_file = b.path("src/fixture_child.zig"),
        .target = target,
        .optimize = optimize,
    }) });
    const paths = b.addOptions();
    paths.addOptionPath("fixture", fixture.getEmittedBin());
    paths.addOptionPath("v2", children[0].getEmittedBin());
    paths.addOptionPath("v4", children[1].getEmittedBin());

    const test_step = b.step("test", "Run the runner's own tests; no checkout, browser or network");
    inline for (.{ "src/tests.zig", "src/engine_tests.zig" }, .{
        &[_]Import{core},
        &[_]Import{ core, .{ .name = "engine_v2", .module = adapters[0] }, .{ .name = "engine_v4", .module = adapters[1] }, .{ .name = "paths", .module = paths.createModule() } },
    }) |file, imports| {
        const tests = b.addTest(.{ .root_module = b.createModule(.{
            .root_source_file = b.path(file),
            .target = target,
            .optimize = optimize,
            .imports = imports,
        }) });
        test_step.dependOn(&b.addRunArtifact(tests).step);
    }

    const fmt_check = b.addFmt(.{ .paths = &.{ b.path("build.zig"), b.path("build.zig.zon"), b.path("src") }, .check = true });
    b.step("fmt-check", "Check Zig formatting").dependOn(&fmt_check.step);
}

fn isAbsolute(path: ?[]const u8) bool {
    return if (path) |p| std.fs.path.isAbsolute(p) else false;
}
