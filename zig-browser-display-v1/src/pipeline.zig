const std = @import("std");
const html = @import("html.zig");
const css = @import("css.zig");
const layout = @import("layout.zig");
const paint = @import("paint.zig");
const fetch = @import("fetch.zig");

pub const RenderResult = struct {
    doc: html.Document = undefined,
    sheet: css.Stylesheet = css.Stylesheet.init(),
    styles: css.StyleTree = undefined,
    tree: layout.LayoutTree = undefined,
    display_list: paint.DisplayList = undefined,
    semantic: paint.SemanticFrame = undefined,
    framebuffer: paint.FrameBuffer,
    pixel_digest: [32]u8 = @splat(0),
    final_status: u16 = 200,
    redirects_followed: u8 = 0,
    external_stylesheets_loaded: usize = 0,

    pub fn deinit(self: *RenderResult) void {
        self.framebuffer.deinit();
    }
};

pub const Archetype = enum {
    article,
    grid,
    form,
};

pub fn renderHtmlWithCss(
    allocator: std.mem.Allocator,
    base_path: []const u8,
    html_src: []const u8,
    external_css: []const []const u8,
    viewport: layout.Viewport,
) !*RenderResult {
    const res = try allocator.create(RenderResult);
    errdefer allocator.destroy(res);

    res.framebuffer = try paint.FrameBuffer.init(
        allocator,
        @intFromFloat(viewport.width),
        @intFromFloat(viewport.height),
    );
    errdefer res.framebuffer.deinit();

    res.final_status = 200;
    res.redirects_followed = 0;
    res.external_stylesheets_loaded = external_css.len;

    html.parse(html_src, &res.doc);
    res.sheet.reset();
    for (external_css) |sheet_src| {
        res.sheet.parseAppend(sheet_src);
    }
    if (res.doc.inlineCss().len > 0) {
        res.sheet.parseAppend(res.doc.inlineCss());
    }

    css.computeStyles(&res.doc, &res.sheet, &res.styles);
    layout.computeLayout(&res.doc, &res.styles, viewport, &res.tree);
    paint.buildDisplayList(&res.doc, &res.styles, &res.tree, &res.display_list);
    paint.rasterize(&res.tree, &res.display_list, &res.framebuffer);
    paint.buildSemanticFrame(&res.doc, &res.tree, base_path, &res.semantic);
    res.pixel_digest = res.framebuffer.pixelDigest();
    return res;
}

pub fn loadAndRenderLoopback(
    allocator: std.mem.Allocator,
    io: std.Io,
    port: u16,
    initial_path: []const u8,
    viewport: layout.Viewport,
    bounds: fetch.FetchBounds,
) !*RenderResult {
    const bundle = try allocator.create(fetch.PageBundle);
    defer allocator.destroy(bundle);

    const res = try allocator.create(RenderResult);
    errdefer allocator.destroy(res);

    res.framebuffer = try paint.FrameBuffer.init(
        allocator,
        @intFromFloat(viewport.width),
        @intFromFloat(viewport.height),
    );
    errdefer res.framebuffer.deinit();

    try fetch.fetchPageBundle(io, port, initial_path, bounds, &res.doc, bundle);

    res.final_status = bundle.html_res.final_status;
    res.redirects_followed = bundle.html_res.redirects_followed;
    res.external_stylesheets_loaded = bundle.stylesheet_count;

    res.sheet.reset();
    var i: usize = 0;
    while (i < bundle.stylesheet_count) : (i += 1) {
        res.sheet.parseAppend(bundle.stylesheets[i].cssSlice());
    }
    if (res.doc.inlineCss().len > 0) {
        res.sheet.parseAppend(res.doc.inlineCss());
    }

    css.computeStyles(&res.doc, &res.sheet, &res.styles);
    layout.computeLayout(&res.doc, &res.styles, viewport, &res.tree);
    paint.buildDisplayList(&res.doc, &res.styles, &res.tree, &res.display_list);
    paint.rasterize(&res.tree, &res.display_list, &res.framebuffer);
    paint.buildSemanticFrame(&res.doc, &res.tree, bundle.html_res.pathSlice(), &res.semantic);
    res.pixel_digest = res.framebuffer.pixelDigest();
    return res;
}

pub fn destroyResult(allocator: std.mem.Allocator, res: *RenderResult) void {
    res.deinit();
    allocator.destroy(res);
}

