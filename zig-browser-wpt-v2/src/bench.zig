//! Deterministic micro-benchmarks for HTML5 parse, CSS cascade, layout, render+PNG, JS VM, and DOM runtime.

const std = @import("std");
const html = @import("html_v2");
const css = @import("css_v2");
const layout = @import("layout_v2");
const render = @import("render_v2");
const js = @import("js_v2");
const dom_rt = @import("dom_runtime_v2");
const fixtures = @import("fixtures.zig");
const runner = @import("runner.zig");

pub const ClockFn = *const fn (ctx: ?*anyopaque) u64;

pub const BenchConfig = struct {
    html_iters: u32 = 25,
    css_iters: u32 = 25,
    layout_iters: u32 = 40,
    render_iters: u32 = 5,
    js_iters: u32 = 25,
    dom_iters: u32 = 25,
};

pub fn runBenchmarks(
    allocator: std.mem.Allocator,
    clock_ctx: ?*anyopaque,
    now_ns: ClockFn,
    cfg: BenchConfig,
) ![6]runner.BenchmarkResult {
    return .{
        try benchHtmlParse(allocator, clock_ctx, now_ns, cfg.html_iters),
        try benchCssCascade(allocator, clock_ctx, now_ns, cfg.css_iters),
        try benchLayoutSolve(allocator, clock_ctx, now_ns, cfg.layout_iters),
        try benchRenderPng(allocator, clock_ctx, now_ns, cfg.render_iters),
        try benchJsEval(allocator, clock_ctx, now_ns, cfg.js_iters),
        try benchDomRuntime(allocator, clock_ctx, now_ns, cfg.dom_iters),
    };
}

fn benchHtmlParse(allocator: std.mem.Allocator, ctx: ?*anyopaque, now_ns: ClockFn, iters: u32) !runner.BenchmarkResult {
    const t0 = now_ns(ctx);
    var checksum: u64 = 0;
    for (0..iters) |_| {
        var doc = try html.parse(allocator, fixtures.ecommerce_grid_html, .{});
        checksum +%= doc.nodes.items.len;
        doc.deinit();
    }
    const t1 = now_ns(ctx);
    return .{
        .name = "HTML5 parse (ecommerce fixture)",
        .iterations = iters,
        .elapsed_ns = t1 -| t0,
        .checksum = checksum,
    };
}

