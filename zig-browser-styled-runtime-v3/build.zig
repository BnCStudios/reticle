const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    const dependencies = .{
        .{ "dom", "../zig-headless/src/dom.zig" },
        .{ "cascade", "../zig-browser-style/src/cascade.zig" },
        .{ "layout", "../zig-browser-layout/layout.zig" },
    };
    const intake = b.createModule(.{
        .root_source_file = b.path("../zig-browser-css-intake/src/intake.zig"),
        .target = target,
        .optimize = optimize,
    });
    const painter = b.createModule(.{
        .root_source_file = b.path("src/frame.zig"),
        .target = target,
        .optimize = optimize,
    });
    const page = b.createModule(.{
        .root_source_file = b.path("../zig-browser-js-dom-v4/src/page.zig"),
        .target = target,
        .optimize = optimize,
    });
    page.addImport("vm", b.createModule(.{ .root_source_file = b.path("../zig-browser-js-core-v4/src/vm.zig"), .target = target, .optimize = optimize }));
    page.addImport("events", b.createModule(.{ .root_source_file = b.path("../zig-browser-native-events-v4/src/events.zig"), .target = target, .optimize = optimize }));
    page.addImport("intake", intake);
    inline for (dependencies) |dependency| {
        const module = b.createModule(.{ .root_source_file = b.path(dependency[1]), .target = target, .optimize = optimize });
        intake.addImport(dependency[0], module);
        if (comptime !std.mem.eql(u8, dependency[0], "cascade")) page.addImport(dependency[0], module);
        if (comptime std.mem.eql(u8, dependency[0], "layout")) painter.addImport("layout", module);
    }
    const font_contract = b.createModule(.{
        .root_source_file = b.path("../zig-browser-style/src/browser_font_contract.zig"),
        .target = target,
        .optimize = optimize,
    });
    inline for (.{ "cascade", "layout" }) |dependency| {
        font_contract.addImport(dependency, intake.import_table.get(dependency).?);
    }
    intake.addImport("browser_font_contract", font_contract);
    painter.addImport("intake", intake);
    const font_backend = b.createModule(.{
        .root_source_file = b.path("../zig-browser-style/src/browser_font_backend.zig"),
        .target = target,
        .optimize = optimize,
    });
    font_backend.addImport("browser_font_contract", font_contract);
    painter.addImport("trusted_text", font_backend);
    const burin = b.dependency("burin", .{ .target = target, .optimize = optimize, .sluice = false });
    painter.addImport("burin", burin.module("burin"));

    const transport = b.createModule(.{
        .root_source_file = b.path("../zig-browser-runtime-v3/src/transport.zig"),
        .target = target,
        .optimize = optimize,
    });
    const sluice = b.dependency("sluice", .{ .target = target, .optimize = optimize, .profile = .core });
    transport.addImport("client", sluice.module("client"));
    transport.addImport("http_wire", sluice.module("http_wire"));
    transport.addImport("core_io", sluice.module("core_io"));

    const tree = b.createModule(.{
        .root_source_file = b.path("../zig-browser-html-oracle-v6/src/browser_tree.zig"),
        .target = target,
        .optimize = optimize,
    });
    tree.addImport("dom", intake.import_table.get("dom").?);
    painter.addImport("browser_tree", tree);
    painter.addImport("dom", intake.import_table.get("dom").?);
    painter.addImport("cascade", intake.import_table.get("cascade").?);
    const stable = b.createModule(.{
        .root_source_file = b.path("src/stable_page.zig"),
        .target = target,
        .optimize = optimize,
    });
    stable.addImport("browser_tree", tree);
    stable.addImport("intake", intake);
    stable.addImport("painter", painter);
    stable.addImport("vm", page.import_table.get("vm").?);
    inline for (.{ "dom", "cascade", "layout" }) |name|
        stable.addImport(name, intake.import_table.get(name).?);

    const self_hosted_cli = b.option(bool, "self-hosted-cli", "Use the Zig self-hosted backend for the CLI") orelse false;
    if (self_hosted_cli) refuseSelfHosted(b, "self-hosted-cli");
    const root = b.createModule(.{
        .root_source_file = b.path("src/main.zig"),
        .target = target,
        .optimize = optimize,
        .strip = if (self_hosted_cli) true else null,
    });
    root.addImport("transport", transport);
    root.addImport("vm", page.import_table.get("vm").?);
    root.addImport("layout", intake.import_table.get("layout").?);
    root.addImport("browser_tree", tree);
    root.addImport("painter", painter);
    root.addImport("scripted_page", page);
    root.addImport("stable_page", stable);
    const cli = b.addExecutable(.{
        .name = "zig-styled-browser",
        .root_module = root,
        .use_llvm = if (self_hosted_cli) false else null,
        .use_lld = if (self_hosted_cli) false else null,
    });
    b.installArtifact(cli);

    // Small, closed authored pilot targets. The default install and
    // headless application never link or start the optional Wayland host.
    const headless_pilot = b.createModule(.{
        .root_source_file = b.path("src/owned_form_headless_pilot_main.zig"),
        .target = target,
        .optimize = optimize,
    });
    headless_pilot.addImport("transport", transport);
    headless_pilot.addImport("layout", intake.import_table.get("layout").?);
    headless_pilot.addImport("painter", painter);
    const headless_pilot_bin = b.addExecutable(.{
        .name = "zig-owned-search-agent-pilot",
        .root_module = headless_pilot,
    });
    const headless_pilot_step = b.step("install-search-agent-pilot", "Build only the exact owned search semantic pilot");
    headless_pilot_step.dependOn(&b.addInstallArtifact(headless_pilot_bin, .{}).step);

    // The window pilot is opt-in and Windows-only. It is never installed by
    // the default build.
    const window_step = b.step("install-search-window-pilot", "Build the Windows desktop pilot, its input process and its proof");
    const window_win32 = b.createModule(.{
        .root_source_file = b.path("src/owned_form_win32.zig"),
        .target = target,
        .optimize = optimize,
    });
    const window_fixture = [_][]const u8{ "named.html", "results.html", "theme.css" };
    if (target.result.os.tag == .windows) {
        const window_main = b.createModule(.{
            .root_source_file = b.path("src/owned_form_window_pilot_main.zig"),
            .target = target,
            .optimize = optimize,
            .link_libc = true,
        });
        window_main.addImport("transport", transport);
        window_main.addImport("layout", intake.import_table.get("layout").?);
        window_main.addImport("painter", painter);
        window_main.addIncludePath(burin.path("include"));
        window_main.addIncludePath(burin.path("hosts/windows"));
        window_main.addCSourceFiles(.{
            .root = burin.path("hosts/windows"),
            .files = &.{ "burin_win32_host.c", "burin_win32_tray.c", "burin_win32_uia.c" },
            .flags = &.{ "-std=c11", "-DBURIN_WIN32_SEPARATE_TUS", "-DBURIN_WIN32_USE_ZIG_C_API" },
        });
        window_main.linkLibrary(burin.artifact("burin"));
        const window_input = b.createModule(.{ .root_source_file = b.path("tests/owned_form_window/input.zig"), .target = target, .optimize = optimize });
        const window_proof = b.createModule(.{ .root_source_file = b.path("tests/owned_form_window/proof.zig"), .target = target, .optimize = optimize });
        for (window_fixture) |name| window_proof.addAnonymousImport(name, .{ .root_source_file = b.path(b.fmt("../zig-browser-compliance-v5/headless-owned-search/fixture/{s}", .{name})) });
        inline for (.{ "user32", "gdi32", "dwmapi" }) |library| window_win32.linkSystemLibrary(library, .{});
        inline for (.{
            .{ "zig-owned-search-window-pilot", window_main },
            .{ "zig-owned-search-window-input", window_input },
            .{ "zig-owned-search-window-proof", window_proof },
        }) |program| {
            program[1].addImport("win32", window_win32);
            const compiled = b.addExecutable(.{ .name = program[0], .root_module = program[1] });
            window_step.dependOn(&b.addInstallArtifact(compiled, .{}).step);
        }
    } else window_step.dependOn(&b.addFail("install-search-window-pilot needs a Windows target").step);

    const window_checks_step = b.step("test-owned-form-window", "Check frame confirmation, input stamping, stale refusals and the loopback fixture server");
    const window_gate = b.createModule(.{
        .root_source_file = b.path("src/owned_form_window_gate.zig"),
        .target = target,
        .optimize = optimize,
    });
    window_gate.addImport("transport", transport);
    window_gate.addImport("layout", intake.import_table.get("layout").?);
    window_gate.addImport("painter", painter);
    const window_checks = b.createModule(.{
        .root_source_file = b.path("tests/owned_form_window/checks.zig"),
        .target = target,
        .optimize = optimize,
    });
    window_checks.addImport("pilot_gate", window_gate);
    window_checks.addImport("transport", transport);
    window_checks.addImport("painter", painter);
    for (window_fixture) |name| window_checks.addAnonymousImport(name, .{ .root_source_file = b.path(b.fmt("../zig-browser-compliance-v5/headless-owned-search/fixture/{s}", .{name})) });
    window_checks_step.dependOn(&b.addRunArtifact(b.addTest(.{ .name = "window-checks", .root_module = window_checks })).step);
    window_checks_step.dependOn(&b.addRunArtifact(b.addTest(.{ .name = "host-intent", .root_module = b.createModule(.{
        .root_source_file = b.path("src/owned_form_host_intent.zig"),
        .target = target,
        .optimize = optimize,
    }) })).step);
    if (target.result.os.tag == .windows)
        window_checks_step.dependOn(&b.addRunArtifact(b.addTest(.{ .name = "win32", .root_module = window_win32 })).step);

    // The separate wire probe only consumes an exact, caller-armed GET
    // lease; it does not provide a browser form or an automation command.
    const form_result_probe = b.createModule(.{
        .root_source_file = b.path("tests/owned_form_result_probe.zig"),
        .target = target,
        .optimize = optimize,
    });
    form_result_probe.addImport("transport", transport);
    const form_result_exe = b.addExecutable(.{ .name = "owned-form-result-probe", .root_module = form_result_probe });
    const form_result_io = b.addSystemCommand(&.{ "python3", "-B", "tests/owned_form_result_wire.py" });
    form_result_io.addArtifactArg(form_result_exe);
    const form_result_step = b.step("test-owned-form-result", "Check exact GET result bytes and pre-fetch and response refusals");
    form_result_step.dependOn(&form_result_io.step);

    const set_wire = b.createModule(.{
        .root_source_file = b.path("../zig-browser-runtime-v3/src/pending_jpeg_wire.zig"),
        .target = target,
        .optimize = optimize,
    });
    set_wire.addImport("core_io", sluice.module("core_io"));
    set_wire.addImport("client", sluice.module("client"));
    set_wire.addImport("http_wire", sluice.module("http_wire"));
    const set_test = b.addRunArtifact(b.addTest(.{ .root_module = set_wire }));
    const grouped_responsive = b.step("test-responsive-set", "Verify grouped responsive ownership and one bounded readiness set");
    grouped_responsive.dependOn(&set_test.step);
    const batch_owner = b.createModule(.{
        .root_source_file = b.path("../zig-browser-css-intake/src/offline_image_capture.zig"),
        .target = target,
        .optimize = optimize,
    });
    inline for (.{ "cascade", "layout" }) |name| batch_owner.addImport(name, intake.import_table.get(name).?);
    const owner_test = b.addRunArtifact(b.addTest(.{
        .root_module = batch_owner,
        .filters = &.{
            "pending responsive group allocation happens only after bounded distinct admission",
            "literal reserve stays typed in preparation and receipt without invented status",
        },
    }));
    grouped_responsive.dependOn(&owner_test.step);

    const integration = b.addSystemCommand(&.{ "python3", "-B", "tests/loopback.py" });
    integration.addArtifactArg(cli);
    integration.addArg("--confirm-fixture");
    integration.addFileArg(b.path("../zig-browser-js-dom-v4/fixtures/confirm.html"));
    const journey_io = b.addSystemCommand(&.{ "python3", "-B", "tests/journey_http.py" });
    journey_io.addArtifactArg(cli);
    const font_regular = b.option([]const u8, "font-regular", "Pinned Noto Sans Regular path for the local journey fixture") orelse "/usr/share/fonts/truetype/noto/NotoSans-Regular.ttf";
    const font_bold = b.option([]const u8, "font-bold", "Pinned Noto Sans Bold path for the local journey fixture") orelse "/usr/share/fonts/truetype/noto/NotoSans-Bold.ttf";
    journey_io.addArgs(&.{ font_regular, font_bold });
    const journey_step = b.step("test-journey", "Verify actual loopback links, reload, revisions, atomic failures and history");
    journey_step.dependOn(&journey_io.step);
    const reload_io = b.addSystemCommand(&.{ "python3", "-B", "tests/owned_reload.py", "--font-regular", font_regular, "--native" });
    reload_io.addArtifactArg(cli);
    journey_step.dependOn(&reload_io.step);
    const conditional_io = b.addSystemCommand(&.{ "python3", "-B", "tests/conditional_journey.py", "--font", font_regular, "--native" });
    conditional_io.addArtifactArg(cli);
    journey_step.dependOn(&conditional_io.step);
    const conditional_scroll_io = b.addSystemCommand(&.{ "python3", "-B", "tests/conditional_scroll_journey.py", "--font", font_regular, "--native" });
    conditional_scroll_io.addArtifactArg(cli);
    journey_step.dependOn(&conditional_scroll_io.step);
    const self_hosted_tests = b.option(bool, "self-hosted-tests", "Use the Zig self-hosted backend for native package tests") orelse false;
    if (self_hosted_tests) refuseSelfHosted(b, "self-hosted-tests");
    const test_backend: ?bool = if (self_hosted_tests) false else null;
    const ordinary_hidden_hint = b.createModule(.{
        .root_source_file = b.path("../zig-browser-css-intake/src/html_hidden_presentation.zig"),
        .target = target,
        .optimize = optimize,
    });
    ordinary_hidden_hint.addImport("cascade", intake.import_table.get("cascade").?);
    const full_owner_step = b.step("test-document-owner-execution", "Check same-account ordinary native output and the complete uncropped large owner floor");
    const count_execution = b.createModule(.{
        .root_source_file = b.path("../zig-browser-css-intake/src/document_owner_execution.zig"),
        .target = target,
        .optimize = optimize,
    });
    inline for (.{ "layout", "dom", "cascade", "browser_font_contract" }) |dependency|
        count_execution.addImport(dependency, intake.import_table.get(dependency).?);
    inline for (.{
        .{ painter, "one document owner account crosses the complete ordinary" },
        .{ count_execution, "513 complete owners traverse native flat layout" },
    }) |lane| {
        const test_owner = b.addTest(.{ .root_module = lane[0], .filters = &.{lane[1]}, .use_llvm = test_backend, .use_lld = test_backend });
        full_owner_step.dependOn(&b.addRunArtifact(test_owner).step);
    }
    const measured_aperture_step = b.step("test-owned-steps-layout-aperture", "Prove retained intrinsic text/box order and true PRE/Copy aperture");
    inline for (.{
        "../zig-browser-css-intake/src/placed_one_track_overlap.zig",
        "../zig-browser-css-intake/src/pre_initial_aperture.zig",
        "../zig-browser-css-intake/src/owned_wide_pre_band.zig",
    }) |path| {
        const local = b.createModule(.{ .root_source_file = b.path(path), .target = target, .optimize = optimize });
        inline for (.{ "cascade", "dom", "layout", "browser_font_contract" }) |dep|
            local.addImport(dep, intake.import_table.get(dep).?);
        measured_aperture_step.dependOn(&b.addRunArtifact(b.addTest(.{ .root_module = local, .use_llvm = test_backend, .use_lld = test_backend })).step);
    }
    const pre_writer = b.addTest(.{ .root_module = painter, .filters = &.{"owned wide PRE band writes actual ordered device fill"}, .use_llvm = test_backend, .use_lld = test_backend });
    const wide_pre_writer_step = b.step("test-owned-wide-pre-writer", "Verify actual retained author band order and unknown opaque backdrop refusal");
    wide_pre_writer_step.dependOn(&b.addRunArtifact(pre_writer).step);
    const counted_mixed = b.step("test-counted-steps-grid", "Selective actual Grid solve replay and logical partition count");
    inline for (.{
        "../zig-browser-css-intake/src/step_triplet_grid.zig",
        "../zig-browser-css-intake/src/steps_mixed_partition.zig",
    }) |path| {
        const m = b.createModule(.{ .root_source_file = b.path(path), .target = target, .optimize = optimize });
        inline for (.{ "layout", "dom", "cascade", "browser_font_contract" }) |dep|
            m.addImport(dep, intake.import_table.get(dep).?);
        counted_mixed.dependOn(&b.addRunArtifact(b.addTest(.{ .root_module = m, .use_llvm = test_backend, .use_lld = test_backend })).step);
    }
    const owner_columns = b.createModule(.{
        .root_source_file = b.path("../zig-browser-css-intake/src/frame_owner_columns.zig"),
        .target = target,
        .optimize = optimize,
    });
    owner_columns.addImport("layout", intake.import_table.get("layout").?);
    const owner_columns_test = b.addTest(.{ .root_module = owner_columns, .use_llvm = test_backend, .use_lld = test_backend });
    const frame_columns_step = b.step("test-frame-owner-columns", "Verify counted Frame owner arrays, active identity and backing rollback");
    frame_columns_step.dependOn(&b.addRunArtifact(owner_columns_test).step);
    const owner_column_paint = b.addTest(.{
        .root_module = painter,
        .filters = &.{"document aperture keeps ordinary serialized action keys"},
        .use_llvm = test_backend,
        .use_lld = test_backend,
    });
    const frame_column_paint_step = b.step("test-frame-owner-column-consumer", "Verify actual unchanged action keys and SVG through the normal owner-column read");
    frame_column_paint_step.dependOn(&b.addRunArtifact(owner_column_paint).step);
    // One permission-granted build target for the real native retained
    // layout/writer and source roles. Existing individually registered
    // tests still retain their previous defaults and scopes.
    const tailwind_spine = b.step("test-tailwind-spine", "Ordered author origins, counted Grid areas, retained native paint and SVG interop");
    for ([_]*std.Build.Step{ counted_mixed, measured_aperture_step, wide_pre_writer_step, frame_columns_step, frame_column_paint_step }) |goal|
        tailwind_spine.dependOn(goal);
    const retained_inline = b.createModule(.{
        .root_source_file = b.path("../zig-browser-css-intake/src/steps_ordered_inline_plan.zig"),
        .target = target,
        .optimize = optimize,
    });
    retained_inline.addImport("dom", intake.import_table.get("dom").?);
    const inline_cases = b.addTest(.{ .root_module = retained_inline, .use_llvm = test_backend, .use_lld = test_backend });
    const inline_only = b.step("test-tailwind-inline-origin", "Check source-correlated multiple native inline owners and unchanged containment SVG");
    const svg_geom = b.createModule(.{
        .root_source_file = b.path("../zig-browser-css-intake/src/hosted_svg_object_fit.zig"),
        .target = target,
        .optimize = optimize,
    });
    const svg_cases = b.addTest(.{ .root_module = svg_geom, .use_llvm = test_backend, .use_lld = test_backend });
    inline_only.dependOn(&b.addRunArtifact(inline_cases).step);
    inline_only.dependOn(&b.addRunArtifact(svg_cases).step);
    tailwind_spine.dependOn(inline_only);
    const retained_layout = b.addTest(.{
        .root_module = intake.import_table.get("layout").?,
        .filters = &.{ "scoped original Grid area reuses native fractional", "counted mixed outer retains native Grid" },
        .use_llvm = test_backend,
        .use_lld = test_backend,
    });
    tailwind_spine.dependOn(&b.addRunArtifact(retained_layout).step);
    const hidden_proof = b.addTest(.{
        .root_module = ordinary_hidden_hint,
        .filters = &.{ "first hidden value wins", "only an admitted computed display" },
        .use_llvm = test_backend,
        .use_lld = test_backend,
    });
    b.step("test-ordinary-html-hidden-hint", "Verify closed ordinary HTML hint and computed winner boundary").dependOn(&b.addRunArtifact(hidden_proof).step);
    const verify_font_backend = b.addRunArtifact(b.addTest(.{ .root_module = font_backend, .use_llvm = test_backend, .use_lld = test_backend }));
    b.step("test-font-backend", "Check font backend without the painter or browser intake").dependOn(&verify_font_backend.step);
    const shapes = b.step("test-linked-authored-shape-modes", "Check property-only ownership and actual native SVG used coverage");
    inline for (.{
        .{ intake.import_table.get("cascade").?, "independent authored shape mode consumes true parent" },
        .{ painter, "independent SVG shape used coverage writes proven rect" },
    }) |scope| {
        const item = b.addTest(.{ .root_module = scope[0], .filters = &.{scope[1]}, .use_llvm = test_backend, .use_lld = test_backend });
        shapes.dependOn(&b.addRunArtifact(item).step);
    }
    const file_probe = b.createModule(.{
        .root_source_file = b.path("src/file_control_origin.zig"),
        .target = target,
        .optimize = optimize,
    });
    file_probe.addImport("browser_tree", tree);
    const source_epoch = b.createModule(.{
        .root_source_file = b.path("../zig-browser-css-intake/src/programmatic_document_proof.zig"),
        .target = target,
        .optimize = optimize,
    });
    const independent_file = b.step("test-independent-file-selector-owner", "Check connected native input census, source epoch and real CSS compound");
    inline for (.{
        .{ file_probe, "no-file owner uses connected native type semantics" },
        .{ source_epoch, "independent no-file ownership never follows an epoch" },
        .{ intake.import_table.get("cascade").?, "no-file linked profile retains dormant pseudo" },
    }) |probe| {
        const item = b.addTest(.{ .root_module = probe[0], .filters = &.{probe[1]}, .use_llvm = test_backend, .use_lld = test_backend });
        independent_file.dependOn(&b.addRunArtifact(item).step);
    }
    const basic_list_flow = b.createModule(.{
        .root_source_file = b.path("../zig-browser-css-intake/src/list_item_flow.zig"),
        .target = target,
        .optimize = optimize,
    });
    const independent_list_display = b.step("test-independent-list-display", "Check actual layered display winners and active marker holds");
    inline for (.{
        .{ basic_list_flow, "active list markers never borrow marker-free block geometry" },
        .{ intake.import_table.get("cascade").?, "independent ordinary list display preserves real layer winner" },
    }) |test_scope| {
        const item = b.addTest(.{ .root_module = test_scope[0], .filters = &.{test_scope[1]}, .use_llvm = test_backend, .use_lld = test_backend });
        independent_list_display.dependOn(&b.addRunArtifact(item).step);
    }
    const search_certifier = b.createModule(.{
        .root_source_file = b.path("../zig-browser-css-intake/src/certified.zig"),
        .target = target,
        .optimize = optimize,
    });
    inline for (.{ "cascade", "dom", "layout" }) |dep|
        search_certifier.addImport(dep, intake.import_table.get(dep).?);
    const independent_search = b.step("test-dormant-search-decoration", "Check exact type census, source lifetime, typed CSS terminal and author retention");
    inline for (.{
        .{ file_probe, "connected stock search census is independent" },
        .{ source_epoch, "independent search decoration census only grants" },
        .{ intake.import_table.get("cascade").?, "one dormant search terminal retains identity" },
        .{ search_certifier, "search-decoration authority keeps precise authored selector" },
    }) |scope| {
        const item = b.addTest(.{ .root_module = scope[0], .filters = &.{scope[1]}, .use_llvm = test_backend, .use_lld = test_backend });
        independent_search.dependOn(&b.addRunArtifact(item).step);
    }
    const reset_certifier = b.createModule(.{
        .root_source_file = b.path("../zig-browser-css-intake/src/certified.zig"),
        .target = target,
        .optimize = optimize,
    });
    inline for (.{ "cascade", "dom", "layout" }) |dep|
        reset_certifier.addImport(dep, intake.import_table.get(dep).?);
    const temporal_reset = b.step("test-dormant-temporal-reset", "Check actual typed reset rules, independent scope, duplicate source order and previous search/file behavior");
    inline for (.{
        .{ file_probe, &.{ "connected stock search census is independent", "no-file owner uses connected native type semantics" } },
        .{ source_epoch, &.{ "separate temporal attached owner cohort", "independent search decoration census only grants", "independent no-file ownership never follows an epoch" } },
        .{ intake.import_table.get("cascade").?, &.{ "typed dormant temporal reset keeps every concrete rule", "one dormant search terminal retains identity", "no-file linked profile retains dormant pseudo" } },
        .{ reset_certifier, &.{ "temporal reset projection retains exact duplicate", "search-decoration authority keeps precise authored selector" } },
    }) |scope| {
        const item = b.addTest(.{ .root_module = scope[0], .filters = scope[1], .use_llvm = test_backend, .use_lld = test_backend });
        temporal_reset.dependOn(&b.addRunArtifact(item).step);
    }
    const button_css_certifier = b.createModule(.{
        .root_source_file = b.path("../zig-browser-css-intake/src/certified.zig"),
        .target = target,
        .optimize = optimize,
    });
    inline for (.{ "cascade", "dom", "layout" }) |dep|
        button_css_certifier.addImport(dep, intake.import_table.get(dep).?);
    const author_button_surface = b.createModule(.{
        .root_source_file = b.path("../zig-browser-css-intake/src/author_button_surface.zig"),
        .target = target,
        .optimize = optimize,
    });
    author_button_surface.addImport("cascade", intake.import_table.get("cascade").?);
    const button_ownership = b.step("test-button-where-author-surface", "Check specific ordinary type matching and separate actual author surface");
    inline for (.{
        .{ intake.import_table.get("cascade").?, "ordinary button type where retains both arms" },
        .{ button_css_certifier, "ordinary button type where retains the mixed authored selector" },
        .{ author_button_surface, "explicit author transparent button keeps computed appearance" },
    }) |scope| {
        const item = b.addTest(.{ .root_module = scope[0], .filters = &.{scope[1]}, .use_llvm = test_backend, .use_lld = test_backend });
        button_ownership.dependOn(&b.addRunArtifact(item).step);
    }
    const spin_reset_certifier = b.createModule(.{
        .root_source_file = b.path("../zig-browser-css-intake/src/certified.zig"),
        .target = target,
        .optimize = optimize,
    });
    inline for (.{ "cascade", "dom", "layout" }) |dep|
        spin_reset_certifier.addImport(dep, intake.import_table.get(dep).?);
    const dormant_spin = b.step("test-dormant-spin-reset", "Check independent actual owner cohort, source-ordered duplicates, and prior button cascade");
    inline for (.{
        .{ source_epoch, &.{ "spin proof does not borrow separate temporal absence", "separate temporal attached owner cohort" } },
        .{ intake.import_table.get("cascade").?, &.{ "independent dormant spin pair retains exact terminals", "ordinary button type where retains both arms" } },
        .{ spin_reset_certifier, &.{ "dormant spin reset preserves duplicate author order", "ordinary button type where retains the mixed authored selector" } },
    }) |scope| {
        const item = b.addTest(.{ .root_module = scope[0], .filters = scope[1], .use_llvm = test_backend, .use_lld = test_backend });
        dormant_spin.dependOn(&b.addRunArtifact(item).step);
    }
    const independent_fit_gate = b.createModule(.{
        .root_source_file = b.path("../zig-browser-css-intake/src/independent_fit_height_test.zig"),
        .target = target,
        .optimize = optimize,
    });
    inline for (.{ "cascade", "dom", "layout" }) |dep|
        independent_fit_gate.addImport(dep, intake.import_table.get(dep).?);
    const independent_fit = b.step("test-independent-block-fit", "Check author height retention and genuine computed no-box ownership");
    const fit_test = b.addTest(.{
        .root_module = independent_fit_gate,
        .filters = &.{"independent block fit"},
        .use_llvm = test_backend,
        .use_lld = test_backend,
    });
    independent_fit.dependOn(&b.addRunArtifact(fit_test).step);
    const archive_measurement_handoff = b.step("test-archive-render-handoff", "Check cold archive work ticket, exact resume and allocation rollback");
    const archive_handoff_test = b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("../zig-browser-css-intake/src/archive_render_handoff.zig"),
            .target = target,
            .optimize = optimize,
        }),
        .use_llvm = test_backend,
        .use_lld = test_backend,
    });
    archive_measurement_handoff.dependOn(&b.addRunArtifact(archive_handoff_test).step);
    const ownership_controls = b.step("test-document-owners", "Check retained source geometry, aperture and actual paint/action ordering");
    const owner_paint = b.addTest(.{
        .root_module = painter,
        .filters = &.{"document aperture keeps ordinary serialized action keys"},
        .use_llvm = test_backend,
        .use_lld = test_backend,
    });
    ownership_controls.dependOn(&b.addRunArtifact(owner_paint).step);
    inline for (.{
        .{ "../zig-browser-css-intake/src/document_owners.zig", "extent and stable owner keys", false },
        .{ "../zig-browser-css-intake/src/geometry_records.zig", "", true },
    }) |control| {
        const leaf = b.createModule(.{ .root_source_file = b.path(control[0]), .target = target, .optimize = optimize });
        leaf.addImport("layout", intake.import_table.get("layout").?);
        const suite = b.addTest(.{
            .root_module = leaf,
            .filters = if (control[2]) &.{
                "authored geometry keys never alias",
                "geometry lease rejects capacity",
                "registered layout output and line references",
            } else &.{control[1]},
            .use_llvm = test_backend,
            .use_lld = test_backend,
        });
        ownership_controls.dependOn(&b.addRunArtifact(suite).step);
    }
    const material_owners = b.step("test-document-material-owners", "Check the real completed collector, counted material, and legacy painter aperture");
    inline for (.{
        .{ "../zig-browser-css-intake/src/render_owner_storage.zig", "collector storage charges both buffers" },
        .{ "../zig-browser-css-intake/src/render_owner_scratch.zig", "counted scratch keeps exactly one stable authored slot" },
        .{ "src/paint_owner_workspace.zig", "paint workspace charges the complete original count" },
    }) |motion_test| {
        const leaf = b.createModule(.{ .root_source_file = b.path(motion_test[0]), .target = target, .optimize = optimize });
        const checking = b.addTest(.{ .root_module = leaf, .filters = &.{motion_test[1]}, .use_llvm = test_backend, .use_lld = test_backend });
        material_owners.dependOn(&b.addRunArtifact(checking).step);
    }
    const material_aperture_test = b.addTest(.{
        .root_module = painter,
        .filters = &.{ "document aperture keeps ordinary serialized action keys", "buffered native metadata" },
        .use_llvm = test_backend,
        .use_lld = test_backend,
    });
    material_owners.dependOn(&b.addRunArtifact(material_aperture_test).step);
    const material_grid_test = b.addTest(.{
        .root_module = intake.import_table.get("layout").?,
        .filters = &.{"owned grid flow lays out nested text at the solved fractional column span"},
        .use_llvm = test_backend,
        .use_lld = test_backend,
    });
    material_owners.dependOn(&b.addRunArtifact(material_grid_test).step);
    const steps_material_owner = b.step("test-original-steps-material", "Check genuine source controls and prior native painter ownership");
    steps_material_owner.dependOn(material_owners);
    const copy_material = b.createModule(.{
        .root_source_file = b.path("../zig-browser-css-intake/src/owned_steps_copy_material.zig"),
        .target = target,
        .optimize = optimize,
    });
    copy_material.addImport("dom", intake.import_table.get("dom").?);
    copy_material.addImport("cascade", intake.import_table.get("cascade").?);
    copy_material.addImport("layout", intake.import_table.get("layout").?);
    const copy_check = b.addTest(.{
        .root_module = copy_material,
        .filters = &.{ "real Copy source keeps the enabled button", "authored Copy calculated top retains" },
        .use_llvm = test_backend,
        .use_lld = test_backend,
    });
    steps_material_owner.dependOn(&b.addRunArtifact(copy_check).step);
    inline for (.{
        .{ "../zig-browser-css-intake/src/ordered_stroke_taps.zig", &[_][]const u8{ "retained device taps keep repeated passes", "a local quarter stroke resolves radii" } },
        .{ "../zig-browser-css-intake/src/retained_wide_stroke.zig", &[_][]const u8{"the same stable visual source"} },
        .{ "../zig-browser-css-intake/src/owned_steps_final_aperture.zig", &[_][]const u8{"final aperture borrows its independently measured PRE payload"} },
        .{ "../zig-browser-css-intake/src/ordinary_relative_grid_offer.zig", &[_][]const u8{"zero-offset relative parent lends inline flow"} },
        .{ "src/wide_stroke_prefix.zig", &[_][]const u8{"rounded center strip establishes real prior"} },
    }) |step| {
        const leaf = b.createModule(.{ .root_source_file = b.path(step[0]), .target = target, .optimize = optimize });
        leaf.addImport("dom", intake.import_table.get("dom").?);
        leaf.addImport("layout", intake.import_table.get("layout").?);
        leaf.addImport("cascade", intake.import_table.get("cascade").?);
        const suite = b.addTest(.{ .root_module = leaf, .filters = step[1], .use_llvm = test_backend, .use_lld = test_backend });
        steps_material_owner.dependOn(&b.addRunArtifact(suite).step);
    }
    const source_optics = b.addTest(.{
        .root_module = intake.import_table.get("cascade").?,
        .filters = &.{ "the actual winning foreground retains independent fractional alpha", "the actual winning foreground retains direct inline or var Lab with real priority" },
        .use_llvm = test_backend,
        .use_lld = test_backend,
    });
    steps_material_owner.dependOn(&b.addRunArtifact(source_optics).step);
    const layout_owner_gate = b.step("test-document-layout-owner", "Verify counted ordinary scratch, source-order graph, authored layout and old cap");
    const owner_layout_module = intake.import_table.get("layout").?;
    const seams = .{
        .{ "../zig-browser-css-intake/src/normal_position_projection.zig", &[_][]const u8{ "published positioned projection", "each projection reservation", "static single phase validates" }, false },
        .{ "../zig-browser-css-intake/src/document_layout_links.zig", &[_][]const u8{"graph retains an earlier layout dependency"}, false },
        .{ "tests/document-layout-owner/actual_authored_flat_document.zig", &[_][]const u8{"full ordinary geometry keeps authored 262-row dependency"}, true },
    };
    inline for (seams) |seam| {
        const leaf = b.createModule(.{ .root_source_file = b.path(seam[0]), .target = target, .optimize = optimize });
        leaf.addImport("layout", owner_layout_module);
        leaf.addImport("cascade", intake.import_table.get("cascade").?);
        if (seam[2]) {
            leaf.addImport("dom", intake.import_table.get("dom").?);
            const source_attributes = b.createModule(.{
                .root_source_file = b.path("../zig-browser-css-intake/src/source_attributes.zig"),
                .target = target,
                .optimize = optimize,
            });
            source_attributes.addImport("dom", intake.import_table.get("dom").?);
            source_attributes.addImport("cascade", intake.import_table.get("cascade").?);
            leaf.addImport("source_attributes", source_attributes);
        }
        const check = b.addTest(.{ .root_module = leaf, .filters = seam[1], .use_llvm = test_backend, .use_lld = test_backend });
        layout_owner_gate.dependOn(&b.addRunArtifact(check).step);
    }
    const ordinary_controls = b.addTest(.{
        .root_module = owner_layout_module,
        .filters = &.{ "counted preparation", "explicit flat document" },
        .use_llvm = test_backend,
        .use_lld = test_backend,
    });
    layout_owner_gate.dependOn(&b.addRunArtifact(ordinary_controls).step);
    const passive_head = b.step("test-recovered-passive-head", "Check ordinary passive recovered sheet metadata and active capture order");
    const recovered_head_probe = b.createModule(.{
        .root_source_file = b.path("src/recovered_stylesheet_activity_test.zig"),
        .target = target,
        .optimize = optimize,
    });
    recovered_head_probe.addImport("browser_tree", tree);
    recovered_head_probe.addImport("intake", intake);
    inline for (.{ "layout", "cascade", "dom" }) |name| recovered_head_probe.addImport(name, intake.import_table.get(name).?);
    const passive_head_witness = b.addTest(.{
        .root_module = recovered_head_probe,
        .filters = &.{
            "recovered static head preserves exact passive sheets",
            "recovered passive head links do not spend a captured sheet slot",
        },
        .use_llvm = test_backend,
        .use_lld = test_backend,
    });
    passive_head.dependOn(&b.addRunArtifact(passive_head_witness).step);
    const passive_head_attrs = b.createModule(.{
        .root_source_file = b.path("../zig-browser-css-intake/src/source_attributes.zig"),
        .target = target,
        .optimize = optimize,
    });
    inline for (.{ "cascade", "dom" }) |name| passive_head_attrs.addImport(name, intake.import_table.get(name).?);
    const activity_witness = b.addTest(.{
        .root_module = passive_head_attrs,
        .filters = &.{"recovered sheet inactivity is authored evidence"},
        .use_llvm = test_backend,
        .use_lld = test_backend,
    });
    passive_head.dependOn(&b.addRunArtifact(activity_witness).step);
    const tests = b.step("test", "Exercise the real Sluice/CSS/Burin executable against local fixtures");
    tests.dependOn(passive_head);
    tests.dependOn(window_checks_step);
    tests.dependOn(form_result_step);
    tests.dependOn(layout_owner_gate);
    tests.dependOn(material_owners);
    tests.dependOn(&b.addRunArtifact(copy_check).step);
    tests.dependOn(ownership_controls);
    tests.dependOn(&integration.step);
    tests.dependOn(journey_step);
    tests.dependOn(&b.addRunArtifact(b.addTest(.{ .root_module = transport, .use_llvm = test_backend, .use_lld = test_backend })).step);
    const diagnostic_stream = b.addSystemCommand(&.{ "python3", "-B", "tests/diagnostic_stream.py" });
    diagnostic_stream.addArtifactArg(cli);
    tests.dependOn(&diagnostic_stream.step);
    const paired_svg = b.addSystemCommand(&.{ "python3", "-B", "tests/positioned_svg_opacity.py" });
    paired_svg.addArtifactArg(cli);
    tests.dependOn(&paired_svg.step);
    const signed_mask = b.addSystemCommand(&.{ "python3", "-B", "tests/signed_svg_mask.py" });
    signed_mask.addArtifactArg(cli);
    tests.dependOn(&signed_mask.step);
    const positioned_strut = b.addSystemCommand(&.{ "python3", "-B", "tests/positioned_leading_strut.py" });
    positioned_strut.addArtifactArg(cli);
    tests.dependOn(&positioned_strut.step);
    const xml_unit = b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/static_xhtml.zig"),
            .target = target,
            .optimize = optimize,
        }),
        .use_llvm = test_backend,
        .use_lld = test_backend,
    });
    const xml_cli = b.addSystemCommand(&.{ "python3", "-B", "tests/static_xhtml.py" });
    xml_cli.addArtifactArg(cli);
    const xml_step = b.step("test-static-xhtml", "Verify the bounded XML parser and MIME-specific snapshot");
    xml_step.dependOn(&b.addRunArtifact(xml_unit).step);
    xml_step.dependOn(&xml_cli.step);
    tests.dependOn(xml_step);
    tests.dependOn(&b.addRunArtifact(b.addTest(.{ .root_module = stable, .use_llvm = test_backend, .use_lld = test_backend })).step);
    const journey_unit = b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/journey_http.zig"),
            .target = target,
            .optimize = optimize,
        }),
        .use_llvm = test_backend,
        .use_lld = test_backend,
    });
    tests.dependOn(&b.addRunArtifact(journey_unit).step);
    if (b.option([]const u8, "chromium", "Pinned Chromium 158.0.8127.107 path for the stable page comparison")) |chromium| {
        const compare = b.addSystemCommand(&.{ "python3", "-B", "tests/stable_chromium.py", "--chromium", chromium, "--zig" });
        compare.addArtifactArg(cli);
        compare.addArg("--output");
        const report = compare.addOutputFileArg("stable-chromium.json");
        const install_evidence = b.addInstallFileWithDir(report, .prefix, "stable-chromium.json");
        const comparison = b.step("test-stable", "Compare the stable page interaction with pinned Chromium");
        comparison.dependOn(&install_evidence.step);

        const compare_reload = b.addSystemCommand(&.{ "python3", "-B", "tests/owned_reload.py", "--chromium", chromium, "--font-regular", font_regular, "--native" });
        compare_reload.addArtifactArg(cli);
        b.step("test-reload", "Compare native loopback reload, action and viewport behavior with pinned Chromium").dependOn(&compare_reload.step);
        const compare_conditional = b.addSystemCommand(&.{ "python3", "-B", "tests/conditional_journey.py", "--chromium", chromium, "--font", font_regular, "--native" });
        compare_conditional.addArtifactArg(cli);
        b.step("test-conditional-journey", "Compare linked stylesheet validators and actual wire bodies with pinned Chromium").dependOn(&compare_conditional.step);
        const compare_conditional_scroll = b.addSystemCommand(&.{ "python3", "-B", "tests/conditional_scroll_journey.py", "--chromium", chromium, "--font", font_regular, "--native" });
        compare_conditional_scroll.addArtifactArg(cli);
        b.step("test-conditional-scroll-journey", "Compare conditional stylesheet reload through history, resize and restored action geometry").dependOn(&compare_conditional_scroll.step);
        const classic_routes = b.addSystemCommand(&.{ "python3", "-B", "../zig-browser-compliance-v5/standards/integrated-v33/owned_classic_routes.py", "--chromium", chromium, "--font", font_regular, "--native" });
        classic_routes.addArtifactArg(cli);
        b.step("test-owned-classic-routes", "Compare exact authorized classic scripts per document and retained journey actions").dependOn(&classic_routes.step);
    }
    const point_tests = b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/point_border.zig"),
            .target = target,
            .optimize = optimize,
        }),
        .use_llvm = test_backend,
        .use_lld = test_backend,
    });
    tests.dependOn(&b.addRunArtifact(point_tests).step);
    const integral_mask = b.addTest(.{
        .root_module = painter,
        .use_llvm = test_backend,
        .use_lld = test_backend,
        .filters = &.{"actual integral SVG mask writer consumes owned partial gray alpha"},
    });
    const test_mask = b.step("test-integral-mask-paint", "Verify the actual integral SVG mask writer transaction");
    test_mask.dependOn(&b.addRunArtifact(integral_mask).step);
    tests.dependOn(test_mask);
    const point = b.addExecutable(.{ .name = "zig-point-border-probe", .root_module = b.createModule(.{
        .root_source_file = b.path("src/point_border_probe.zig"),
        .target = target,
        .optimize = optimize,
    }) });
    point.root_module.addImport("burin", burin.module("burin"));
    const install_point = b.addInstallArtifact(point, .{});
    const point_step = b.step("border-probe", "Build the test-only CSS point-border polygon probe");
    point_step.dependOn(&install_point.step);

    const formatting = b.addFmt(.{ .paths = &.{ b.path("build.zig"), b.path("build.zig.zon"), b.path("src") }, .check = true });
    const audit = b.step("audit", "Run formatting and loopback integration tests");
    audit.dependOn(tests);
    audit.dependOn(&formatting.step);

    const freestanding = b.step("freestanding", "Compile the painter and the host-neutral form pilot parts for aarch64-freestanding ReleaseSafe");
    freestanding.dependOn(&freestandingObject(b).step);
    audit.dependOn(freestanding);
}

