const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    const cli = b.addExecutable(.{ .name = "zig-js-core", .root_module = b.createModule(.{
        .root_source_file = b.path("src/cli.zig"),
        .target = target,
        .optimize = optimize,
    }) });
    b.installArtifact(cli);
    const unit = b.addRunArtifact(b.addTest(.{ .root_module = b.createModule(.{
        .root_source_file = b.path("src/vm.zig"),
        .target = target,
        .optimize = optimize,
    }) }));
    const test_cli = b.addSystemCommand(&.{ "python3", "-B", "test/test_cli.py" });
    test_cli.setCwd(b.path("."));
    test_cli.addArtifactArg(cli);
    const test_step = b.step("test", "Test the native engine and stdin command");
    test_step.dependOn(&unit.step);
    test_step.dependOn(&test_cli.step);

    const bigint_test = b.addRunArtifact(b.addTest(.{ .root_module = b.createModule(.{
        .root_source_file = b.path("src/bigint.zig"),
        .target = target,
        .optimize = optimize,
    }) }));
    const test_vm = b.step("test-js-core", "Verify VM semantics, transaction rollback, and the stdin entry point");
    test_vm.dependOn(test_step);
    const test_bigint = b.step("test-bigint", "Verify native bounded arbitrary-precision operations");
    test_bigint.dependOn(&bigint_test.step);
    test_step.dependOn(test_bigint);
    const number_text = b.createModule(.{ .root_source_file = b.path("src/number_text.zig"), .target = target, .optimize = optimize });
    const test_number_text = b.step("test-number-text", "Verify VM-independent numeric text and rounding");
    test_number_text.dependOn(&b.addRunArtifact(b.addTest(.{ .root_module = number_text })).step);
    test_step.dependOn(test_number_text);
    const byte_hex = b.createModule(.{ .root_source_file = b.path("src/byte_hex.zig"), .target = target, .optimize = optimize });
    const test_byte_hex = b.step("test-byte-hex", "Verify pure bounded Uint8Array hexadecimal transformations");
    test_byte_hex.dependOn(&b.addRunArtifact(b.addTest(.{ .root_module = byte_hex })).step);
    const hex_transactions = b.createModule(.{ .root_source_file = b.path("test/byte_hex_transaction.zig"), .target = target, .optimize = optimize });
    hex_transactions.addImport("vm", b.createModule(.{ .root_source_file = b.path("src/vm.zig"), .target = target, .optimize = optimize }));
    test_byte_hex.dependOn(&b.addRunArtifact(b.addTest(.{ .root_module = hex_transactions })).step);
    test_step.dependOn(test_byte_hex);
    const byte_base64 = b.createModule(.{ .root_source_file = b.path("src/byte_base64.zig"), .target = target, .optimize = optimize });
    const test_byte_base64 = b.step("test-byte-base64", "Verify pure bounded Uint8Array Base64 transformations");
    test_byte_base64.dependOn(&b.addRunArtifact(b.addTest(.{ .root_module = byte_base64 })).step);
    const base64_transactions = b.createModule(.{ .root_source_file = b.path("test/byte_base64_transaction.zig"), .target = target, .optimize = optimize });
    base64_transactions.addImport("vm", b.createModule(.{ .root_source_file = b.path("src/vm.zig"), .target = target, .optimize = optimize }));
    test_byte_base64.dependOn(&b.addRunArtifact(b.addTest(.{ .root_module = base64_transactions })).step);
    test_step.dependOn(test_byte_base64);
    const byte_views = b.createModule(.{ .root_source_file = b.path("test/byte_view_transaction.zig"), .target = target, .optimize = optimize });
    byte_views.addImport("vm", b.createModule(.{ .root_source_file = b.path("src/vm.zig"), .target = target, .optimize = optimize }));
    const test_byte_views = b.step("test-byte-views", "Verify native aliased fixed-length byte views and transactional writes");
    test_byte_views.dependOn(&b.addRunArtifact(b.addTest(.{ .root_module = byte_views })).step);
    test_step.dependOn(test_byte_views);
    const byte_transfers = b.createModule(.{ .root_source_file = b.path("test/byte_transfer_transaction.zig"), .target = target, .optimize = optimize });
    byte_transfers.addImport("vm", b.createModule(.{ .root_source_file = b.path("src/vm.zig"), .target = target, .optimize = optimize }));
    const test_byte_transfers = b.step("test-byte-transfers", "Verify overlapping byte movement and array-like transaction ordering");
    test_byte_transfers.dependOn(&b.addRunArtifact(b.addTest(.{ .root_module = byte_transfers })).step);
    test_step.dependOn(test_byte_transfers);
    const map = b.addSystemCommand(&.{ "python3", "-B", "test/audit_map.py" });
    map.setCwd(b.path("."));
    const audit_map = b.step("audit-map", "List files and their native verification steps");
    audit_map.dependOn(&map.step);
    const pure_target = b.resolveTargetQuery(.{ .cpu_arch = .aarch64, .os_tag = .freestanding });
    const pure = b.addObject(.{ .name = "js-core-freestanding", .root_module = b.createModule(.{
        .root_source_file = b.path("src/freestanding.zig"),
        .target = pure_target,
        .optimize = .ReleaseSafe,
    }) });
    const audit = b.step("audit", "Audit pure code and native CLI");
    audit.dependOn(test_step);
    audit.dependOn(&pure.step);
    audit.dependOn(&b.addFmt(.{ .paths = &.{ b.path("build.zig"), b.path("src") }, .check = true }).step);
}