fn benchCssCascade(allocator: std.mem.Allocator, ctx: ?*anyopaque, now_ns: ClockFn, iters: u32) !runner.BenchmarkResult {
    const css_src =
        \\:root { --primary: #2563eb; --muted: #64748b; }
        \\body { margin: 0; color: #0f172a; font-size: 16px; }
        \\.card { padding: 12px 16px; margin: 8px; border: 1px solid #cbd5e1; background-color: #ffffff; }
        \\.card.featured { border-color: var(--primary); color: var(--primary); }
        \\@media screen and (min-width: 600px) { .card { width: 300px; } }
    ;
    const classes = [_][]const u8{ "card", "featured" };
    const elems = [_]css.Element{
        .{ .tag = "html", .parent = null },
        .{ .tag = "div", .parent = 0, .classes = &classes },
    };

    const t0 = now_ns(ctx);
    var checksum: u64 = 0;
    for (0..iters) |_| {
        var sheet = try css.parser.parseStylesheet(allocator, css_src, .{});
        defer sheet.deinit();
        const sources = [_]css.cascade.StyleSheetSource{.{ .sheet = &sheet }};
        var root_s = try css.cascade.computeElementStyle(allocator, &elems, 0, &sources, null, null, .{ .viewport_width = 1024, .viewport_height = 768 }, .{});
        defer root_s.deinit();
        var card_s = try css.cascade.computeElementStyle(allocator, &elems, 1, &sources, null, &root_s, .{ .viewport_width = 1024, .viewport_height = 768 }, .{});
        defer card_s.deinit();
        checksum +%= card_s.properties.count();
    }
    const t1 = now_ns(ctx);
    return .{
        .name = "CSS parse + cascade (custom props + @media)",
        .iterations = iters,
        .elapsed_ns = t1 -| t0,
        .checksum = checksum,
    };
}

fn benchLayoutSolve(allocator: std.mem.Allocator, ctx: ?*anyopaque, now_ns: ClockFn, iters: u32) !runner.BenchmarkResult {
    const fb = layout.FallbackMeasurer{ .advance_ratio = 0.5 };
    const cols = try layout.parseTrackList(allocator, "1fr 1fr 1fr");
    defer allocator.free(cols);

    const t0 = now_ns(ctx);
    var checksum: u64 = 0;
    for (0..iters) |_| {
        var tree = layout.LayoutTree.init(allocator, 800, 600);
        defer tree.deinit();

        const root = try tree.addNode(.document, .{ .width = .{ .px = 800 } });
        const grid = try tree.addNode(.element, .{
            .display = .grid,
            .width = .{ .px = 760 },
            .column_gap = 12,
            .row_gap = 12,
            .grid_template_columns = cols,
        });
        for (0..12) |_| {
            const card = try tree.addNode(.element, .{ .height = .{ .px = 80 } });
            try tree.appendChild(grid, card);
        }
        try tree.appendChild(root, grid);
        try layout.layoutTree(&tree, fb.measurer());
        checksum +%= @intFromFloat(tree.nodes.items[grid].geom.border.h);
    }
    const t1 = now_ns(ctx);
    return .{
        .name = "Layout solve (12-card 3-col CSS Grid)",
        .iterations = iters,
        .elapsed_ns = t1 -| t0,
        .checksum = checksum,
    };
}

fn benchRenderPng(allocator: std.mem.Allocator, ctx: ?*anyopaque, now_ns: ClockFn, iters: u32) !runner.BenchmarkResult {
    const t0 = now_ns(ctx);
    var checksum: u64 = 0;
    for (0..iters) |_| {
        var page = try render.renderPage(allocator, fixtures.dashboard_html, .{
            .viewport_width = 480,
            .viewport_height = 280,
        });
        defer page.deinit();
        const png = try page.toPng(allocator);
        checksum +%= png.len;
        allocator.free(png);
    }
    const t1 = now_ns(ctx);
    return .{
        .name = "End-to-end render + PNG (dashboard 480x280)",
        .iterations = iters,
        .elapsed_ns = t1 -| t0,
        .checksum = checksum,
    };
}

fn benchJsEval(allocator: std.mem.Allocator, ctx: ?*anyopaque, now_ns: ClockFn, iters: u32) !runner.BenchmarkResult {
    const script =
        \\function fib(n) {
        \\  let a = 0, b = 1;
        \\  for (let i = 0; i < n; i++) { let t = a + b; a = b; b = t; }
        \\  return a;
        \\}
        \\const vals = [1, 2, 3, 4, 5, 6, 7, 8].map(x => fib(x + 5)).filter(v => v % 2 === 0);
        \\vals.reduce((s, v) => s + v, 0)
    ;
    const t0 = now_ns(ctx);
    var checksum: u64 = 0;
    for (0..iters) |_| {
        var eng = try js.Engine.init(allocator, .{});
        defer eng.deinit();
        const v = try eng.eval(script);
        checksum +%= @intFromFloat(v.number);
    }
    const t1 = now_ns(ctx);
    return .{
        .name = "JS VM eval (fib + map/filter/reduce)",
        .iterations = iters,
        .elapsed_ns = t1 -| t0,
        .checksum = checksum,
    };
}

fn benchDomRuntime(allocator: std.mem.Allocator, ctx: ?*anyopaque, now_ns: ClockFn, iters: u32) !runner.BenchmarkResult {
    const t0 = now_ns(ctx);
    var checksum: u64 = 0;
    for (0..iters) |_| {
        var doc = try dom_rt.Dom.loadHtml(allocator, fixtures.settings_form_html, .{});
        defer doc.deinit();
        const inputs = try doc.querySelectorAll(allocator, "form#prefs input");
        checksum +%= inputs.len;
        allocator.free(inputs);
    }
    const t1 = now_ns(ctx);
    return .{
        .name = "DOM loadHtml + querySelectorAll (settings)",
        .iterations = iters,
        .elapsed_ns = t1 -| t0,
        .checksum = checksum,
    };
}