fn freestandingObject(b: *std.Build) *std.Build.Step.Compile {
    const target = b.resolveTargetQuery(.{ .cpu_arch = .aarch64, .os_tag = .freestanding });
    const names = [_][]const u8{ "dom", "cascade", "layout", "browser_font_contract", "intake", "trusted_text", "browser_tree", "painter" };
    const roots = [_][]const u8{
        "../zig-headless/src/dom.zig",
        "../zig-browser-style/src/cascade.zig",
        "../zig-browser-layout/layout.zig",
        "../zig-browser-style/src/browser_font_contract.zig",
        "../zig-browser-css-intake/src/intake.zig",
        "../zig-browser-style/src/browser_font_backend.zig",
        "../zig-browser-html-oracle-v6/src/browser_tree.zig",
        "src/frame.zig",
    };
    var modules: [names.len]*std.Build.Module = undefined;
    // Each module may import the ones listed before it.
    for (roots, 0..) |root, i| {
        modules[i] = b.createModule(.{ .root_source_file = b.path(root), .target = target, .optimize = .ReleaseSafe });
        for (names[0..i], modules[0..i]) |name, module| modules[i].addImport(name, module);
    }
    const painter = modules[names.len - 1];
    painter.addImport("burin", b.dependency("burin", .{ .target = target, .optimize = .ReleaseSafe, .sluice = false }).module("burin"));
    const object = b.addObject(.{ .name = "zig_browser_styled_runtime_v3_freestanding", .root_module = b.createModule(.{
        .root_source_file = b.path("src/freestanding.zig"),
        .target = target,
        .optimize = .ReleaseSafe,
    }) });
    object.root_module.addImport("painter", painter);
    return object;
}

/// Zig 0.17.1's self-hosted backend never finishes on aarch64-macos, and its
/// memory grows until the machine fails.
fn refuseSelfHosted(b: *std.Build, option: []const u8) void {
    const host = b.graph.host.result;
    if (host.cpu.arch == .aarch64 and host.os.tag == .macos)
        std.process.fatal("-D{s} is refused on aarch64-macos: Zig 0.17.1's self-hosted backend never finishes there", .{option});
}
