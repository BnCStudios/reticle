const std = @import("std");

const dom_path = "../zig-headless/src/dom.zig";
const wasm_name = "live-form.wasm";

fn formModule(
    b: *std.Build,
    target: std.Build.ResolvedTarget,
    optimize: std.builtin.OptimizeMode,
) *std.Build.Module {
    const form = b.createModule(.{
        .root_source_file = b.path("src/live_form.zig"),
        .target = target,
        .optimize = optimize,
    });
    const dom = b.createModule(.{
        .root_source_file = b.path(dom_path),
        .target = target,
        .optimize = optimize,
    });
    form.addImport("dom", dom);
    return form;
}

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    const core_tests = b.addRunArtifact(b.addTest(.{
        .root_module = formModule(b, target, optimize),
    }));
    const test_core = b.step("test-core", "Run the native page and interaction tests");
    test_core.dependOn(&core_tests.step);

    const cli = b.addExecutable(.{
        .name = "zig-live-form",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/frame_cli.zig"),
            .target = target,
            .optimize = optimize,
        }),
    });
    cli.root_module.addImport("live_form", formModule(b, target, optimize));
    const install_cli = b.addInstallArtifact(cli, .{});
    b.step("cli", "Install the native read-only snapshot CLI").dependOn(&install_cli.step);
    b.getInstallStep().dependOn(&install_cli.step);

    const snapshot = b.addRunArtifact(cli);
    snapshot.addArg("snapshot");
    snapshot.setStdIn(.{ .bytes = "<button>A</button>" });
    snapshot.expectStdOutEqual(
        \\{"schema":1,"generation":1,"nodes":[{"kind":"root","parent":null,"text":"","action":null,"disabled":false},{"kind":"button","parent":0,"text":"A","action":2,"disabled":false}]}
        ++ "\n",
    );
    const rejected_snapshot = b.addRunArtifact(cli);
    rejected_snapshot.addArg("snapshot");
    rejected_snapshot.setStdIn(.{ .bytes = "<button>" });
    rejected_snapshot.expectExitCode(1);
    rejected_snapshot.expectStdOutEqual("");
    rejected_snapshot.expectStdErrEqual("zig-live-form: DocumentRejected\n");

    const test_cli = b.step("test-cli", "Check native snapshot JSON and rejected input");
    test_cli.dependOn(&snapshot.step);
    test_cli.dependOn(&rejected_snapshot.step);

    const wasm_target = b.resolveTargetQuery(.{ .cpu_arch = .wasm32, .os_tag = .freestanding });
    const wasm = b.addExecutable(.{
        .name = "live-form",
        .root_module = formModule(b, wasm_target, .ReleaseSmall),
    });
    wasm.entry = .disabled;
    wasm.rdynamic = true;

    const files = .{
        .{ wasm.getEmittedBin(), wasm_name },
        .{ b.path("web/index.html"), "index.html" },
        .{ b.path("web/app.mjs"), "app.mjs" },
    };
    const demo = b.step("demo", "Install the human-and-agent form demo");
    b.getInstallStep().dependOn(demo);
    inline for (files) |file| {
        const install = b.addInstallFileWithDir(file[0], .{ .custom = "demo" }, file[1]);
        demo.dependOn(&install.step);
    }

    const run_web_tests = b.addSystemCommand(&.{
        "node", "--input-type=module", "-e",
        \\import { spawnSync } from "node:child_process";
        \\const result = spawnSync(process.execPath, [
        \\  "--test", "test/wasm.test.mjs", "test/host.test.mjs",
        \\], { env: { ...process.env, LIVE_FORM_WASM: process.argv[1] }, stdio: "inherit" });
        \\if (result.error) throw result.error;
        \\process.exit(result.status ?? 1);
        ,
    });
    run_web_tests.setCwd(b.path("."));
    run_web_tests.addArtifactArg(wasm);
    const test_web = b.step("test-web", "Run the WASM and page integration tests");
    test_web.dependOn(&run_web_tests.step);

    const portable_inputs = b.addWriteFiles();
    inline for (files) |file| _ = portable_inputs.addCopyFile(file[0], file[1]);
    const package = b.addSystemCommand(&.{ "python3", "-B" });
    package.addFileArg(b.path("tools/package_demo.py"));
    package.addDirectoryArg(portable_inputs.getDirectory());
    const portable_file = package.addOutputFileArg("volunteer-live-form.html");
    const install_portable = b.addInstallFileWithDir(portable_file, .prefix, "volunteer-live-form.html");
    b.step("portable", "Install the single-file offline HTML demo")
        .dependOn(&install_portable.step);

    const smoke_portable = b.addSystemCommand(&.{"node"});
    smoke_portable.addFileArg(b.path("tools/smoke_portable.mjs"));
    smoke_portable.addFileArg(portable_file);

    const package_unit_tests = b.addSystemCommand(&.{
        "python3", "-B", "-m", "unittest", "discover", "-s", "tools", "-p", "test_package_demo.py",
    });
    package_unit_tests.setCwd(b.path("."));
    const test_package = b.step("test-package", "Test and exercise packaging on the actual demo");
    test_package.dependOn(&package_unit_tests.step);
    test_package.dependOn(&smoke_portable.step);

    const map = b.addSystemCommand(&.{
        "node", "--input-type=module", "-e",
        \\import { readdirSync, readFileSync } from "node:fs";
        \\const targets = { src: "test-core", web: "test-web", test: "test-web", tools: "test-package" };
        \\const sharedDom = process.argv[1];
        \\function show(file, target) {
        \\  const text = readFileSync(file, "utf8");
        \\  const lines = text ? text.trimEnd().split("\n").length : 0;
        \\  console.log(`${file} -> zig build ${file === "src/frame_cli.zig" ? "test-cli" : target} (${lines} lines)`);
        \\}
        \\show(sharedDom, "test-core");
        \\for (const [directory, target] of Object.entries(targets)) {
        \\  for (const file of readdirSync(directory, { recursive: true, withFileTypes: true })
        \\      .filter(entry => entry.isFile() && /\.(zig|html|mjs|py)$/.test(entry.name))
        \\      .map(entry => `${entry.parentPath}/${entry.name}`).sort()) show(file, target);
        \\}
        ,
    });
    map.setCwd(b.path("."));
    map.addArg(dom_path);
    b.step("audit-map", "Print the live source-to-test map").dependOn(&map.step);

    const test_all = b.step("test", "Run core, web, and packaging tests");
    test_all.dependOn(test_core);
    test_all.dependOn(test_cli);
    test_all.dependOn(test_web);
    test_all.dependOn(test_package);

    const fmt = b.addFmt(.{
        .paths = &.{ b.path("build.zig"), b.path("build.zig.zon"), b.path("src") },
        .check = true,
    });
    const boundaries = b.step("audit-boundaries", "Check formatting and compile the freestanding boundary");
    boundaries.dependOn(&fmt.step);
    boundaries.dependOn(&wasm.step);
    const audit = b.step("audit", "Run checks and install the demo");
    audit.dependOn(test_all);
    audit.dependOn(boundaries);
    audit.dependOn(demo);
    audit.dependOn(&install_cli.step);
}