pub const article_css =
    \\body { background-color: #f8fafc; color: #0f172a; font-size: 14px; }
    \\.topbar { display: flex; flex-direction: row; justify-content: space-between; align-items: center; background-color: #0f172a; color: #ffffff; padding: 12px 20px; }
    \\.topbar a { color: #93c5fd; margin-left: 16px; }
    \\.shell { display: flex; flex-direction: row; gap: 20px; max-width: 920px; margin: 16px auto; padding: 0 16px; }
    \\.sidebar { width: 200px; background-color: #ffffff; border: 1px solid #cbd5e1; padding: 14px; }
    \\.sidebar a { display: block; margin-bottom: 8px; }
    \\.article { background-color: #ffffff; border: 1px solid #cbd5e1; padding: 20px; }
    \\.scrollbox { height: 90px; overflow-y: hidden; border: 1px solid #94a3b8; padding: 8px; background-color: #f1f5f9; }
;

pub const article_html =
    \\<!DOCTYPE html>
    \\<html>
    \\<head>
    \\  <title>Real-Web Display Guide</title>
    \\  <link rel="stylesheet" href="/assets/article.css">
    \\  <style>h1 { color: #1e3a8a; }</style>
    \\</head>
    \\<body>
    \\  <header class="topbar">
    \\    <strong>ZigBrowser Docs</strong>
    \\    <nav><a href="/docs/index.html">Home</a><a href="/docs/grid.html">Grid</a></nav>
    \\  </header>
    \\  <div class="shell">
    \\    <aside class="sidebar">
    \\      <h3>Sections</h3>
    \\      <a href="#cascade">CSS Cascade</a>
    \\      <a href="#layout">Line Wrap</a>
    \\      <a href="/docs/form.html">Interactive Form</a>
    \\    </aside>
    \\    <main class="article">
    \\      <h1>Real-Web Display Pipeline</h1>
    \\      <p>Deterministic layout wraps multi-sentence prose across explicit column widths while preserving crisp viewport clipping and shared hit-test geometry for both pixels and AI agents.</p>
    \\      <img src="/assets/diagram.png" alt="Pipeline diagram">
    \\      <div class="scrollbox">
    \\        <p>Clipped preview line one two three four five six seven eight nine ten eleven twelve thirteen fourteen fifteen sixteen seventeen eighteen nineteen twenty twenty-one twenty-two twenty-three twenty-four.</p>
    \\      </div>
    \\    </main>
    \\  </div>
    \\</body>
    \\</html>
;

pub const grid_css =
    \\body { background-color: #f1f5f9; color: #0f172a; }
    \\.wrap { max-width: 900px; margin: 20px auto; padding: 0 16px; }
    \\.grid { display: flex; flex-direction: row; gap: 16px; justify-content: space-between; align-items: stretch; }
    \\.card { background-color: #ffffff; border: 1px solid #cbd5e1; padding: 14px; }
    \\.badge { background-color: #dbeafe; color: #1d4ed8; padding: 4px 8px; font-weight: bold; }
;

pub const grid_html =
    \\<html>
    \\<head><title>Flex Card Grid</title></head>
    \\<body>
    \\  <main class="wrap">
    \\    <h1>Featured Packages</h1>
    \\    <div class="grid">
    \\      <article class="card"><div class="badge">NET</div><h2>Sluice</h2><p>Zero-allocation HTTP/1.1 loopback transport with SSRF guards.</p><a href="/pkg/sluice">Inspect</a></article>
    \\      <article class="card"><div class="badge">UI</div><h2>Burin</h2><p>Deterministic instanced display list and SVG export pipeline.</p><a href="/pkg/burin">Inspect</a></article>
    \\      <article class="card"><div class="badge">TEST</div><h2>Sinebar</h2><p>Deterministic simulation and replay verification harness.</p><a href="/pkg/sinebar">Inspect</a></article>
    \\    </div>
    \\  </main>
    \\</body>
    \\</html>
;

pub const form_css =
    \\body { background-color: #ffffff; color: #0f172a; }
    \\.panel { max-width: 520px; margin: 24px auto; padding: 20px; border: 1px solid #cbd5e1; background-color: #f8fafc; }
    \\.field { margin-bottom: 12px; }
    \\.actions { display: flex; flex-direction: row; gap: 12px; align-items: center; margin-top: 12px; }
;

pub const form_html =
    \\<html>
    \\<head><title>Interactive Form</title><link rel="stylesheet" href="/assets/form.css"></head>
    \\<body>
    \\  <main class="panel">
    \\    <h1>Sign In</h1>
    \\    <form action="/submitted">
    \\      <div class="field"><label>Email</label><input type="text" placeholder="engineer@example.org"></div>
    \\      <div class="actions">
    \\        <button type="submit">Continue</button>
    \\        <a href="/help/reset">Forgot password</a>
    \\      </div>
    \\    </form>
    \\  </main>
    \\</body>
    \\</html>
;

pub fn renderDemo(
    allocator: std.mem.Allocator,
    archetype: Archetype,
    viewport: layout.Viewport,
) !*RenderResult {
    return switch (archetype) {
        .article => renderHtmlWithCss(allocator, "/docs/index.html", article_html, &.{article_css}, viewport),
        .grid => renderHtmlWithCss(allocator, "/grid/index.html", grid_html, &.{grid_css}, viewport),
        .form => renderHtmlWithCss(allocator, "/auth/login", form_html, &.{form_css}, viewport),
    };
}

test "archetype 1 article page wraps prose clips scroll viewport and emits burin svg" {
    const res0 = try renderDemo(std.testing.allocator, .article, .{ .width = 800, .height = 420, .scroll_y = 0 });
    defer destroyResult(std.testing.allocator, res0);

    try std.testing.expectEqualStrings("Real-Web Display Guide", res0.semantic.title());
    try std.testing.expect(res0.tree.run_count >= 10);
    try std.testing.expect(res0.display_list.burin_instance_count > 20);

    // Scroll down changes rendered pixels cleanly and deterministically.
    const res1 = try renderDemo(std.testing.allocator, .article, .{ .width = 800, .height = 420, .scroll_y = 80 });
    defer destroyResult(std.testing.allocator, res1);
    try std.testing.expect(!std.mem.eql(u8, &res0.pixel_digest, &res1.pixel_digest));

    var svg: std.Io.Writer.Allocating = .init(std.testing.allocator);
    defer svg.deinit();
    try res0.display_list.writeBurinSvg(&svg.writer);
    try std.testing.expect(std.mem.startsWith(u8, svg.written(), "<svg "));
}

test "archetype 2 flex card grid positions three cards in a horizontal row" {
    const res = try renderDemo(std.testing.allocator, .grid, .{ .width = 840, .height = 420, .scroll_y = 0 });
    defer destroyResult(std.testing.allocator, res);

    var card_x: [3]f32 = @splat(0);
    var n: usize = 0;
    var i: u16 = 0;
    while (i < res.tree.box_count and n < 3) : (i += 1) {
        if (res.doc.hasClass(res.tree.boxes[i].node_id, "card")) {
            card_x[n] = res.tree.boxes[i].border_rect.x;
            n += 1;
        }
    }
    try std.testing.expectEqual(@as(usize, 3), n);
    try std.testing.expect(card_x[0] < card_x[1] and card_x[1] < card_x[2]);
    try std.testing.expectEqual(@as(u16, 3), res.semantic.action_count);
}

test "archetype 3 interactive form click hit-test triggers live sluice loopback navigation" {
    const routes = [_]fetch.Route{
        .{ .path = "/login", .status = 302, .location = "/auth/login" },
        .{ .path = "/auth/login", .body = form_html },
        .{ .path = "/assets/form.css", .content_type = "text/css", .body = form_css },
        .{
            .path = "/help/reset",
            .body = "<html><head><title>Reset Help</title></head><body><h1>Password Reset</h1><p>Check your inbox.</p></body></html>",
        },
    };

    var srv = try fetch.LoopbackTestServer.start(std.testing.io, &routes, 4);
    try srv.spawn();
    defer srv.finish();

    const page1 = try loadAndRenderLoopback(
        std.testing.allocator,
        std.testing.io,
        srv.port,
        "/login",
        .{ .width = 640, .height = 400, .scroll_y = 0 },
        .{},
    );
    defer destroyResult(std.testing.allocator, page1);

    try std.testing.expectEqual(@as(u8, 1), page1.redirects_followed);
    try std.testing.expectEqual(@as(usize, 1), page1.external_stylesheets_loaded);
    try std.testing.expectEqualStrings("Interactive Form", page1.semantic.title());

    // Find the "Forgot password" link in semantic frame, compute its exact center pixel,
    // verify BOTH layout.hitTestInteractive AND semantic.actionAt agree on that pixel!
    var target_link: ?*const paint.SemanticNode = null;
    var k: usize = 0;
    while (k < page1.semantic.node_count) : (k += 1) {
        const sn = &page1.semantic.nodes[k];
        if (sn.role == .link) {
            target_link = sn;
            break;
        }
    }
    try std.testing.expect(target_link != null);
    const rect = target_link.?.viewport_rect;
    const click_x = rect.x + rect.width * 0.5;
    const click_y = rect.y + rect.height * 0.5;

    const layout_hit = page1.tree.hitTestInteractive(click_x, click_y);
    const sem_hit = page1.semantic.actionAt(click_x, click_y);
    try std.testing.expect(layout_hit != null and sem_hit != null);
    try std.testing.expectEqual(layout_hit.?.node_id, sem_hit.?.node_id);
    try std.testing.expectEqualStrings("/help/reset", sem_hit.?.href());

    // Follow the clicked link over live Sluice loopback HTTP!
    const page2 = try loadAndRenderLoopback(
        std.testing.allocator,
        std.testing.io,
        srv.port,
        sem_hit.?.href(),
        .{ .width = 640, .height = 400, .scroll_y = 0 },
        .{},
    );
    defer destroyResult(std.testing.allocator, page2);

    try std.testing.expectEqual(@as(u16, 200), page2.final_status);
    try std.testing.expectEqualStrings("Reset Help", page2.semantic.title());
    try std.testing.expect(!std.mem.eql(u8, &page1.pixel_digest, &page2.pixel_digest));
}
