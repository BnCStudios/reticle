const std = @import("std");

pub fn build(b: *std.Build) void {
    const host = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});

    const source = b.path("src/interaction.zig");
    const host_module = b.createModule(.{
        .root_source_file = source,
        .target = host,
        .optimize = optimize,
    });
    const tests = b.addRunArtifact(b.addTest(.{ .root_module = host_module }));
    const test_core = b.step("test-core", "Run native interaction-state tests");
    test_core.dependOn(&tests.step);

    const wasm_module = b.createModule(.{
        .root_source_file = source,
        .target = b.resolveTargetQuery(.{ .cpu_arch = .wasm32, .os_tag = .freestanding }),
        .optimize = optimize,
    });
    const wasm = b.addExecutable(.{ .name = "interaction", .root_module = wasm_module });
    wasm.entry = .disabled;
    wasm.rdynamic = true;

    const demo = b.step("demo", "Install the local human-and-agent interaction demo");
    b.getInstallStep().dependOn(demo);
    const files = .{
        .{ wasm.getEmittedBin(), "interaction.wasm" },
        .{ b.path("web/index.html"), "index.html" },
        .{ b.path("web/app.mjs"), "app.mjs" },
    };
    inline for (files) |file| {
        const install = b.addInstallFileWithDir(file[0], .{ .custom = "demo" }, file[1]);
        demo.dependOn(&install.step);
    }

    const run_web_tests = b.addSystemCommand(&.{
        "node", "--input-type=module", "-e",
        \\import { spawnSync } from "node:child_process";
        \\const result = spawnSync(process.execPath, [
        \\  "--test", "test/wasm.test.mjs", "test/host.test.mjs",
        \\], { env: { ...process.env, INTERACTION_WASM: process.argv[1] }, stdio: "inherit" });
        \\if (result.error) throw result.error;
        \\process.exit(result.status ?? 1);
        ,
    });
    run_web_tests.setCwd(b.path("."));
    run_web_tests.addArtifactArg(wasm);
    const test_web = b.step("test-web", "Run the controller and WASM integration tests with Node");
    test_web.dependOn(&run_web_tests.step);

    const portable_inputs = b.addWriteFiles();
    inline for (files) |file| _ = portable_inputs.addCopyFile(file[0], file[1]);
    const package = b.addSystemCommand(&.{ "python3", "-B" });
    package.addFileArg(b.path("tools/package_demo.py"));
    package.addDirectoryArg(portable_inputs.getDirectory());
    const portable_file = package.addOutputFileArg("volunteer-demo.html");
    const install_portable = b.addInstallFileWithDir(
        portable_file,
        .prefix,
        "volunteer-demo.html",
    );
    b.step("portable", "Install the self-contained offline HTML demo")
        .dependOn(&install_portable.step);

    const smoke_portable = b.addSystemCommand(&.{"node"});
    smoke_portable.addFileArg(b.path("tools/smoke_portable.mjs"));
    smoke_portable.addFileArg(portable_file);

    const run_package_tests = b.addSystemCommand(&.{
        "python3", "-B", "-m", "unittest", "discover", "-s", "tools",
    });
    run_package_tests.setCwd(b.path("."));
    const test_package = b.step("test-package", "Test the standalone HTML packager");
    test_package.dependOn(&run_package_tests.step);
    test_package.dependOn(&smoke_portable.step);

    const audit_map = b.addSystemCommand(&.{
        "node", "--input-type=module", "-e",
        \\import { readdirSync, readFileSync } from "node:fs";
        \\const targetByDirectory = {
        \\  src: "test-core", test: "test-web", web: "test-web", tools: "test-package",
        \\};
        \\for (const [directory, target] of Object.entries(targetByDirectory)) {
        \\  for (const file of readdirSync(directory, { recursive: true, withFileTypes: true })
        \\      .filter(entry => entry.isFile() && /\.(zig|html|mjs|py)$/.test(entry.name))
        \\      .map(entry => `${entry.parentPath}/${entry.name}`).sort()) {
        \\    const lines = readFileSync(file, "utf8").trimEnd().split("\n").length;
        \\    console.log(`${file} -> zig build ${target} (${lines} lines)`);
        \\  }
        \\}
        ,
    });
    audit_map.setCwd(b.path("."));
    b.step("audit-map", "Print the live source-to-test map").dependOn(&audit_map.step);

    const test_all = b.step("test", "Run interaction tests");
    test_all.dependOn(test_core);
    test_all.dependOn(test_web);
    test_all.dependOn(test_package);
    const fmt = b.addFmt(.{
        .paths = &.{ b.path("build.zig"), b.path("build.zig.zon"), b.path("src") },
        .check = true,
    });
    const boundaries = b.step("audit-boundaries", "Check formatting and compile the freestanding WASM boundary");
    boundaries.dependOn(&fmt.step);
    boundaries.dependOn(&wasm.step);
    const audit = b.step("audit", "Run tests, check formatting, and build the WASM demo");
    audit.dependOn(test_all);
    audit.dependOn(boundaries);
    audit.dependOn(demo);
}
