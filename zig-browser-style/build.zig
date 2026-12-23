const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    const self_hosted_tests = b.option(bool, "self-hosted-tests", "Use Zig's self-hosted backend for native package tests") orelse false;
    if (self_hosted_tests) refuseSelfHosted(b, "self-hosted-tests");
    const test_backend: ?bool = if (self_hosted_tests) false else null;

    const source = b.path("src/cascade.zig");
    const module = b.addModule("cascade", .{ .root_source_file = source, .target = target, .optimize = optimize });
    const run = b.addRunArtifact(b.addTest(.{ .use_llvm = test_backend, .use_lld = test_backend, .root_module = module }));
    const tests = b.step("test-cascade", "Test CSS subset syntax, cascade, and enforced bounds");
    tests.dependOn(&run.step);
    const grayscale_module = b.createModule(.{ .root_source_file = b.path("src/grayscale_cascade_test.zig"), .target = target, .optimize = optimize });
    const grayscale = b.addRunArtifact(b.addTest(.{ .use_llvm = test_backend, .use_lld = test_backend, .root_module = grayscale_module }));
    b.step("test-neutral-grayscale", "Verify typed grayscale resolution without widening linked admission").dependOn(&grayscale.step);
    tests.dependOn(&grayscale.step);
    const cssom_module = b.createModule(.{ .root_source_file = b.path("src/cssom_values.zig"), .target = target, .optimize = optimize });
    const ring_module = b.createModule(.{ .root_source_file = b.path("src/ring_shadow_stack.zig"), .target = target, .optimize = optimize });
    const ring = b.addRunArtifact(b.addTest(.{ .use_llvm = test_backend, .use_lld = test_backend, .root_module = ring_module }));
    b.step("test-ring-shadow-stack", "Test the reconciled bounded Gemini ring parser").dependOn(&ring.step);
    tests.dependOn(&ring.step);
    const cssom_unit = b.addRunArtifact(b.addTest(.{ .use_llvm = test_backend, .use_lld = test_backend, .root_module = cssom_module }));
    b.step("test-cssom", "Test specified CSSOM syntax and canonical serialization").dependOn(&cssom_unit.step);
    tests.dependOn(&cssom_unit.step);
    const cssom_probe = b.addExecutable(.{ .name = "zig-cssom-probe", .root_module = b.createModule(.{
        .root_source_file = b.path("src/cssom_probe.zig"),
        .target = target,
        .optimize = optimize,
    }) });
    cssom_probe.root_module.addImport("cascade", module);
    b.step("cssom-probe", "Build the bounded specified-value CSSOM probe").dependOn(&b.addInstallArtifact(cssom_probe, .{}).step);
    const cssom_state = b.step("test-cssom-state", "Verify native CSSOM token and declaration transactions");
    inline for (.{ "cssom_tokens", "cssom_declarations" }) |unit| {
        const unit_module = b.createModule(.{ .root_source_file = b.path("src/" ++ unit ++ ".zig"), .target = target, .optimize = optimize });
        cssom_state.dependOn(&b.addRunArtifact(b.addTest(.{ .use_llvm = test_backend, .use_lld = test_backend, .root_module = unit_module })).step);
    }
    tests.dependOn(cssom_state);
    const border_integration = b.addRunArtifact(b.addTest(.{
        .use_llvm = test_backend,
        .use_lld = test_backend,
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/border_integration_proof.zig"),
            .target = target,
            .optimize = optimize,
        }),
        .filters = &.{ "logical shorthand removal", "cssText ", "computed shorthand exposes" },
    }));
    b.step("test-cssom-border-integration", "Verify native CSSOM border shorthand state and cascade").dependOn(&border_integration.step);
    tests.dependOn(&border_integration.step);
    const cssom_state_probe = b.addExecutable(.{
        .name = "zig-cssom-state-probe",
        .root_module = b.createModule(.{ .root_source_file = b.path("src/cssom_tokens_probe.zig"), .target = target, .optimize = optimize }),
    });
    b.step("cssom-state-probe", "Build the native CSSOM token and declaration probe").dependOn(&b.addInstallArtifact(cssom_state_probe, .{}).step);
    const typed_numeric = b.addModule("cssom_typed_numeric", .{
        .root_source_file = b.path("src/cssom_typed_numeric.zig"),
        .target = target,
        .optimize = optimize,
    });
    const typed_tests = b.addRunArtifact(b.addTest(.{ .use_llvm = test_backend, .use_lld = test_backend, .root_module = typed_numeric }));
    const typed_parse_tests = b.addRunArtifact(b.addTest(.{ .use_llvm = test_backend, .use_lld = test_backend, .root_module = b.createModule(.{
        .root_source_file = b.path("src/cssom_typed_numeric_parser.zig"),
        .target = target,
        .optimize = optimize,
    }) }));
    const typed_test_step = b.step("test-cssom-typed-numeric", "Verify bounded CSS Typed OM numeric objects and grammar");
    typed_test_step.dependOn(&typed_tests.step);
    typed_test_step.dependOn(&typed_parse_tests.step);
    tests.dependOn(typed_test_step);
    const typed_probe = b.addExecutable(.{
        .name = "zig-cssom-typed-numeric-probe",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/cssom_typed_numeric_probe.zig"),
            .target = target,
            .optimize = optimize,
        }),
    });
    b.step("cssom-typed-numeric-probe", "Build the native CSS Typed OM numeric probe").dependOn(&b.addInstallArtifact(typed_probe, .{}).step);
    const cssom_grid_tracks = b.createModule(.{
        .root_source_file = b.path("../zig-browser-layout/grid_tracks.zig"),
        .target = target,
        .optimize = optimize,
    });
    const comp_mod = b.createModule(.{ .root_source_file = b.path("src/cssom_computed.zig"), .target = target, .optimize = optimize });
    comp_mod.addImport("grid_tracks", cssom_grid_tracks);
    const comp_tests = b.addRunArtifact(b.addTest(.{ .use_llvm = test_backend, .use_lld = test_backend, .root_module = comp_mod }));
    b.step("test-cssom-computed", "Verify bounded computed style semantics").dependOn(&comp_tests.step);
    const comp_probe = b.addExecutable(.{ .name = "zig-cssom-computed-probe", .root_module = b.createModule(.{ .root_source_file = b.path("src/cssom_computed_probe.zig"), .target = target, .optimize = optimize }) });
    comp_probe.root_module.addImport("grid_tracks", cssom_grid_tracks);
    b.step("cssom-computed-probe", "Build bounded computed style probe").dependOn(&b.addInstallArtifact(comp_probe, .{}).step);
    const color_mod = b.createModule(.{ .root_source_file = b.path("src/color_cssom.zig"), .target = target, .optimize = optimize });
    const color_tests = b.addRunArtifact(b.addTest(.{ .use_llvm = test_backend, .use_lld = test_backend, .root_module = color_mod }));
    b.step("test-cssom-color", "Check specified and computed color semantics").dependOn(&color_tests.step);
    const color_probe = b.addExecutable(.{ .name = "zig-cssom-color-probe", .root_module = b.createModule(.{ .root_source_file = b.path("src/color_cssom_cli.zig"), .target = target, .optimize = optimize }) });
    b.step("cssom-color-probe", "Build bounded CSS Color probe").dependOn(&b.addInstallArtifact(color_probe, .{}).step);
    tests.dependOn(&comp_tests.step);
    tests.dependOn(&color_tests.step);
    const line_height = b.createModule(.{
        .root_source_file = b.path("src/line_height.zig"),
        .target = target,
        .optimize = optimize,
    });
    const line_height_tests = b.addRunArtifact(b.addTest(.{ .use_llvm = test_backend, .use_lld = test_backend, .root_module = line_height }));
    b.step("test-line-height", "Test CSS line-height computation and inheritance").dependOn(&line_height_tests.step);
    tests.dependOn(&line_height_tests.step);
    const font_and_strut = b.step("test-font-metrics", "Check pure SFNT metrics and inline strut composition");
    inline for (.{ "src/sfnt_metrics.zig", "src/sfnt_outline.zig", "src/inline_strut.zig", "src/latin_runs.zig" }) |file| {
        const m = b.createModule(.{ .root_source_file = b.path(file), .target = target, .optimize = optimize });
        const suite = b.addRunArtifact(b.addTest(.{ .use_llvm = test_backend, .use_lld = test_backend, .root_module = m }));
        font_and_strut.dependOn(&suite.step);
    }
    tests.dependOn(font_and_strut);
    const advance_run = b.createModule(.{
        .root_source_file = b.path("src/ascii_advance_run.zig"),
        .target = target,
        .optimize = optimize,
    });
    const advance_tests = b.step("test-ascii-advances", "Verify stock and downloaded shaped glyph advance arithmetic");
    advance_tests.dependOn(&b.addRunArtifact(b.addTest(.{ .use_llvm = test_backend, .use_lld = test_backend, .root_module = advance_run })).step);
    tests.dependOn(advance_tests);
    const font_shorthand = b.createModule(.{ .root_source_file = b.path("src/font_shorthand.zig"), .target = target, .optimize = optimize });
    const test_shorthand = b.step("test-font-shorthand", "Verify certified font shorthand syntax and ownership");
    test_shorthand.dependOn(&b.addRunArtifact(b.addTest(.{ .use_llvm = test_backend, .use_lld = test_backend, .root_module = font_shorthand })).step);
    tests.dependOn(test_shorthand);
    const metric_probe = b.addExecutable(.{
        .name = "zig-text-metric-probe",
        .root_module = b.createModule(.{ .root_source_file = b.path("src/text_metric_probe.zig"), .target = target, .optimize = optimize }),
    });
    b.step("metric-probe", "Build the local-only CSS and SFNT metrics probe").dependOn(&b.addInstallArtifact(metric_probe, .{}).step);
    const outline_preview = b.addExecutable(.{
        .name = "zig-outline-preview",
        .root_module = b.createModule(.{ .root_source_file = b.path("src/outline_preview.zig"), .target = target, .optimize = optimize }),
    });
    b.step("outline-preview", "Build the trusted local font outline preview").dependOn(&b.addInstallArtifact(outline_preview, .{}).step);
    b.step("test", "Run all tests").dependOn(tests);

    const pure = b.createModule(.{
        .root_source_file = b.path("src/freestanding.zig"),
        .target = b.resolveTargetQuery(.{ .cpu_arch = .x86_64, .os_tag = .freestanding }),
        .optimize = .ReleaseSafe,
    });
    const object = b.addObject(.{ .name = "cascade-boundary", .root_module = pure });
    const fmt = b.addFmt(.{ .paths = &.{ b.path("src"), b.path("build.zig") }, .check = true });
    const boundaries = b.step("audit-boundaries", "Compile the freestanding CSS core and check Zig formatting");
    boundaries.dependOn(&object.step);
    boundaries.dependOn(&fmt.step);

    const map = b.addSystemCommand(&.{ "node", "tools/audit-map.mjs" });
    map.setCwd(b.path("."));
    b.step("audit-map", "Map current Zig source files to verification steps").dependOn(&map.step);

    const audit = b.step("audit", "Run bounded CSS cascade tests and verify the pure boundary");
    audit.dependOn(tests);
    audit.dependOn(boundaries);
    audit.dependOn(@import("tools/native_test_graph.zig").add(b));
}

/// Zig 0.17.1's self-hosted backend never finishes on aarch64-macos, and its
/// memory grows until the machine fails.
fn refuseSelfHosted(b: *std.Build, option: []const u8) void {
    const host = b.graph.host.result;
    if (host.cpu.arch == .aarch64 and host.os.tag == .macos)
        std.process.fatal("-D{s} is refused on aarch64-macos: Zig 0.17.1's self-hosted backend never finishes there", .{option});
}
