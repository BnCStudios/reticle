const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    const dom = b.createModule(.{ .root_source_file = b.path("../zig-headless/src/dom.zig"), .target = target, .optimize = optimize });
    const layout = b.createModule(.{ .root_source_file = b.path("../zig-browser-layout/layout.zig"), .target = target, .optimize = optimize });
    const cascade = b.createModule(.{ .root_source_file = b.path("../zig-browser-style/src/cascade.zig"), .target = target, .optimize = optimize });
    const vm = b.createModule(.{ .root_source_file = b.path("../zig-browser-js-core-v4/src/vm.zig"), .target = target, .optimize = optimize });
    const events = b.createModule(.{ .root_source_file = b.path("../zig-browser-native-events-v4/src/events.zig"), .target = target, .optimize = optimize });
    const intake = b.createModule(.{ .root_source_file = b.path("../zig-browser-css-intake/src/intake.zig"), .target = target, .optimize = optimize });
    intake.addImport("dom", dom);
    intake.addImport("cascade", cascade);
    intake.addImport("layout", layout);
    const font_contract = b.createModule(.{
        .root_source_file = b.path("../zig-browser-style/src/browser_font_contract.zig"),
        .target = target,
        .optimize = optimize,
    });
    inline for (.{ "cascade", "layout" }) |dependency| {
        font_contract.addImport(dependency, intake.import_table.get(dependency).?);
    }
    intake.addImport("browser_font_contract", font_contract);
    const core = b.createModule(.{ .root_source_file = b.path("src/page.zig"), .target = target, .optimize = optimize });
    core.addImport("dom", dom);
    core.addImport("layout", layout);
    core.addImport("intake", intake);
    core.addImport("vm", vm);
    core.addImport("events", events);
    core.addAnonymousImport("parity_fixture", .{ .root_source_file = b.path("fixtures/parity.html") });
    const self_hosted = b.option(bool, "self-hosted-native", "Use Zig's self-hosted backend for native CLI and test builds") orelse false;
    if (self_hosted) refuseSelfHosted(b, "self-hosted-native");
    const backend: ?bool = if (self_hosted) false else null;
    // The CLI and the two test programs each compile the whole page. One takes
    // 3.3 GB in an optimized build and 0.4 GB in Debug. Zig starts only as many
    // together as fit in `--maxrss`, or in the machine's memory without it;
    // `-jN` alone allows N + 1.
    const compile_rss: u64 = if (optimize == .debug) 1_000_000_000 else 4_000_000_000;
    const cli = b.addExecutable(.{
        .name = "zig-js-page",
        .max_rss = compile_rss,
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/cli.zig"),
            .target = target,
            .optimize = optimize,
            .strip = if (self_hosted) true else null,
        }),
        .use_llvm = backend,
        .use_lld = backend,
    });
    cli.root_module.addImport("page", core);
    b.installArtifact(cli);
    const sinebar_dep = b.dependency("sinebar", .{ .target = target, .optimize = optimize });
    const replay_mod = b.createModule(.{
        .root_source_file = b.path("src/replay.zig"),
        .target = target,
        .optimize = optimize,
    });
    replay_mod.addImport("page", core);
    replay_mod.addImport("sinebar", sinebar_dep.module("sinebar"));
    replay_mod.addAnonymousImport("parity_fixture", .{ .root_source_file = b.path("fixtures/parity.html") });
    replay_mod.addAnonymousImport("confirm_fixture", .{ .root_source_file = b.path("fixtures/confirm.html") });
    const replay_tests = b.addRunArtifact(b.addTest(.{ .root_module = replay_mod, .max_rss = compile_rss, .use_llvm = backend, .use_lld = backend }));
    const cli_tests = b.addSystemCommand(&.{ "python3", "-B", "test/test_cli.py" });
    cli_tests.addArtifactArg(cli);
    const native = b.addRunArtifact(b.addTest(.{ .root_module = core, .max_rss = compile_rss, .use_llvm = backend, .use_lld = backend }));
    const fmt = b.addFmt(.{ .paths = &.{ b.path("src"), b.path("build.zig") }, .check = true });
    const tests = b.step("test", "Run native, Sinebar replay, and actual CLI tests");
    const audit = b.step("audit", "Run the tests and check formatting");
    audit.dependOn(&fmt.step);
    audit.dependOn(tests);
    tests.dependOn(&cli_tests.step);
    tests.dependOn(&native.step);
    tests.dependOn(&replay_tests.step);
}

/// Zig 0.17.1's self-hosted backend never finishes on aarch64-macos, and its
/// memory grows until the machine fails.
fn refuseSelfHosted(b: *std.Build, option: []const u8) void {
    const host = b.graph.host.result;
    if (host.cpu.arch == .aarch64 and host.os.tag == .macos)
        std.process.fatal("-D{s} is refused on aarch64-macos: Zig 0.17.1's self-hosted backend never finishes there", .{option});
}
