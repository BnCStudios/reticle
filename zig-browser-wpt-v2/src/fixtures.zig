//! Five realistic multi-component web page fixtures (HTML + CSS + inline SVG)
//! verified end-to-end for bounded layout geometry, painted content, non-empty PNG output, and determinism.

const std = @import("std");
const render = @import("render_v2");
const runner = @import("runner.zig");

const TestCase = runner.TestCase;
const FixtureMetric = runner.FixtureMetric;
const expect = runner.expect;
pub const Framebuffer = render.Framebuffer;

/// A pixel inside a flat-coloured part of a fixture, worked out from its stylesheet.
pub const PaintedPixel = struct {
    x: u32,
    y: u32,
    rgb: u24,
    part: []const u8,
};

pub const FixtureSpec = struct {
    id: []const u8,
    name: []const u8,
    viewport_w: u32,
    viewport_h: u32,
    html: []const u8,
    pixels: []const PaintedPixel,
    /// Text colour, and the fewest pixels of exactly that colour the text must paint.
    text_rgb: u24,
    text_min_pixels: usize,
};

pub const news_article_html =
    \\<!doctype html>
    \\<html lang="en">
    \\<head>
    \\  <title>Daily Chronicle - Systems Engineering</title>
    \\  <style>
    \\    body { margin: 0; background-color: #f8fafc; color: #0f172a; font-size: 16px; }
    \\    .masthead { display: flex; justify-content: space-between; align-items: center; background-color: #0f172a; color: #f8fafc; height: 56px; padding-left: 20px; padding-right: 20px; }
    \\    .nav { display: flex; column-gap: 16px; }
    \\    .nav a { color: #cbd5e1; }
    \\    .shell { display: grid; grid-template-columns: 2fr 1fr; column-gap: 20px; padding-top: 20px; padding-left: 20px; padding-right: 20px; }
    \\    .article { background-color: #ffffff; border-color: #e2e8f0; border-top-width: 1px; border-right-width: 1px; border-bottom-width: 1px; border-left-width: 1px; border-radius: 8px; padding-top: 16px; padding-right: 16px; padding-bottom: 16px; padding-left: 16px; }
    \\    .kicker { color: #2563eb; font-size: 12px; }
    \\    .sidebar { background-color: #eff6ff; border-radius: 8px; padding-top: 14px; padding-right: 14px; padding-bottom: 14px; padding-left: 14px; }
    \\    .callout { margin-top: 12px; background-color: #dbeafe; border-radius: 6px; padding-top: 10px; padding-left: 10px; height: 48px; }
    \\  </style>
    \\</head>
    \\<body>
    \\  <header class="masthead">
    \\    <svg width="28" height="28" viewBox="0 0 28 28"><rect x="2" y="2" width="24" height="24" rx="5" fill="#38bdf8"/><circle cx="14" cy="14" r="6" fill="#0f172a"/></svg>
    \\    <nav class="nav"><a href="/tech">Tech</a><a href="/science">Science</a><a href="/opinion">Opinion</a></nav>
    \\  </header>
    \\  <main class="shell">
    \\    <article class="article">
    \\      <div class="kicker">INFRASTRUCTURE</div>
    \\      <h1>Deterministic Rendering Pipelines at Scale</h1>
    \\      <p>Modern browser engines combine streaming HTML5 parsing, cascaded stylesheets, and bounded layout solvers to turn declarative documents into crisp RGBA frames.</p>
    \\      <p>Explicit memory budgets and deterministic rasterization guarantee reproducible visual regression testing across architectures.</p>
    \\    </article>
    \\    <aside class="sidebar">
    \\      <h2>Briefing</h2>
    \\      <p>Key takeaways from the Q4 performance audit.</p>
    \\      <div class="callout">Zero heap leaks verified</div>
    \\    </aside>
    \\  </main>
    \\</body>
    \\</html>
;

pub const dashboard_html =
    \\<!doctype html>
    \\<html lang="en">
    \\<head>
    \\  <title>Telemetry Dashboard</title>
    \\  <style>
    \\    body { margin: 0; background-color: #0b1120; color: #e2e8f0; font-size: 14px; }
    \\    .topbar { display: flex; justify-content: space-between; align-items: center; height: 48px; background-color: #1e293b; padding-left: 16px; padding-right: 16px; }
    \\    .kpis { display: flex; column-gap: 12px; padding-top: 16px; padding-left: 16px; padding-right: 16px; }
    \\    .kpi { flex-grow: 1; height: 68px; background-color: #1e293b; border-radius: 8px; padding-top: 10px; padding-left: 12px; border-color: #334155; border-top-width: 1px; border-right-width: 1px; border-bottom-width: 1px; border-left-width: 1px; }
    \\    .charts { display: grid; grid-template-columns: 2fr 1fr; column-gap: 12px; padding-top: 14px; padding-left: 16px; padding-right: 16px; }
    \\    .panel { background-color: #1e293b; border-radius: 8px; padding-top: 12px; padding-left: 12px; padding-right: 12px; padding-bottom: 12px; }
    \\  </style>
    \\</head>
    \\<body>
    \\  <header class="topbar"><span>Fleet Telemetry</span><span>Status: Nominal</span></header>
    \\  <section class="kpis">
    \\    <div class="kpi"><div>Requests/s</div><div>48,210</div></div>
    \\    <div class="kpi"><div>P99 Latency</div><div>11.4 ms</div></div>
    \\    <div class="kpi"><div>Error Rate</div><div>0.02%</div></div>
    \\    <div class="kpi"><div>Active Nodes</div><div>128</div></div>
    \\  </section>
    \\  <section class="charts">
    \\    <div class="panel">
    \\      <div>Throughput Trend</div>
    \\      <svg width="260" height="110" viewBox="0 0 260 110">
    \\        <rect x="0" y="0" width="260" height="110" fill="#0f172a"/>
    \\        <rect x="16" y="60" width="28" height="40" fill="#38bdf8"/>
    \\        <rect x="56" y="42" width="28" height="58" fill="#38bdf8"/>
    \\        <rect x="96" y="28" width="28" height="72" fill="#22d3ee"/>
    \\        <rect x="136" y="48" width="28" height="52" fill="#38bdf8"/>
    \\        <rect x="176" y="20" width="28" height="80" fill="#10b981"/>
    \\        <rect x="216" y="14" width="28" height="86" fill="#10b981"/>
    \\      </svg>
    \\    </div>
    \\    <div class="panel">
    \\      <div>Region Share</div>
    \\      <svg width="110" height="110" viewBox="0 0 110 110">
    \\        <circle cx="55" cy="55" r="42" fill="#6366f1"/>
    \\        <circle cx="55" cy="55" r="22" fill="#1e293b"/>
    \\      </svg>
    \\    </div>
    \\  </section>
    \\</body>
    \\</html>
;

pub const ecommerce_grid_html =
    \\<!doctype html>
    \\<html lang="en">
    \\<head>
    \\  <title>Catalog Storefront</title>
    \\  <style>
    \\    body { margin: 0; background-color: #f1f5f9; color: #0f172a; font-size: 14px; }
    \\    .hdr { display: flex; justify-content: space-between; align-items: center; background-color: #ffffff; height: 52px; padding-left: 16px; padding-right: 16px; border-color: #e2e8f0; border-bottom-width: 1px; }
    \\    .catalog { display: grid; grid-template-columns: 1fr 1fr 1fr; column-gap: 12px; row-gap: 12px; padding-top: 16px; padding-left: 16px; padding-right: 16px; }
    \\    .prod { background-color: #ffffff; border-radius: 8px; padding-top: 10px; padding-right: 10px; padding-bottom: 10px; padding-left: 10px; border-color: #cbd5e1; border-top-width: 1px; border-right-width: 1px; border-bottom-width: 1px; border-left-width: 1px; }
    \\    .price { color: #059669; font-size: 16px; margin-top: 6px; }
    \\    .cta { margin-top: 8px; background-color: #2563eb; color: #ffffff; border-radius: 4px; height: 26px; padding-top: 4px; padding-left: 8px; }
    \\  </style>
    \\</head>
    \\<body>
    \\  <header class="hdr">
    \\    <strong>Hardware Shop</strong>
    \\    <form><input name="q" type="search" value="mechanical"><button type="submit">Search</button></form>
    \\  </header>
    \\  <section class="catalog">
    \\    <div class="prod"><svg width="80" height="50" viewBox="0 0 80 50"><rect x="4" y="4" width="72" height="42" rx="6" fill="#3b82f6"/></svg><div>Tactile Keyboard</div><div class="price">$149</div><div class="cta">Add to Cart</div></div>
    \\    <div class="prod"><svg width="80" height="50" viewBox="0 0 80 50"><rect x="4" y="4" width="72" height="42" rx="6" fill="#10b981"/></svg><div>Precision Mouse</div><div class="price">$79</div><div class="cta">Add to Cart</div></div>
    \\    <div class="prod"><svg width="80" height="50" viewBox="0 0 80 50"><rect x="4" y="4" width="72" height="42" rx="6" fill="#f59e0b"/></svg><div>USB-C Dock</div><div class="price">$129</div><div class="cta">Add to Cart</div></div>
    \\    <div class="prod"><svg width="80" height="50" viewBox="0 0 80 50"><rect x="4" y="4" width="72" height="42" rx="6" fill="#8b5cf6"/></svg><div>Studio Monitor</div><div class="price">$399</div><div class="cta">Add to Cart</div></div>
    \\    <div class="prod"><svg width="80" height="50" viewBox="0 0 80 50"><rect x="4" y="4" width="72" height="42" rx="6" fill="#ec4899"/></svg><div>Desk Lamp</div><div class="price">$59</div><div class="cta">Add to Cart</div></div>
    \\    <div class="prod"><svg width="80" height="50" viewBox="0 0 80 50"><rect x="4" y="4" width="72" height="42" rx="6" fill="#14b8a6"/></svg><div>NVMe Enclosure</div><div class="price">$45</div><div class="cta">Add to Cart</div></div>
    \\  </section>
    \\</body>
    \\</html>
;

pub const settings_form_html =
    \\<!doctype html>
    \\<html lang="en">
    \\<head>
    \\  <title>Workspace Settings</title>
    \\  <style>
    \\    body { margin: 0; background-color: #f8fafc; color: #1e293b; font-size: 14px; }
    \\    .container { display: grid; grid-template-columns: 140px 1fr; column-gap: 16px; padding-top: 16px; padding-left: 16px; padding-right: 16px; }
    \\    .tabs { background-color: #ffffff; border-radius: 8px; padding-top: 10px; padding-left: 10px; }
    \\    .card { background-color: #ffffff; border-radius: 8px; padding-top: 16px; padding-right: 16px; padding-bottom: 16px; padding-left: 16px; border-color: #e2e8f0; border-top-width: 1px; border-right-width: 1px; border-bottom-width: 1px; border-left-width: 1px; }
    \\    .field { margin-bottom: 12px; }
    \\    .actions { display: flex; column-gap: 10px; margin-top: 14px; }
    \\  </style>
    \\</head>
    \\<body>
    \\  <div class="container">
    \\    <nav class="tabs"><div>Profile</div><div>Security</div><div>Notifications</div></nav>
    \\    <section class="card">
    \\      <h1>Account Preferences</h1>
    \\      <form id="prefs" action="/api/prefs" method="post">
    \\        <div class="field"><label>Display Name</label><input name="name" type="text" value="Engineer"></div>
    \\        <div class="field"><label>Email</label><input name="email" type="email" value="eng@example.test"></div>
    \\        <div class="field"><input name="digest" type="checkbox" value="1" checked><span>Weekly digest</span></div>
    \\        <div class="field"><select name="tz"><option value="UTC">UTC</option><option value="PST">PST</option></select></div>
    \\        <div class="actions"><button type="submit">Save Changes</button><button type="reset">Reset</button></div>
    \\      </form>
    \\    </section>
    \\  </div>
    \\</body>
    \\</html>
;

pub const docs_sidebar_html =
    \\<!doctype html>
    \\<html lang="en">
    \\<head>
    \\  <title>Engine Documentation</title>
    \\  <style>
    \\    body { margin: 0; background-color: #ffffff; color: #0f172a; font-size: 15px; }
    \\    .bar { display: flex; align-items: center; height: 44px; background-color: #111827; color: #f9fafb; padding-left: 16px; }
    \\    .layout { display: grid; grid-template-columns: 150px 1fr; column-gap: 18px; padding-top: 16px; padding-left: 16px; padding-right: 16px; }
    \\    .toc { position: sticky; top: 12px; background-color: #f3f4f6; border-radius: 6px; padding-top: 10px; padding-left: 10px; padding-bottom: 10px; }
    \\    .doc { padding-right: 12px; }
    \\    .codebox { background-color: #1e293b; color: #e2e8f0; border-radius: 6px; padding-top: 10px; padding-left: 12px; padding-bottom: 10px; margin-top: 10px; }
    \\  </style>
    \\</head>
    \\<body>
    \\  <header class="bar">
    \\    <svg width="20" height="20" viewBox="0 0 20 20"><polygon points="10,2 18,18 2,18" fill="#f59e0b"/></svg>
    \\    <span>Zig Browser Architecture Guide</span>
    \\  </header>
    \\  <div class="layout">
    \\    <aside class="toc">
    \\      <div><strong>Contents</strong></div>
    \\      <div>1. Overview</div>
    \\      <div>2. HTML5 Tree</div>
    \\      <div>3. CSS Cascade</div>
    \\      <div>4. Layout &amp; Paint</div>
    \\    </aside>
    \\    <main class="doc">
    \\      <h1>Pipeline Overview</h1>
    \\      <p>Every stage operates within explicit memory and iteration limits to prevent unbounded resource consumption on hostile inputs.</p>
    \\      <div class="codebox">var page = try render.renderPage(allocator, html, .{});</div>
    \\    </main>
    \\  </div>
    \\</body>
    \\</html>
;

pub const all_fixtures = [_]FixtureSpec{
    .{
        .id = "fixture/news-article",
        .name = "News / Article Layout",
        .viewport_w = 640,
        .viewport_h = 400,
        .html = news_article_html,
        .pixels = &.{
            .{ .x = 320, .y = 28, .rgb = 0x0f172a, .part = "masthead" },
            .{ .x = 23, .y = 28, .rgb = 0x38bdf8, .part = "logo square" },
            .{ .x = 34, .y = 28, .rgb = 0x0f172a, .part = "logo circle" },
            .{ .x = 560, .y = 80, .rgb = 0xeff6ff, .part = "sidebar" },
            .{ .x = 10, .y = 100, .rgb = 0xf8fafc, .part = "page background" },
        },
        .text_rgb = 0x2563eb,
        .text_min_pixels = 200,
    },
    .{
        .id = "fixture/analytics-dashboard",
        .name = "Analytics Dashboard (Flex + Grid + SVG)",
        .viewport_w = 640,
        .viewport_h = 360,
        .html = dashboard_html,
        .pixels = &.{
            .{ .x = 8, .y = 56, .rgb = 0x0b1120, .part = "page background" },
            .{ .x = 320, .y = 24, .rgb = 0x1e293b, .part = "top bar" },
            .{ .x = 258, .y = 245, .rgb = 0x10b981, .part = "last throughput bar" },
            .{ .x = 460, .y = 243, .rgb = 0x6366f1, .part = "region ring" },
            .{ .x = 492, .y = 243, .rgb = 0x1e293b, .part = "region ring hole" },
        },
        .text_rgb = 0xe2e8f0,
        .text_min_pixels = 200,
    },
    .{
        .id = "fixture/ecommerce-grid",
        .name = "E-Commerce Product Grid",
        .viewport_w = 640,
        .viewport_h = 420,
        .html = ecommerce_grid_html,
        .pixels = &.{
            .{ .x = 8, .y = 100, .rgb = 0xf1f5f9, .part = "page background" },
            .{ .x = 8, .y = 26, .rgb = 0xffffff, .part = "header" },
            .{ .x = 67, .y = 105, .rgb = 0x3b82f6, .part = "first product image" },
            .{ .x = 273, .y = 105, .rgb = 0x10b981, .part = "second product image" },
            .{ .x = 480, .y = 105, .rgb = 0xf59e0b, .part = "third product image" },
        },
        .text_rgb = 0x0f172a,
        .text_min_pixels = 200,
    },
    .{
        .id = "fixture/settings-form",
        .name = "Interactive Form / Settings Page",
        .viewport_w = 600,
        .viewport_h = 360,
        .html = settings_form_html,
        .pixels = &.{
            .{ .x = 8, .y = 8, .rgb = 0xf8fafc, .part = "page background" },
            .{ .x = 86, .y = 20, .rgb = 0xffffff, .part = "tab list" },
            .{ .x = 400, .y = 20, .rgb = 0xffffff, .part = "settings card" },
        },
        .text_rgb = 0x1e293b,
        .text_min_pixels = 200,
    },
    .{
        .id = "fixture/docs-sticky-sidebar",
        .name = "Documentation Page with Sticky Sidebar",
        .viewport_w = 640,
        .viewport_h = 360,
        .html = docs_sidebar_html,
        .pixels = &.{
            .{ .x = 400, .y = 50, .rgb = 0xffffff, .part = "page background" },
            .{ .x = 400, .y = 22, .rgb = 0x111827, .part = "top bar" },
            .{ .x = 26, .y = 26, .rgb = 0xf59e0b, .part = "logo triangle" },
            .{ .x = 80, .y = 63, .rgb = 0xf3f4f6, .part = "table of contents" },
        },
        .text_rgb = 0x0f172a,
        .text_min_pixels = 200,
    },
};

/// Fails unless every listed part of the fixture, and its text, was painted.
pub fn checkPaint(fb: *const Framebuffer, spec: FixtureSpec) error{FixtureNotPainted}!void {
    for (spec.pixels) |want| {
        if (pixelRgb(fb, want.x, want.y) != want.rgb) return error.FixtureNotPainted;
    }
    var text_pixels: usize = 0;
    for (0..fb.height) |y| {
        for (0..fb.width) |x| {
            if (pixelRgb(fb, @intCast(x), @intCast(y)) == spec.text_rgb) text_pixels += 1;
        }
    }
    if (text_pixels < spec.text_min_pixels) return error.FixtureNotPainted;
}

fn pixelRgb(fb: *const Framebuffer, x: u32, y: u32) ?u24 {
    const c = fb.getPixel(x, y);
    if (c.a != 255) return null;
    return @as(u24, c.r) << 16 | @as(u24, c.g) << 8 | c.b;
}

pub fn verifyFixture(allocator: std.mem.Allocator, spec: FixtureSpec) !FixtureMetric {
    var p1 = try render.renderPage(allocator, spec.html, .{
        .viewport_width = spec.viewport_w,
        .viewport_height = spec.viewport_h,
    });
    defer p1.deinit();

    // Verify all layout geometry boxes are finite and have non-negative width/height.
    try expect(p1.page.tree.nodes.items.len > 4);
    for (p1.page.tree.nodes.items) |node| {
        const b = node.geom.border;
        try expect(std.math.isFinite(b.x) and std.math.isFinite(b.y));
        try expect(std.math.isFinite(b.w) and std.math.isFinite(b.h));
        try expect(b.w >= 0.0 and b.h >= 0.0);
    }

    try checkPaint(&p1.framebuffer, spec);

    const png1 = try p1.toPng(allocator);
    defer allocator.free(png1);

    const png_sig = [_]u8{ 0x89, 'P', 'N', 'G', 0x0d, 0x0a, 0x1a, 0x0a };
    try expect(png1.len > 64);
    try expect(std.mem.eql(u8, &png_sig, png1[0..8]));

    var p2 = try render.renderPage(allocator, spec.html, .{
        .viewport_width = spec.viewport_w,
        .viewport_height = spec.viewport_h,
    });
    defer p2.deinit();

    const png2 = try p2.toPng(allocator);
    defer allocator.free(png2);

    const deterministic = std.mem.eql(u8, png1, png2);
    try expect(deterministic);

    return .{
        .name = spec.name,
        .viewport_w = spec.viewport_w,
        .viewport_h = spec.viewport_h,
        .layout_nodes = p1.page.tree.nodes.items.len,
        .display_commands = p1.page.display_list.commands.items.len,
        .png_bytes = png1.len,
        .png_hash = runner.fnv1a64(png1),
        .deterministic = deterministic,
    };
}

pub fn runAllFixtures(allocator: std.mem.Allocator) ![all_fixtures.len]FixtureMetric {
    var out: [all_fixtures.len]FixtureMetric = undefined;
    for (all_fixtures, 0..) |spec, i| {
        out[i] = try verifyFixture(allocator, spec);
    }
    return out;
}

fn runFixtureIdx(allocator: std.mem.Allocator, comptime idx: usize) !void {
    _ = try verifyFixture(allocator, all_fixtures[idx]);
}

fn testFix0(allocator: std.mem.Allocator) !void {
    try runFixtureIdx(allocator, 0);
}
fn testFix1(allocator: std.mem.Allocator) !void {
    try runFixtureIdx(allocator, 1);
}
fn testFix2(allocator: std.mem.Allocator) !void {
    try runFixtureIdx(allocator, 2);
}
fn testFix3(allocator: std.mem.Allocator) !void {
    try runFixtureIdx(allocator, 3);
}
fn testFix4(allocator: std.mem.Allocator) !void {
    try runFixtureIdx(allocator, 4);
}

pub const cases = [_]TestCase{
    .{ .subsystem = .fixtures, .id = all_fixtures[0].id, .style = .browser_fixture, .name = all_fixtures[0].name, .run_fn = testFix0 },
    .{ .subsystem = .fixtures, .id = all_fixtures[1].id, .style = .browser_fixture, .name = all_fixtures[1].name, .run_fn = testFix1 },
    .{ .subsystem = .fixtures, .id = all_fixtures[2].id, .style = .browser_fixture, .name = all_fixtures[2].name, .run_fn = testFix2 },
    .{ .subsystem = .fixtures, .id = all_fixtures[3].id, .style = .browser_fixture, .name = all_fixtures[3].name, .run_fn = testFix3 },
    .{ .subsystem = .fixtures, .id = all_fixtures[4].id, .style = .browser_fixture, .name = all_fixtures[4].name, .run_fn = testFix4 },
};
