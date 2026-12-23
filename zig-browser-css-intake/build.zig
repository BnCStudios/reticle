const std = @import("std");

fn core(b: *std.Build, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode) *std.Build.Module {
    const module = b.createModule(.{ .root_source_file = b.path("src/intake.zig"), .target = target, .optimize = optimize });
    const paths = .{
        .{ "dom", "../zig-headless/src/dom.zig" },
        .{ "cascade", "../zig-browser-style/src/cascade.zig" },
        .{ "layout", "../zig-browser-layout/layout.zig" },
    };
    inline for (paths) |dependency| {
        module.addImport(dependency[0], b.createModule(.{ .root_source_file = b.path(dependency[1]), .target = target, .optimize = optimize }));
    }
    const font_contract = b.createModule(.{
        .root_source_file = b.path("../zig-browser-style/src/browser_font_contract.zig"),
        .target = target,
        .optimize = optimize,
    });
    inline for (.{ "cascade", "layout" }) |dependency| {
        font_contract.addImport(dependency, module.import_table.get(dependency).?);
    }
    module.addImport("browser_font_contract", font_contract);
    return module;
}

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    const module = core(b, target, optimize);
    const self_hosted = b.option(bool, "self-hosted-native", "Use Zig's self-hosted backend for native CLI and test builds") orelse false;
    if (self_hosted) refuseSelfHosted(b, "self-hosted-native");
    const backend: ?bool = if (self_hosted) false else null;
    const cli_root = b.createModule(.{
        .root_source_file = b.path("src/cli.zig"),
        .target = target,
        .optimize = optimize,
        .strip = if (self_hosted) true else null,
    });
    const cli = b.addExecutable(.{
        .name = "zig-css-intake",
        .root_module = cli_root,
        .use_llvm = backend,
        .use_lld = backend,
    });
    cli.root_module.addImport("intake", module);
    b.installArtifact(cli);
    // Explicit host test; the calibrated font and proof code do not join
    // the installed CLI, ordinary tests, or freestanding intake boundary.
    addTrustedScrollbarGate(b);
    const native = b.addRunArtifact(b.addTest(.{ .root_module = module, .use_llvm = backend, .use_lld = backend }));
    const font_contract_test = b.addTest(.{ .root_module = module.import_table.get("browser_font_contract").?, .use_llvm = backend, .use_lld = backend });
    b.step("test-font-contract", "Check the shared font request and capture handshake").dependOn(&b.addRunArtifact(font_contract_test).step);
    const cli_tests = b.addSystemCommand(&.{ "python3", "test/test_cli.py" });
    cli_tests.setCwd(b.path("."));
    cli_tests.addArtifactArg(cli);
    const test_step = b.step("test", "Test real HTML to computed style to layout and JSON");
    test_step.dependOn(&native.step);
    test_step.dependOn(&cli_tests.step);
    // These owners are also exercised by the intake root. Run them alone
    // without compiling page layout, building the CLI or loading a document.
    inline for (.{
        .{ "test-style-projection", "src/fixed_style_projection.zig", "Check fixed-frame CSS byte projections" },
        .{ "test-declaration-support", "src/declaration_support.zig", "Check declaration evidence and feature queries" },
        .{ "test-stylesheet-source", "src/stylesheet_source.zig", "Check stylesheet response and import admission" },
    }) |owner| {
        const leaf = b.createModule(.{
            .root_source_file = b.path(owner[1]),
            .target = target,
            .optimize = optimize,
        });
        leaf.addImport("cascade", module.import_table.get("cascade").?);
        leaf.addImport("browser_font_contract", module.import_table.get("browser_font_contract").?);
        const suite = b.addTest(.{ .root_module = leaf, .use_llvm = backend, .use_lld = backend });
        b.step(owner[0], owner[2]).dependOn(&b.addRunArtifact(suite).step);
    }
    const sizing = b.createModule(.{
        .root_source_file = b.path("src/box_sizing_adapter.zig"),
        .target = target,
        .optimize = optimize,
    });
    inline for (.{ "cascade", "layout" }) |dependency| {
        sizing.addImport(dependency, module.import_table.get(dependency).?);
    }
    const sizing_test = b.addTest(.{ .root_module = sizing, .use_llvm = backend, .use_lld = backend });
    b.step("test-box-sizing", "Verify computed CSS sizing contracts").dependOn(&b.addRunArtifact(sizing_test).step);
    const attachment = b.createModule(.{
        .root_source_file = b.path("src/source_attachment.zig"),
        .target = target,
        .optimize = optimize,
    });
    inline for (.{ "dom", "cascade", "layout", "browser_font_contract" }) |dependency| attachment.addImport(dependency, module.import_table.get(dependency).?);
    const attachment_test = b.addTest(.{ .root_module = attachment, .use_llvm = backend, .use_lld = backend });
    b.step("test-source-attachment", "Verify native source binding and passive attached geometry").dependOn(&b.addRunArtifact(attachment_test).step);
    const transform = b.createModule(.{
        .root_source_file = b.path("src/used_transform.zig"),
        .target = target,
        .optimize = optimize,
    });
    inline for (.{ "cascade", "layout" }) |dependency| transform.addImport(dependency, module.import_table.get(dependency).?);
    const transform_test = b.addTest(.{ .root_module = transform, .use_llvm = backend, .use_lld = backend });
    b.step("test-used-transform", "Verify exact used transform binding and refusal").dependOn(&b.addRunArtifact(transform_test).step);
    const steps = b.createModule(.{
        .root_source_file = b.path("src/nested_steps_owner.zig"),
        .target = target,
        .optimize = optimize,
    });
    inline for (.{ "dom", "cascade", "layout" }) |dependency| {
        steps.addImport(dependency, module.import_table.get(dependency).?);
    }
    const steps_test = b.addTest(.{ .root_module = steps, .use_llvm = backend, .use_lld = backend });
    b.step("test-nested-grid-ownership", "Verify whole-grid source binding and atomic measurement").dependOn(&b.addRunArtifact(steps_test).step);
    inline for (.{
        .{ "test-source-attributes", "src/source_attributes.zig", "Check raw and recovered source attributes" },
        .{ "test-selector-topology", "src/selector_topology.zig", "Check selector membership and ancestry witnesses" },
        .{ "test-linked-guard-inventory", "src/linked_guard_inventory.zig", "Check linked scoped-guard class and attribute authority" },
        .{ "test-document-scope", "src/document_scope.zig", "Check static document projection" },
    }) |owner| {
        const leaf = b.createModule(.{ .root_source_file = b.path(owner[1]), .target = target, .optimize = optimize });
        inline for (.{ "cascade", "dom" }) |dependency| leaf.addImport(dependency, module.import_table.get(dependency).?);
        const suite = b.addTest(.{ .root_module = leaf, .use_llvm = backend, .use_lld = backend });
        b.step(owner[0], owner[2]).dependOn(&b.addRunArtifact(suite).step);
    }
    const description = b.createModule(.{
        .root_source_file = b.path("src/owned_steps_description.zig"),
        .target = target,
        .optimize = optimize,
    });
    inline for (.{ "dom", "cascade", "layout" }) |dependency| {
        description.addImport(dependency, module.import_table.get(dependency).?);
    }
    const description_test = b.addTest(.{ .root_module = description, .use_llvm = backend, .use_lld = backend });
    b.step("test-linked-grid-description", "Verify source-bound heading and linked prose sizing").dependOn(&b.addRunArtifact(description_test).step);
    inline for (.{
        .{ "test-linked-grid-code", "src/owned_steps_code.zig", "Verify source-bound preformatted panel sizing", true },
        .{ "test-preformatted-row", "src/preformatted_row.zig", "Verify bounded physical inline row padding", false },
        .{ "test-measured-inline", "src/mixed_collect.zig", "Verify measured inline and generated marker source ownership", true },
    }) |owner| {
        const leaf = b.createModule(.{ .root_source_file = b.path(owner[1]), .target = target, .optimize = optimize });
        if (owner[3]) inline for (.{ "dom", "cascade", "layout" }) |dependency| {
            leaf.addImport(dependency, module.import_table.get(dependency).?);
        };
        const suite = b.addTest(.{ .root_module = leaf, .use_llvm = backend, .use_lld = backend });
        const check = b.step(owner[0], owner[2]);
        check.dependOn(&b.addRunArtifact(suite).step);
        test_step.dependOn(check);
    }
    inline for (.{
        .{ "test-mixed-grid-description", "src/mixed_steps_description.zig", "Verify source-owned mixed description sizing and italic metrics" },
        .{ "test-inline-generated-source", "src/owned_inline_generated.zig", "Verify generated graphic provenance" },
    }) |owner| {
        const leaf = b.createModule(.{ .root_source_file = b.path(owner[1]), .target = target, .optimize = optimize });
        inline for (.{ "dom", "cascade", "layout" }) |dependency| leaf.addImport(dependency, module.import_table.get(dependency).?);
        const suite = b.addTest(.{ .root_module = leaf, .use_llvm = backend, .use_lld = backend });
        const check = b.step(owner[0], owner[2]);
        check.dependOn(&b.addRunArtifact(suite).step);
        test_step.dependOn(check);
    }
    const gemini = b.step("test-gemini-sections", "Verify reconciled Gemini source and standalone section geometry");
    inline for (.{ "callout_card", "footer_columns", "sidebar_nav", "bottom_bar" }) |name| {
        const leaf = b.createModule(.{
            .root_source_file = b.path("src/" ++ name ++ ".zig"),
            .target = target,
            .optimize = optimize,
        });
        leaf.addImport("dom", module.import_table.get("dom").?);
        const suite = b.addTest(.{ .root_module = leaf, .use_llvm = backend, .use_lld = backend });
        gemini.dependOn(&b.addRunArtifact(suite).step);
    }
    test_step.dependOn(gemini);
    const picture_attributes = b.createModule(.{
        .root_source_file = b.path("src/picture_source_attributes.zig"),
        .target = target,
        .optimize = optimize,
    });
    picture_attributes.addImport("cascade", module.import_table.get("cascade").?);
    picture_attributes.addImport("browser_font_contract", module.import_table.get("browser_font_contract").?);
    const test_picture_attributes = b.step("test-picture-source-attributes", "Verify ordered picture source admission");
    test_picture_attributes.dependOn(&b.addRunArtifact(b.addTest(.{ .root_module = picture_attributes })).step);
    test_step.dependOn(test_picture_attributes);
    const svg_source = b.createModule(.{
        .root_source_file = b.path("src/svg_source_admission.zig"),
        .target = target,
        .optimize = optimize,
    });
    svg_source.addImport("cascade", module.import_table.get("cascade").?);
    svg_source.addImport("dom", module.import_table.get("dom").?);
    const test_svg_source = b.step("test-svg-source-admission", "Verify static SVG source predicates");
    test_svg_source.dependOn(&b.addRunArtifact(b.addTest(.{ .root_module = svg_source })).step);
    test_step.dependOn(test_svg_source);
    const check = b.addFmt(.{ .paths = &.{ b.path("src"), b.path("build.zig") }, .check = true });
    const audit = b.step("audit", "Run the tests and require clean formatting");
    audit.dependOn(test_step);
    audit.dependOn(&check.step);
    const pure_target = b.resolveTargetQuery(.{ .cpu_arch = .aarch64, .os_tag = .freestanding });
    const pure = b.addObject(.{ .name = "css-intake-boundary", .root_module = b.createModule(.{
        .root_source_file = b.path("src/freestanding.zig"),
        .target = pure_target,
        .optimize = .ReleaseSafe,
    }) });
    pure.root_module.addImport("intake", core(b, pure_target, .ReleaseSafe));
    audit.dependOn(&pure.step);
}

