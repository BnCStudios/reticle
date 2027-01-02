const std = @import("std");
const package = @import("browser_build");
const Import = std.Build.Module.Import;

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    const sluice = b.dependency("sluice", .{ .target = target, .optimize = optimize });
    configureTransport(b, sluice);
    const used = join(b, package.modules(b, &.{ "net", "storage" }, target, optimize), .{ .name = "sluice", .module = sluice.module("client") });
    const module = b.addModule("fetch", .{
        .root_source_file = b.path("src/root.zig"),
        .target = target,
        .optimize = optimize,
        .imports = used,
    });

    const test_step = b.step("test", "Run every test of this package, against servers on this machine");
    // Its TLS server, which the module does not have.
    const engine = b.createModule(.{ .root_source_file = sluice.path("packages/tls/zig_tls/root.zig"), .target = target, .optimize = optimize });
    const filters = b.option([]const []const u8, "test-filter", "Run only tests whose full name contains this") orelse &.{};
    const tests = b.addTest(.{ .name = "fetch-tests", .filters = filters, .root_module = b.createModule(.{
        .root_source_file = b.path("src/tests.zig"),
        .target = target,
        .optimize = optimize,
        .imports = join(b, used, .{ .name = "tls_engine", .module = engine }),
    }) });
    test_step.dependOn(&b.addRunArtifact(tests).step);

    const program = b.addExecutable(.{ .name = "reticle-fetch", .root_module = b.createModule(.{
        .root_source_file = b.path("src/main.zig"),
        .target = target,
        .optimize = optimize,
        .imports = join(b, used, .{ .name = "fetch", .module = module }),
    }) });
    test_step.dependOn(&program.step);
    b.installArtifact(program);
    const run = b.addRunArtifact(program);
    run.addPassthruArgs();
    b.step("run", "Fetch the address given after --").dependOn(&run.step);

    package.formatCheck(b, &.{"src"});
}

fn join(b: *std.Build, imports: []const Import, last: Import) []const Import {
    return std.mem.concat(b.allocator, Import, &.{ imports, &.{last} }) catch @panic("OOM");
}

// Sluice 0.5.2 limits both its client and its wire encoder to 8192 bytes.
// Zig caches dependencies by package hash and options, so consumers requesting
// the same options share these adapted modules. The CLI uses only realtime.
fn configureTransport(b: *std.Build, sluice: *std.Build.Dependency) void {
    const patch = b.addRunArtifact(b.addExecutable(.{
        .name = "sluice-url-budget",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/sluice_url_budget.zig"),
            .target = b.graph.host,
        }),
    }));
    const client = sluice.module("client");
    const wire = client.import_table.get("http_wire").?.import_table.get("http_framing").?;
    inline for (.{ client, wire }, .{ "client", "http-wire" }, .{ "fetch.zig", "framing.zig" }) |module, package_name, file| {
        const dir = sluice.path("packages/" ++ package_name);
        patch.addFileArg(dir.path(b, file));
        const generated = patch.addOutputFileArg(file);
        const sources = b.addWriteFiles();
        const root = sources.addCopyDirectory(dir, "", .{ .exclude_extensions = &.{file} });
        _ = sources.addCopyFile(generated, file);
        module.root_source_file = root.path(b, if (module == client) "root.zig" else "framing.zig");
    }
}
