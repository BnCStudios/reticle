const std = @import("std");

pub fn build(b: *std.Build) void {
    const browser = b.option([]const u8, "chromium", "Absolute path to a trusted, version-pinned headless Chromium") orelse "";
    const version = b.option([]const u8, "chromium-version", "Exact Chromium version") orelse "158.0.8127.107";
    const rasterizer = b.option([]const u8, "svg-rasterizer", "Absolute path to Inkscape for test-only SVG rasterization") orelse "";
    const strict = b.option(bool, "strict", "Fail if any enrolled native or paired result is missing or does not match") orelse false;
    const python = b.option([]const u8, "python", "Python interpreter for test drivers only") orelse "python3";
    const modes = [_]struct { name: []const u8, mode: []const u8, description: []const u8 }{
        .{ .name = "test-profile", .mode = "all", .description = "Build, audit, and run the scoped Chromium and standards profile" },
        .{ .name = "test-extended", .mode = "extended", .description = "Run established gates and per-fixture upstream and Chromium regression checks" },
        .{ .name = "test-native", .mode = "native", .description = "Build and audit Zig HTML/CSS/JS components" },
        .{ .name = "test-chromium", .mode = "chromium", .description = "Run the 230-case pinned Chromium differential" },
        .{ .name = "test-html-attributes", .mode = "html-attributes", .description = "Compare ordered HTML attributes, namespaces, and source spans" },
        .{ .name = "test-test262", .mode = "test262", .description = "Run the exact pinned Test262 subset" },
        .{ .name = "test-wpt-tree", .mode = "wpt-tree", .description = "Compare pinned upstream HTML tree fixtures against Zig and Chromium" },
        .{ .name = "test-wpt", .mode = "wpt", .description = "Run the pinned WPT pixel reftest diagnostic (not official wptrunner)" },
    };
    const wpt_git = b.option([]const u8, "wpt-git", "Pinned WPT checkout with commit metadata") orelse "";
    const wpt_source = b.option([]const u8, "wpt-source", "Full extracted pinned WPT source archive") orelse "";
    const test262 = b.option([]const u8, "test262", "Full pinned Test262 Git checkout") orelse "";
    const css_shards = b.option(u32, "css-shards", "Number of deterministic CSS shards") orelse 32;
    const css_jobs = b.option(u32, "css-jobs", "Number of concurrent CSS workers (1–8)") orelse 4;
    const css_shard = b.option(u32, "css-shard", "Select one CSS shard by index") orelse 0;
    const full_catalog = b.option(bool, "wpt-catalog", "Generate the official WPT catalog in addition to execution lanes") orelse false;
    const upstream = b.addSystemCommand(&.{
        python,         "-B",                        "upstream.py",  "--zig",                    b.graph.zig_exe,
        "--wpt-git",    wpt_git,                     "--wpt-source", wpt_source,                 "--test262",
        test262,        "--chromium",                browser,        "--svg-rasterizer",         rasterizer,
        "--css-shards", b.fmt("{d}", .{css_shards}), "--css-shard",  b.fmt("{d}", .{css_shard}),
    });
    upstream.addArgs(&.{ "--css-jobs", b.fmt("{d}", .{css_jobs}) });
    if (full_catalog) upstream.addArg("--official-catalog");
    if (b.option([]const u8, "upstream-baseline", "Baseline directory with wide_html/js/css reports")) |baseline| {
        upstream.addArgs(&.{ "--baseline", baseline });
    }
    if (b.option([]const u8, "wpt-manifest", "Reuse an official full WPT manifest from the pinned commit")) |manifest| {
        upstream.addArgs(&.{ "--wpt-manifest", manifest });
    }
    if (strict) upstream.addArg("--strict");
    upstream.setCwd(b.path("."));
    const wide = b.step("test-upstream", "Inventory broad upstream suites and execute the safely supported HTML, CSS, and JS lanes");
    wide.dependOn(&upstream.step);

    const mode_harness = b.addExecutable(.{
        .name = "zig-test262-mode-harness",
        .root_module = b.createModule(.{
            .root_source_file = b.path("../zig-browser-compliance-v5/standards/harness.zig"),
            .target = b.graph.host,
            .optimize = .ReleaseSafe,
        }),
    });
    mode_harness.root_module.addImport("vm", b.createModule(.{
        .root_source_file = b.path("../zig-browser-js-core-v4/src/vm.zig"),
        .target = b.graph.host,
        .optimize = .ReleaseSafe,
    }));
    const mode_gate = b.addSystemCommand(&.{
        python,     "-B",                                  "../zig-browser-compliance-v5/standards/test262_modes_v16.py",
        "--repo",   test262,                               "--chromium",
        browser,    "--baseline",                          "../zig-browser-compliance-v5/standards/wide_js_report_v15.json",
        "--output", "zig-out/upstream/test262-modes.json", "--harness",
    });
    mode_gate.addArtifactArg(mode_harness);
    if (strict) mode_gate.addArg("--strict");
    mode_gate.setCwd(b.path("."));
    const mode_step = b.step("test-test262-modes", "Run frozen Test262 scripts by mode and verify error phase");
    mode_step.dependOn(&mode_gate.step);

    const bigint_gate = b.addSystemCommand(&.{
        python,     "-B",                                   "../zig-browser-compliance-v5/standards/bigint_test262_v17.py",
        "--repo",   test262,                                "--chromium",
        browser,    "--frozen",                             "../zig-browser-compliance-v5/standards/wide_js_report_v16.json",
        "--output", "zig-out/upstream/test262-bigint.json", "--harness",
    });
    bigint_gate.addArtifactArg(mode_harness);
    if (strict) bigint_gate.addArg("--strict");
    bigint_gate.setCwd(b.path("."));
    const bigint_step = b.step("test-test262-bigint", "Inventory and compare closed-grammar upstream BigInt fixtures");
    bigint_step.dependOn(&bigint_gate.step);

    const fragment_cli = b.addExecutable(.{
        .name = "zig-html-fragment-test",
        .root_module = b.createModule(.{
            .root_source_file = b.path("../zig-browser-html-oracle-v6/src/main.zig"),
            .target = b.graph.host,
            .optimize = .ReleaseSafe,
        }),
    });
    fragment_cli.root_module.addImport("dom", b.createModule(.{
        .root_source_file = b.path("../zig-headless/src/dom.zig"),
        .target = b.graph.host,
        .optimize = .ReleaseSafe,
    }));
    // This is the real HTML CLI, whose parser observation modes import js_vm.
    // Keep the module graph consistent with the HTML-oracle package build.
    fragment_cli.root_module.addImport("js_vm", b.createModule(.{
        .root_source_file = b.path("../zig-browser-js-core-v4/src/vm.zig"),
        .target = b.graph.host,
        .optimize = .ReleaseSafe,
    }));
    const fragments_gate = b.addSystemCommand(&.{
        python,     "-B",                                   "../zig-browser-compliance-v5/standards/wide_html_fragments_v16.py",
        "--source", wpt_git,                                "--source-files",
        wpt_source, "--chromium",                           browser,
        "--output", "zig-out/upstream/html-fragments.json", "--zig",
    });
    fragments_gate.addArtifactArg(fragment_cli);
    if (!strict) fragments_gate.addArg("--allow-reference-splits");
    fragments_gate.setCwd(b.path("."));
    const fragments_step = b.step("test-html-fragments", "Compare inert pinned WPT HTML fragments to Zig and Chromium");
    fragments_step.dependOn(&fragments_gate.step);

    const sealed_css_inventory = b.option([]const u8, "css-sealed-inventory", "Exact checkpoint-15 CSS inventory generated by test-upstream") orelse "";
    // This gate builds the actual Zig observation executables and replays exact
    // hashes of all previously credited CSSOM and CSS Color WPT fixtures.
    const cssom_style = b.createModule(.{
        .root_source_file = b.path("../zig-browser-style/src/cascade.zig"),
        .target = b.graph.host,
        .optimize = .ReleaseSafe,
    });
    const cssom_grid_tracks = b.createModule(.{
        .root_source_file = b.path("../zig-browser-layout/grid_tracks.zig"),
        .target = b.graph.host,
        .optimize = .ReleaseSafe,
    });
    const retained_cssom = b.addSystemCommand(&.{
        python,      "-B",                      "../zig-browser-compliance-v5/standards/goal-css57/retain-cssom.py",
        "--source",  wpt_source,                "--wpt-git",
        wpt_git,     "--inventory",             sealed_css_inventory,
        "--workers", b.fmt("{d}", .{css_jobs}),
    });
    const retained_cssom_probes = .{
        .{ "--specified", "cssom_probe.zig", "zig-cssom-retain-specified" },
        .{ "--computed", "cssom_computed_probe.zig", "zig-cssom-retain-computed" },
        .{ "--color", "color_cssom_cli.zig", "zig-cssom-retain-color" },
    };
    inline for (retained_cssom_probes) |probe| {
        const probe_module = b.createModule(.{
            .root_source_file = b.path("../zig-browser-style/src/" ++ probe[1]),
            .target = b.graph.host,
            .optimize = .ReleaseSafe,
        });
        if (comptime std.mem.eql(u8, probe[0], "--specified")) probe_module.addImport("cascade", cssom_style);
        if (comptime std.mem.eql(u8, probe[0], "--computed")) probe_module.addImport("grid_tracks", cssom_grid_tracks);
        const artifact = b.addExecutable(.{ .name = probe[2], .root_module = probe_module, .use_llvm = false, .use_lld = false });
        retained_cssom.addArg(probe[0]);
        retained_cssom.addArtifactArg(artifact);
    }
    retained_cssom.addArgs(&.{ "--output", "zig-out/upstream/cssom-retention-v57.json.gz" });
    retained_cssom.setCwd(b.path("."));
    b.step("test-cssom-retention", "Replay all 663 previously credited WPT CSSOM and CSS Color fixture variants").dependOn(&retained_cssom.step);

    const styled_candidate = b.option([]const u8, "styled-candidate", "Absolute path to a verified local zig-styled-browser executable") orelse "";
    const css_shard_list = b.option([]const u8, "css-shard-list", "Comma-separated deterministic CSS shard indices") orelse "1";
    const css_output = b.option([]const u8, "css-shard-output", "New directory for immutable CSS shard reports") orelse "zig-out/upstream/expanded-css";
    const expanded_css = b.addSystemCommand(&.{
        python,                    "-B",                 "../zig-browser-compliance-v5/standards/wide_css_batch_v16.py",
        "--git-tree",              wpt_git,              "--source",
        wpt_source,                "--chromium",         browser,
        "--inventory",             sealed_css_inventory, "--zig",
        styled_candidate,          "--svg-rasterizer",   rasterizer,
        "--output-directory",      css_output,           "--jobs",
        b.fmt("{d}", .{css_jobs}), "--shards",
    });
    var shard_values = std.mem.tokenizeScalar(u8, css_shard_list, ',');
    while (shard_values.next()) |value| expanded_css.addArg(value);
    if (strict) expanded_css.addArg("--strict");
    expanded_css.setCwd(b.path("."));
    const expanded_css_step = b.step("test-css-shards", "Execute additional sealed WPT CSS shard baselines");
    expanded_css_step.dependOn(&expanded_css.step);

    const css_reference_reports = b.option([]const u8, "css-reference-reports", "Comma-separated pinned direct Chromium shard reports") orelse "";
    const native_css = b.addSystemCommand(&.{
        python,         "-B",             "../zig-browser-compliance-v5/standards/replay_css_references_v23.py",
        "--git-tree",   wpt_git,          "--source",
        wpt_source,     "--inventory",    sealed_css_inventory,
        "--zig",        styled_candidate, "--svg-rasterizer",
        rasterizer,     "--jobs",         b.fmt("{d}", .{css_jobs}),
        "--all-native", "--output",       "zig-out/upstream/css-sealed-native.json",
        "--reports",
    });
    var css_reports = std.mem.tokenizeScalar(u8, css_reference_reports, ',');
    while (css_reports.next()) |report| native_css.addArg(report);
    native_css.setCwd(b.path("."));
    const native_css_step = b.step("test-css-sealed-native", "Run every sealed static CSS pair in Zig and compare available pinned Chromium references");
    native_css_step.dependOn(&native_css.step);

    const styled_baseline = b.option([]const u8, "styled-baseline", "Immutable prior zig-styled-browser for controlled boundary comparisons") orelse "";
    const retention_dir = "../zig-browser-compliance-v5/standards/";
    const render_retention = b.addSystemCommand(&.{ python, "-B" });
    render_retention.addFileArg(b.path(retention_dir ++ "move37-container-v79/diff-optout.py"));
    render_retention.addArg("--ledger");
    render_retention.addFileArg(b.path(retention_dir ++ "goal-css77/render-retention.json.gz"));
    render_retention.addArgs(&.{ "--wpt", wpt_source, "--baseline" });
    render_retention.addFileArg(.{ .cwd_relative = styled_baseline });
    render_retention.addArg("--candidate");
    render_retention.addFileArg(.{ .cwd_relative = styled_candidate });
    render_retention.addArgs(&.{ "--jobs", b.fmt("{d}", .{css_jobs}), "--output" });
    const retention_report = render_retention.addOutputFileArg("static-render-retention.json");
    // The driver verifies the Git object ID of every WPT input. Do not reuse a
    // cached result when the extracted corpus (or the system font) has changed.
    render_retention.has_side_effects = true;
    const retain_renders = b.step("test-static-render-retention", "Check 2067 pinned default-profile inputs against the prior native renderer");
    retain_renders.dependOn(&b.addInstallFileWithDir(retention_report, .prefix, "upstream/static-render-retention.json").step);

    const captured_reftests = b.addSystemCommand(&.{ python, "-B" });
    captured_reftests.addFileArg(b.path(retention_dir ++ "linked-reftests-v87/replay.py"));
    captured_reftests.addArgs(&.{ "--wpt", wpt_source, "--wpt-git", wpt_git, "--helper" });
    captured_reftests.addFileArg(b.path(retention_dir ++ "wide_css.py"));
    captured_reftests.addArg("--prior");
    captured_reftests.addFileArg(b.path(retention_dir ++ "goal-css86/release-css-all-v86.json"));
    captured_reftests.addArg("--renderer");
    captured_reftests.addFileArg(.{ .cwd_relative = styled_candidate });
    captured_reftests.addArg("--chromium");
    captured_reftests.addFileArg(.{ .cwd_relative = browser });
    if (rasterizer.len != 0) captured_reftests.addArgs(&.{ "--rasterizer", rasterizer });
    captured_reftests.addArgs(&.{ "--include-recovered", "--jobs", b.fmt("{d}", .{css_jobs}), "--out" });
    const linked_reftest_report = captured_reftests.addOutputFileArg("linked-reftests.json.gz");
    captured_reftests.has_side_effects = true;
    const replay_linked_reftests = b.step("test-linked-reftests", "Run pinned script-free original WPT pairs with closed linked CSS");
    replay_linked_reftests.dependOn(&b.addInstallFileWithDir(linked_reftest_report, .prefix, "upstream/linked-reftests.json.gz").step);

    const snapshot_nodes_gate = b.addSystemCommand(&.{
        python,          "--",                                   "../zig-browser-compliance-v5/standards/document_nodes_v20.py",
        "--chromium",    browser,                                "--old-zig",
        styled_baseline, "--zig",                                styled_candidate,
        "--output",      "zig-out/upstream/document-nodes.json",
    });
    snapshot_nodes_gate.setCwd(b.path("."));
    const snapshot_nodes_step = b.step("test-document-nodes", "Check document capacity, rejected boundaries, and Chromium render");
    snapshot_nodes_step.dependOn(&snapshot_nodes_gate.step);

    const cylindrical_gate = b.addSystemCommand(&.{
        python,           "--",            "../zig-browser-compliance-v5/standards/cylindrical_colors_v21.py",
        "--git-tree",     wpt_git,         "--source",
        wpt_source,       "--chromium",    browser,
        "--old-zig",      styled_baseline, "--zig",
        styled_candidate, "--output",      "zig-out/upstream/cylindrical-colors.json",
    });
    if (strict) cylindrical_gate.addArg("--strict");
    cylindrical_gate.setCwd(b.path("."));
    const cylindrical_step = b.step("test-cylindrical-colors", "Compare pinned HSL/HWB literals to Chromium and native paint");
    cylindrical_step.dependOn(&cylindrical_gate.step);

    const media_ranges_gate = b.addSystemCommand(&.{
        python,          "--",          "../zig-browser-compliance-v5/standards/media_ranges_v22.py",
        "--chromium",    browser,       "--baseline",
        styled_baseline, "--candidate", styled_candidate,
        "--wpt-git",     wpt_git,       "--source",
        wpt_source,      "--output",    "zig-out/upstream/media-ranges.json",
    });
    media_ranges_gate.setCwd(b.path("."));
    const media_ranges_step = b.step("test-media-ranges", "Compare media viewport ranges and relative thresholds against Chromium");
    media_ranges_step.dependOn(&media_ranges_gate.step);

    const font_lengths_gate = b.addSystemCommand(&.{
        python,          "-B",          "../zig-browser-compliance-v5/standards/font_lengths_v23.py",
        "--chromium",    browser,       "--baseline",
        styled_baseline, "--candidate", styled_candidate,
        "--wpt-git",     wpt_git,       "--source",
        wpt_source,      "--output",    "zig-out/upstream/font-lengths.json",
    });
    font_lengths_gate.setCwd(b.path("."));
    const font_lengths_step = b.step("test-font-lengths", "Compare computed CSS font-relative box paint and stable restyling against Chromium");
    font_lengths_step.dependOn(&font_lengths_gate.step);

    const sri_report = "zig-out/upstream/stylesheet-integrity-chromium.json";
    const sri_reference = b.addSystemCommand(&.{
        python,       "-B",    "../zig-browser-compliance-v5/standards/linked-css-v24/reference.py",
        "--chromium", browser, "--output",
        sri_report,
    });
    sri_reference.setCwd(b.path("."));
    const sri_compare = b.addSystemCommand(&.{
        python,     "-B",             "../zig-browser-compliance-v5/standards/linked-css-v24/native.py",
        "--native", styled_candidate, "--reference",
        sri_report, "--output",       "zig-out/upstream/stylesheet-integrity-paired.json",
    });
    sri_compare.setCwd(b.path("."));
    sri_compare.step.dependOn(&sri_reference.step);
    const sri_step = b.step("test-stylesheet-integrity", "Compare same-origin stylesheet integrity and actual style application against Chromium");
    sri_step.dependOn(&sri_compare.step);

    const motion_gate = b.addSystemCommand(&.{
        python,           "-B",         "../zig-browser-compliance-v5/standards/linked-css-v25/motion.py",
        "--chromium",     browser,      "--candidate",
        styled_candidate, "--baseline", styled_baseline,
        "--git",          wpt_git,      "--source",
        wpt_source,       "--output",   "zig-out/upstream/reduced-motion.json",
    });
    motion_gate.setCwd(b.path("."));
    const motion_step = b.step("test-reduced-motion", "Compare reduced-motion styles and projected WPT clauses in both preference modes");
    motion_step.dependOn(&motion_gate.step);

    const bootstrap_css = b.option([]const u8, "bootstrap-css", "The exact frozen Bootstrap CSS for keyframes projections") orelse "";
    const keyframes_gate = b.addSystemCommand(&.{
        python,           "-B",       "../zig-browser-compliance-v5/standards/keyframes-v26/keyframes_diff.py",
        "--chromium",     browser,    "--native",
        styled_candidate, "--source", bootstrap_css,
        "--wpt-git",      wpt_git,    "--wpt-source",
        wpt_source,       "--output", "zig-out/upstream/keyframes.json",
    });
    keyframes_gate.setCwd(b.path("."));
    const keyframes_step = b.step("test-keyframes", "Compare keyframes definition and inert paint with Chromium");
    keyframes_step.dependOn(&keyframes_gate.step);

    const cert_gate = b.addSystemCommand(&.{
        python,           "-B",                                  "../zig-browser-compliance-v5/standards/certified-css-v27/certified_diff.py",
        "--chromium",     browser,                               "--native",
        styled_candidate, "--source",                            bootstrap_css,
        "--output",       "zig-out/upstream/certified-css.json",
    });
    cert_gate.setCwd(b.path("."));
    const cert_step = b.step("test-certified-css", "Verify conservative static stylesheet certification against Chromium");
    cert_step.dependOn(&cert_gate.step);
    const cert_guard = b.addSystemCommand(&.{
        python,           "-B",       "../zig-browser-compliance-v5/standards/certified-css-v27/proof_refusal.py",
        "--chromium",     browser,    "--native",
        styled_candidate, "--output", "zig-out/upstream/certified-css-refusal.json",
    });
    cert_guard.setCwd(b.path("."));
    cert_step.dependOn(&cert_guard.step);

    const compact_css = b.addSystemCommand(&.{
        python,           "-B",                                "../zig-browser-compliance-v5/standards/compact-css-v28/compact_diff.py",
        "--chromium",     browser,                             "--native",
        styled_candidate, "--source",                          bootstrap_css,
        "--output",       "zig-out/upstream/compact-css.json",
    });
    compact_css.setCwd(b.path("."));
    const compact_css_step = b.step("test-compact-css", "Verify large native custom-property rosters and conservative attribute admission");
    compact_css_step.dependOn(&compact_css.step);
    const dependency_gate = b.addSystemCommand(&.{
        python,           "-B",       "../zig-browser-compliance-v5/standards/compact-css-v28/dependency_gate.py",
        "--chromium",     browser,    "--native",
        styled_candidate, "--output", "zig-out/upstream/css-dependencies.json",
    });
    dependency_gate.setCwd(b.path("."));
    compact_css_step.dependOn(&dependency_gate.step);

    const scheme_gate = b.addSystemCommand(&.{
        python,           "-B",       "../zig-browser-compliance-v5/standards/color-scheme-v29/scheme_diff.py",
        "--chromium",     browser,    "--native",
        styled_candidate, "--output", "zig-out/upstream/color-scheme-paired.json",
    });
    scheme_gate.setCwd(b.path("."));
    const scheme_step = b.step("test-color-scheme", "Compare inherited color schemes and authored native palette paint against Chromium");
    scheme_step.dependOn(&scheme_gate.step);

    const mixed_gate = b.addSystemCommand(&.{
        python,           "-B",                                     "../zig-browser-compliance-v5/standards/color-scheme-v29/mixed_diff.py",
        "--chromium",     browser,                                  "--native",
        styled_candidate, "--source",                               bootstrap_css,
        "--output",       "zig-out/upstream/mixed-css-paired.json",
    });
    mixed_gate.setCwd(b.path("."));
    const mixed_step = b.step("test-mixed-css", "Compare byte-exact mixed ordinary and custom CSS rules against Chromium");
    mixed_step.dependOn(&mixed_gate.step);

    const dashboard = b.option([]const u8, "dashboard-capture", "Directory of the three exact frozen Bootstrap replay resources") orelse "";
    const fixed_first_frame = b.step("test-fixed-first-frame", "Check frozen Bootstrap first-frame scroll evidence and the native admission frontier");
    const scroll_font = b.addSystemCommand(&.{
        python,       "-B",       "../zig-browser-compliance-v5/standards/first-frame-v32/scroll_font_reference.py",
        "--chromium", browser,    "--captures",
        dashboard,    "--output",
    });
    scroll_font.setCwd(b.path("."));
    _ = scroll_font.addOutputFileArg("scroll-font-reference.json");
    fixed_first_frame.dependOn(&scroll_font.step);
    const dashboard_gate = b.addSystemCommand(&.{
        python,     "-B",             "../zig-browser-compliance-v5/standards/first-frame-v32/native_dashboard_gate.py",
        "--native", styled_candidate, "--captures",
        dashboard,  "--output",
    });
    dashboard_gate.setCwd(b.path("."));
    _ = dashboard_gate.addOutputFileArg("native-dashboard-gate.json");
    fixed_first_frame.dependOn(&dashboard_gate.step);
    const first_frame_dir = "../zig-browser-compliance-v5/standards/first-frame-v32/";
    scroll_font.addFileInput(b.path(first_frame_dir ++ "scroll_font_reference.py"));
    dashboard_gate.addFileInput(b.path(first_frame_dir ++ "native_dashboard_gate.py"));
    dashboard_gate.addFileInput(b.path(first_frame_dir ++ "scroll_font_reference.py"));
    scroll_font.addFileInput(.{ .cwd_relative = browser });
    dashboard_gate.addFileInput(.{ .cwd_relative = styled_candidate });
    for ([_][]const u8{ "new-dashboard.html", "bootstrap.min.css", "dashboard.css" }) |name| {
        const fixture: std.Build.LazyPath = .{ .cwd_relative = b.pathJoin(&.{ dashboard, name }) };
        scroll_font.addFileInput(fixture);
        dashboard_gate.addFileInput(fixture);
    }

    const integrated_dir = "../zig-browser-compliance-v5/standards/integrated-v33/";
    const integration = b.step("test-integrated-browser", "Compare the native body profile and offline interactive story to pinned Chromium");
    const body_gate = b.addSystemCommand(&.{ python, "-B" });
    body_gate.addFileArg(b.path(integrated_dir ++ "body_flow_diff.py"));
    body_gate.addArg("--native");
    body_gate.addFileArg(.{ .cwd_relative = styled_candidate });
    body_gate.addArg("--chromium");
    body_gate.addFileArg(.{ .cwd_relative = browser });
    body_gate.addArgs(&.{ "--rasterizer", rasterizer, "--strict", "--output" });
    _ = body_gate.addOutputFileArg("body-flow.json");
    integration.dependOn(&body_gate.step);

    const story_gate = b.addSystemCommand(&.{ python, "-B" });
    story_gate.addFileArg(b.path(integrated_dir ++ "integrated_story.py"));
    story_gate.addArg("--native");
    story_gate.addFileArg(.{ .cwd_relative = styled_candidate });
    story_gate.addArg("--chromium");
    story_gate.addFileArg(.{ .cwd_relative = browser });
    story_gate.addArg("--output");
    _ = story_gate.addOutputFileArg("integrated-story.json");
    integration.dependOn(&story_gate.step);

    const regular_face = b.option([]const u8, "font-regular", "Exact pinned local Noto Sans Regular for the trusted profile") orelse "";
    const bold_face = b.option([]const u8, "font-bold", "Exact pinned local Noto Sans Bold for the trusted profile") orelse "";
    // Keep the mixed-script differential separate from the offline story.
    // In diagnostic mode only the script-free control is a hard gate.
    const trace_journey = b.step("trace-product-journey", "Compare linked CSS, script and click in one local journey against Chromium (-Dstrict to require every stage)");
    const journey = b.addSystemCommand(&.{ python, "-B" });
    journey.addFileArg(b.path(integrated_dir ++ "product_journey.py"));
    journey.addArg("--native");
    journey.addFileArg(.{ .cwd_relative = styled_candidate });
    journey.addArg("--chromium");
    journey.addFileArg(.{ .cwd_relative = browser });
    journey.addArg("--font-regular");
    journey.addFileArg(.{ .cwd_relative = regular_face });
    if (strict) journey.addArg("--strict");
    journey.addArg("--output");
    const journey_report = journey.addOutputFileArg("product-journey.json");
    journey.has_side_effects = true;
    trace_journey.dependOn(&b.addInstallFileWithDir(journey_report, .prefix, "upstream/product-journey.json").step);

    const owned_trace = b.addSystemCommand(&.{ python, "-B" });
    owned_trace.addFileArg(b.path(integrated_dir ++ "owned_inline_journey.py"));
    owned_trace.addArg("--native");
    owned_trace.addFileArg(.{ .cwd_relative = styled_candidate });
    owned_trace.addArg("--chromium");
    owned_trace.addFileArg(.{ .cwd_relative = browser });
    owned_trace.addArg("--font-regular");
    owned_trace.addFileArg(.{ .cwd_relative = regular_face });
    owned_trace.addArg("--output");
    const owned_report = owned_trace.addOutputFileArg("owned-inline-journey.json");
    owned_trace.has_side_effects = true;
    b.step("trace-owned-inline-journey", "Check the real digest-pinned inline path, fresh history, and the known nested-route refusal").dependOn(&b.addInstallFileWithDir(owned_report, .prefix, "upstream/owned-inline-journey.json").step);

    const parent_trace = b.addSystemCommand(&.{ python, "-B" });
    parent_trace.addFileArg(b.path(integrated_dir ++ "owned_parent_journey.py"));
    parent_trace.addArg("--native");
    parent_trace.addFileArg(.{ .cwd_relative = styled_candidate });
    parent_trace.addArg("--chromium");
    parent_trace.addFileArg(.{ .cwd_relative = browser });
    parent_trace.addArg("--font-regular");
    parent_trace.addFileArg(.{ .cwd_relative = regular_face });
    parent_trace.addArg("--output");
    const parent_report = parent_trace.addOutputFileArg("owned-parent-journey.json");
    parent_trace.has_side_effects = true;
    b.step("trace-owned-parent-journey", "Compare one explicit same-roster relative link against Chromium").dependOn(&b.addInstallFileWithDir(parent_report, .prefix, "upstream/owned-parent-journey.json").step);

    const click_trace = b.addSystemCommand(&.{ python, "-B" });
    click_trace.addFileArg(b.path(integrated_dir ++ "owned_click_phases.py"));
    click_trace.addArg("--native");
    click_trace.addFileArg(.{ .cwd_relative = styled_candidate });
    click_trace.addArg("--chromium");
    click_trace.addFileArg(.{ .cwd_relative = browser });
    click_trace.addArg("--font-regular");
    click_trace.addFileArg(.{ .cwd_relative = regular_face });
    click_trace.addArg("--output");
    const click_report = click_trace.addOutputFileArg("owned-click-phases.json");
    click_trace.has_side_effects = true;
    b.step("trace-owned-click-phases", "Compare trusted link capture, target and bubble phases against Chromium").dependOn(&b.addInstallFileWithDir(click_report, .prefix, "upstream/owned-click-phases.json").step);

    const cancel_trace = b.addSystemCommand(&.{ python, "-B" });
    cancel_trace.addFileArg(b.path(integrated_dir ++ "owned_cancel_journey.py"));
    cancel_trace.addArg("--native");
    cancel_trace.addFileArg(.{ .cwd_relative = styled_candidate });
    cancel_trace.addArg("--chromium");
    cancel_trace.addFileArg(.{ .cwd_relative = browser });
    cancel_trace.addArg("--font-regular");
    cancel_trace.addFileArg(.{ .cwd_relative = regular_face });
    cancel_trace.addArg("--output");
    const cancel_report = cancel_trace.addOutputFileArg("owned-cancel-journey.json");
    cancel_trace.has_side_effects = true;
    b.step("trace-owned-cancel-journey", "Compare owned click event cancellation and retained frame against Chromium").dependOn(&b.addInstallFileWithDir(cancel_report, .prefix, "upstream/owned-cancel-journey.json").step);

    const scroll_trace = b.addSystemCommand(&.{ python, "-B" });
    scroll_trace.addFileArg(b.path(integrated_dir ++ "owned_scroll_journey.py"));
    scroll_trace.addArg("--native");
    scroll_trace.addFileArg(.{ .cwd_relative = styled_candidate });
    scroll_trace.addArg("--chromium");
    scroll_trace.addFileArg(.{ .cwd_relative = browser });
    scroll_trace.addArg("--font-regular");
    scroll_trace.addFileArg(.{ .cwd_relative = regular_face });
    scroll_trace.addArg("--output");
    const scroll_report = scroll_trace.addOutputFileArg("owned-scroll-journey.json");
    scroll_trace.has_side_effects = true;
    b.step("trace-owned-scroll-journey", "Compare authenticated static root scroll and live action against Chromium").dependOn(&b.addInstallFileWithDir(scroll_report, .prefix, "upstream/owned-scroll-journey.json").step);

    const resize_trace = b.addSystemCommand(&.{ python, "-B" });
    resize_trace.addFileArg(b.path(integrated_dir ++ "owned_resize_journey.py"));
    resize_trace.addArg("--native");
    resize_trace.addFileArg(.{ .cwd_relative = styled_candidate });
    resize_trace.addArg("--chromium");
    resize_trace.addFileArg(.{ .cwd_relative = browser });
    resize_trace.addArg("--font-regular");
    resize_trace.addFileArg(.{ .cwd_relative = regular_face });
    resize_trace.addArg("--output");
    const resize_report = resize_trace.addOutputFileArg("owned-resize-journey.json");
    resize_trace.has_side_effects = true;
    b.step("trace-owned-resize-journey", "Compare authenticated viewport resize, scroll clamp, paint and action-map reflow against Chromium").dependOn(&b.addInstallFileWithDir(resize_report, .prefix, "upstream/owned-resize-journey.json").step);

    const history_trace = b.addSystemCommand(&.{ python, "-B" });
    history_trace.addFileArg(b.path(integrated_dir ++ "owned_resized_history.py"));
    history_trace.addArg("--native");
    history_trace.addFileArg(.{ .cwd_relative = styled_candidate });
    history_trace.addArg("--chromium");
    history_trace.addFileArg(.{ .cwd_relative = browser });
    history_trace.addArg("--font-regular");
    history_trace.addFileArg(.{ .cwd_relative = regular_face });
    history_trace.addArg("--output");
    const history_report = history_trace.addOutputFileArg("owned-resized-history.json");
    history_trace.has_side_effects = true;
    b.step("trace-owned-resized-history", "Compare automatic history scroll restoration in a resized viewport against Chromium").dependOn(&b.addInstallFileWithDir(history_report, .prefix, "upstream/owned-resized-history.json").step);

    const keyboard_trace = b.addSystemCommand(&.{ python, "-B" });
    keyboard_trace.addFileArg(b.path(integrated_dir ++ "owned_keyboard_journey.py"));
    keyboard_trace.addArg("--native");
    keyboard_trace.addFileArg(.{ .cwd_relative = styled_candidate });
    keyboard_trace.addArg("--chromium");
    keyboard_trace.addFileArg(.{ .cwd_relative = browser });
    keyboard_trace.addArg("--font-regular");
    keyboard_trace.addFileArg(.{ .cwd_relative = regular_face });
    keyboard_trace.addArg("--output");
    const keyboard_report = keyboard_trace.addOutputFileArg("owned-keyboard-journey.json");
    keyboard_trace.has_side_effects = true;
    b.step("trace-owned-keyboard-journey", "Compare static link Tab, Enter and history focus paint against Chromium").dependOn(&b.addInstallFileWithDir(keyboard_report, .prefix, "upstream/owned-keyboard-journey.json").step);

    const intrinsic_trace = b.addSystemCommand(&.{ python, "-B" });
    intrinsic_trace.addFileArg(b.path(integrated_dir ++ "owned_intrinsic_journey.py"));
    intrinsic_trace.addArg("--native");
    intrinsic_trace.addFileArg(.{ .cwd_relative = styled_candidate });
    intrinsic_trace.addArg("--chromium");
    intrinsic_trace.addFileArg(.{ .cwd_relative = browser });
    intrinsic_trace.addArg("--font-regular");
    intrinsic_trace.addFileArg(.{ .cwd_relative = regular_face });
    intrinsic_trace.addArg("--output");
    const intrinsic_report = intrinsic_trace.addOutputFileArg("owned-intrinsic-journey.json");
    intrinsic_trace.has_side_effects = true;
    b.step("trace-owned-intrinsic-journey", "Compare owned JS label resize and live action geometry against Chromium").dependOn(&b.addInstallFileWithDir(intrinsic_report, .prefix, "upstream/owned-intrinsic-journey.json").step);

    const trusted_font_gate = b.addSystemCommand(&.{ python, "-B" });
    trusted_font_gate.addFileArg(b.path("../zig-browser-compliance-v5/standards/upstream-v40/font_binding_checks.py"));
    trusted_font_gate.addArg("--native");
    trusted_font_gate.addFileArg(.{ .cwd_relative = styled_candidate });
    trusted_font_gate.addArg("--regular");
    trusted_font_gate.addFileArg(.{ .cwd_relative = regular_face });
    trusted_font_gate.addArg("--bold");
    trusted_font_gate.addFileArg(.{ .cwd_relative = bold_face });
    trusted_font_gate.addArg("--output");
    _ = trusted_font_gate.addOutputFileArg("trusted-native-type.json");
    b.step("test-trusted-page-fonts", "Verify real native page text, host-owned fonts and atomic refusals").dependOn(&trusted_font_gate.step);
    const decoration_gate = b.addSystemCommand(&.{ python, "-B" });
    decoration_gate.addFileArg(b.path("../zig-browser-compliance-v5/standards/decoration-v36/paint_contract.py"));
    decoration_gate.addArg("--native");
    decoration_gate.addFileArg(.{ .cwd_relative = styled_candidate });
    decoration_gate.addArgs(&.{ "--rasterizer", rasterizer, "--output" });
    _ = decoration_gate.addOutputFileArg("native-decoration.json");
    b.step("test-native-decoration", "Verify native per-edge paint and true opacity groups").dependOn(&decoration_gate.step);

    const vertical_gate = b.addSystemCommand(&.{ python, "-B" });
    vertical_gate.addFileArg(b.path("../zig-browser-compliance-v5/standards/responsive-v37/vertical_paint.py"));
    vertical_gate.addArg("--native");
    vertical_gate.addFileArg(.{ .cwd_relative = styled_candidate });
    vertical_gate.addArg("--chromium");
    vertical_gate.addFileArg(.{ .cwd_relative = browser });
    vertical_gate.addArg("--regular");
    vertical_gate.addFileArg(.{ .cwd_relative = regular_face });
    vertical_gate.addArg("--bold");
    vertical_gate.addFileArg(.{ .cwd_relative = bold_face });
    vertical_gate.addArg("--output");
    _ = vertical_gate.addOutputFileArg("responsive-vertical-paint.json");
    b.step("test-responsive-vertical", "Compare authored fractional heading and border paint against Chromium").dependOn(&vertical_gate.step);

    const value_gate = b.addSystemCommand(&.{ python, "-B" });
    value_gate.addFileArg(b.path("../zig-browser-compliance-v5/standards/responsive-v37/font_size_projection.py"));
    value_gate.addArgs(&.{ "--zig", b.graph.zig_exe, "--chromium", browser, "--wpt-source", wpt_source, "--output" });
    _ = value_gate.addOutputFileArg("responsive-font-size-wpt.json");
    b.step("test-responsive-font-values", "Compare the pinned literal WPT font-size value projection").dependOn(&value_gate.step);
    const loops_gate = b.addSystemCommand(&.{ python, "-B" });
    loops_gate.addFileArg(b.path("../zig-browser-js-core-v4/test/loops262/run.py"));
    loops_gate.addArg("--harness");
    loops_gate.addArtifactArg(mode_harness);
    loops_gate.addArgs(&.{ "--chromium", browser, "--output" });
    _ = loops_gate.addOutputFileArg("test262-loops.json");
    b.step("test-test262-loops", "Run the locked classic JavaScript loop Test262 cases").dependOn(&loops_gate.step);

    const switch_gate = b.addSystemCommand(&.{ python, "-B" });
    switch_gate.addFileArg(b.path("../zig-browser-js-core-v4/test/switch262/run.py"));
    switch_gate.addArg("--harness");
    switch_gate.addArtifactArg(mode_harness);
    switch_gate.addArgs(&.{ "--chromium", browser, "--output" });
    _ = switch_gate.addOutputFileArg("test262-switch.json");
    b.step("test-test262-switch", "Run the locked JavaScript switch Test262 slice").dependOn(&switch_gate.step);

    const functions_gate = b.addSystemCommand(&.{ python, "-B" });
    functions_gate.addFileArg(b.path("../zig-browser-js-core-v4/test/functions262/run.py"));
    functions_gate.addArg("--harness");
    functions_gate.addArtifactArg(mode_harness);
    functions_gate.addArgs(&.{ "--chromium", browser, "--baseline" });
    functions_gate.addFileArg(b.path("../zig-browser-compliance-v5/standards/journey-v39/default-js.json"));
    functions_gate.addArg("--output");
    _ = functions_gate.addOutputFileArg("test262-functions.json");
    b.step("test-test262-functions", "Run the locked standalone Test262 named function extension").dependOn(&functions_gate.step);

    const linked_guard = b.addSystemCommand(&.{ python, "-B" });
    linked_guard.addFileArg(b.path("../zig-browser-compliance-v5/standards/admission-v38/visual/linked_proof.py"));
    linked_guard.addArg("--native");
    linked_guard.addFileArg(.{ .cwd_relative = styled_candidate });
    linked_guard.addArgs(&.{ "--chromium", browser, "--inkscape", rasterizer, "--regular", regular_face, "--bold", bold_face, "--output" });
    const linked_output = linked_guard.addOutputDirectoryArg("linked-certificate-evidence");
    const linked_verify = b.addSystemCommand(&.{ python, "-B" });
    linked_verify.addFileArg(b.path("../zig-browser-compliance-v5/standards/admission-v38/verify_linked.py"));
    linked_verify.addDirectoryArg(linked_output);
    b.step("test-linked-certificates", "Check linked CSS absence proof and native outline-backed underline paint").dependOn(&linked_verify.step);

    const pseudo_diff = b.addSystemCommand(&.{
        python,           "-B",                                  "../zig-browser-compliance-v5/standards/generated-v31/pseudo_matrix.py",
        "--chromium",     browser,                               "--native",
        styled_candidate, "--dashboard",                         dashboard,
        "--output",       "zig-out/upstream/pseudo-matrix.json",
    });
    pseudo_diff.setCwd(b.path("."));
    const generated_step = b.step("test-generated-css", "Measure generated CSS boxes and plain action ownership against Chromium");
    generated_step.dependOn(&pseudo_diff.step);

    const html_bytes_product = b.addSystemCommand(&.{ python, "-B" });
    html_bytes_product.addFileArg(b.path("../zig-browser-compliance-v5/standards/native-html-byte-product/legacy_html_product.py"));
    html_bytes_product.addArg("--native");
    html_bytes_product.addFileArg(.{ .cwd_relative = styled_candidate });
    html_bytes_product.addArgs(&.{ "--chromium", browser, "--font", regular_face, "--out" });
    _ = html_bytes_product.addOutputFileArg("html-byte-product-receipt.json");
    html_bytes_product.setCwd(b.path("."));
    b.step("verify-html-byte-product", "Verify original HTTP bytes, legacy text, linked CSS and styled first frames").dependOn(&html_bytes_product.step);

    const point_probe = b.option([]const u8, "point-border-probe", "Test-only Burin point-border polygon executable") orelse "";
    const border_diff = b.addSystemCommand(&.{
        python,       "-B",                                "../zig-browser-compliance-v5/standards/generated-v31/border_diff.py",
        "--chromium", browser,                             "--mesh",
        point_probe,  "--inkscape",                        rasterizer,
        "--output",   "zig-out/upstream/border-diff.json",
    });
    border_diff.setCwd(b.path("."));
    const border_step = b.step("test-point-border", "Compare isolated solid zero-size border shapes against Chromium");
    border_step.dependOn(&border_diff.step);

    const alias_gate = b.addSystemCommand(&.{
        python,                 "-B",               "../zig-browser-compliance-v5/standards/generated-v31/aliases_exact_wpt.py",
        "--git-tree",           wpt_git,            "--source",
        wpt_source,             "--inventory",      sealed_css_inventory,
        "--chromium",           browser,            "--native",
        styled_candidate,       "--svg-rasterizer", rasterizer,
        "--fixture-block-flow", "--output",         "zig-out/upstream/aliases-block-flow-wpt.json",
    });
    alias_gate.setCwd(b.path("."));
    const aliases_step = b.step("test-system-color-aliases", "Run exact WPT alias reftests in the named fixture block-flow profile");
    aliases_step.dependOn(&alias_gate.step);

    for (modes) |item| {
        const run = b.addSystemCommand(&.{ python, "-B", "profile.py", item.mode, "--zig", b.graph.zig_exe, "--chromium", browser, "--version", version, "--svg-rasterizer", rasterizer });
        if (strict) run.addArg("--strict");
        run.setCwd(b.path("."));
        const step = b.step(item.name, item.description);
        step.dependOn(&run.step);
        if (std.mem.eql(u8, item.mode, "native")) b.default_step.dependOn(step);
    }
}