fn addTrustedScrollbarGate(b: *std.Build) void {
    const host = b.graph.host;
    const intake = core(b, host, .ReleaseSafe);
    const trusted_text = b.createModule(.{
        .root_source_file = b.path("../zig-browser-style/src/browser_font_backend.zig"),
        .target = host,
        .optimize = .ReleaseSafe,
    });
    trusted_text.addImport("browser_font_contract", intake.import_table.get("browser_font_contract").?);
    const fixture_files = b.addWriteFiles();
    // Intake's ordinary unit imports this same source by relative path.
    // Give the host a distinct generated module root with the exact bytes.
    const authored_cases = b.createModule(.{
        .root_source_file = fixture_files.addCopyFile(
            b.path("src/independent_scrollbar_none_product_test.zig"),
            "authored-scrollbar-cases.zig",
        ),
        .target = host,
        .optimize = .ReleaseSafe,
    });
    const root = b.createModule(.{
        .root_source_file = b.path("test/trusted_scrollbar_none.zig"),
        .target = host,
        .optimize = .ReleaseSafe,
    });
    root.addImport("intake", intake);
    inline for (.{ "cascade", "layout" }) |name| root.addImport(name, intake.import_table.get(name).?);
    root.addImport("trusted_text", trusted_text);
    root.addImport("scrollbar_cases", authored_cases);
    const probe = b.addExecutable(.{
        .name = "trusted-scrollbar-none-fixture",
        .root_module = root,
    });
    const run = b.addRunArtifact(probe);
    b.step("test-independent-scrollbar-none", "Verify closed scrollbar-width:none, exact Noto text, and preserved hit ownership")
        .dependOn(&run.step);
}

/// Zig 0.17.1's self-hosted backend never finishes on aarch64-macos, and its
/// memory grows until the machine fails.
fn refuseSelfHosted(b: *std.Build, option: []const u8) void {
    const host = b.graph.host.result;
    if (host.cpu.arch == .aarch64 and host.os.tag == .macos)
        std.process.fatal("-D{s} is refused on aarch64-macos: Zig 0.17.1's self-hosted backend never finishes there", .{option});
}
