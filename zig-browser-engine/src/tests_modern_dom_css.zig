const std = @import("std");
const engine_mod = @import("engine");
const layout_mod = @import("layout");

const BrowserEngine = engine_mod.BrowserEngine;

fn readPixelRgba(pixels: []const u8, width: u32, x: u32, y: u32) [4]u8 {
    const idx: usize = (@as(usize, y) * @as(usize, width) + @as(usize, x)) * 4;
    return .{ pixels[idx], pixels[idx + 1], pixels[idx + 2], pixels[idx + 3] };
}

test "HTML5 fragment parsing and spec serialization: innerHTML, outerHTML, insertAdjacentHTML" {
    const alloc = std.testing.allocator;
    var engine = try BrowserEngine.init(alloc, .{
        .viewport_width = 320,
        .viewport_height = 200,
    });
    defer engine.deinit();

    const html =
        \\<!doctype html>
        \\<html><head><title>Frag</title></head>
        \\<body>
        \\  <table><tbody id="tb"></tbody></table>
        \\  <div id="host"><span id="mid">M</span></div>
        \\  <div id="rep"><p id="old">Old</p></div>
        \\</body></html>
    ;
    try engine.navigateHtml("https://example.test/frag", html);

    _ = try engine.evalJs(
        \\var tb = document.getElementById("tb");
        \\tb.innerHTML = "<tr><td>A &amp; B</td><td><br></td></tr>";
        \\console.log("cells:" + tb.querySelectorAll("td").length);
        \\console.log("tb_html:" + tb.innerHTML);
        \\
        \\var mid = document.getElementById("mid");
        \\mid.insertAdjacentHTML("beforebegin", "<em>BB</em>");
        \\mid.insertAdjacentHTML("afterbegin", "<b>AB</b>");
        \\mid.insertAdjacentHTML("beforeend", "<i>BE</i>");
        \\mid.insertAdjacentHTML("afterend", "<u>AE</u>");
        \\console.log("host_html:" + document.getElementById("host").innerHTML);
        \\
        \\var old = document.getElementById("old");
        \\old.outerHTML = "<section id=\"fresh\">New &lt;ok&gt;</section>";
        \\console.log("rep_html:" + document.getElementById("rep").innerHTML);
        \\console.log("fresh_text:" + document.getElementById("fresh").textContent);
    );

    const ring = engine.consoleRing();
    try std.testing.expectEqual(@as(usize, 5), ring.len());
    try std.testing.expectEqualStrings("cells:2", ring.get(0).?.message);
    try std.testing.expectEqualStrings("tb_html:<tr><td>A &amp; B</td><td><br></td></tr>", ring.get(1).?.message);
    try std.testing.expectEqualStrings("host_html:<em>BB</em><span id=\"mid\"><b>AB</b>M<i>BE</i></span><u>AE</u>", ring.get(2).?.message);
    try std.testing.expectEqualStrings("rep_html:<section id=\"fresh\">New &lt;ok&gt;</section>", ring.get(3).?.message);
    try std.testing.expectEqualStrings("fresh_text:New <ok>", ring.get(4).?.message);

    // Invalid insertAdjacentHTML position must throw cleanly without corrupting DOM.
    try std.testing.expectError(
        error.JsException,
        engine.evalJs("document.getElementById('host').insertAdjacentHTML('bogus', '<div></div>');"),
    );
}

test "Declarative Shadow DOM, open vs closed encapsulation, getHTML, and imperative attachShadow" {
    const alloc = std.testing.allocator;
    var engine = try BrowserEngine.init(alloc, .{
        .viewport_width = 320,
        .viewport_height = 200,
    });
    defer engine.deinit();

    const html =
        \\<!doctype html>
        \\<html><head><title>DSD</title></head>
        \\<body>
        \\  <div id="open-host">
        \\    <template shadowrootmode="open" shadowrootserializable shadowrootdelegatesfocus shadowrootclonable>
        \\      <p id="secret">Inside Open Shadow</p>
        \\      <slot></slot>
        \\    </template>
        \\    <span>Light Child</span>
        \\  </div>
        \\  <div id="closed-host">
        \\    <template shadowrootmode="closed" shadowrootserializable>
        \\      <p id="hidden">Inside Closed Shadow</p>
        \\    </template>
        \\  </div>
        \\  <div id="imp-host"></div>
        \\</body></html>
    ;
    try engine.navigateHtml("https://example.test/dsd", html);

    // Verify underlying DOM attached both shadow roots.
    const open_id = engine.dom().getElementById("open-host").?;
    const closed_id = engine.dom().getElementById("closed-host").?;
    const open_sr = engine.dom().shadowRoot(open_id).?;
    try std.testing.expect(engine.dom().shadowRoot(closed_id) == null);
    const closed_sr = engine.dom().internalShadowRoot(closed_id).?;
    try std.testing.expectEqual(engine.dom().shadowMode(open_sr).?, .open);
    try std.testing.expectEqual(engine.dom().shadowMode(closed_sr).?, .closed);

    _ = try engine.evalJs(
        \\var openHost = document.getElementById("open-host");
        \\var closedHost = document.getElementById("closed-host");
        \\console.log("open_sr:" + (openHost.shadowRoot !== null) + "," + openHost.shadowRoot.mode + "," + openHost.shadowRoot.delegatesFocus + "," + openHost.shadowRoot.clonable + "," + openHost.shadowRoot.serializable);
        \\console.log("closed_sr:" + (closedHost.shadowRoot === null));
        \\console.log("doc_leak:" + (document.getElementById("secret") === null));
        \\console.log("sr_find:" + openHost.shadowRoot.getElementById("secret").textContent);
        \\console.log("sr_qs:" + openHost.shadowRoot.querySelector("p").id);
        \\console.log("gethtml_default:" + openHost.getHTML());
        \\console.log("gethtml_ser:" + openHost.getHTML({ serializableShadowRoots: true }));
        \\
        \\var impHost = document.getElementById("imp-host");
        \\var impSr = impHost.attachShadow({ mode: "open", serializable: false });
        \\impSr.innerHTML = "<b class=\"badge\">Imp</b>";
        \\console.log("imp_default:" + impHost.getHTML({ serializableShadowRoots: true }));
        \\console.log("imp_explicit:" + impHost.getHTML({ shadowRoots: [impSr] }));
    );

    const ring = engine.consoleRing();
    try std.testing.expectEqual(@as(usize, 9), ring.len());
    try std.testing.expectEqualStrings("open_sr:true,open,true,true,true", ring.get(0).?.message);
    try std.testing.expectEqualStrings("closed_sr:true", ring.get(1).?.message);
    try std.testing.expectEqualStrings("doc_leak:true", ring.get(2).?.message);
    try std.testing.expectEqualStrings("sr_find:Inside Open Shadow", ring.get(3).?.message);
    try std.testing.expectEqualStrings("sr_qs:secret", ring.get(4).?.message);
    try std.testing.expect(std.mem.indexOf(u8, ring.get(5).?.message, "shadowrootmode") == null);
    try std.testing.expect(std.mem.indexOf(u8, ring.get(5).?.message, "<span>Light Child</span>") != null);
    try std.testing.expect(std.mem.indexOf(u8, ring.get(6).?.message, "<template shadowrootmode=\"open\"") != null);
    try std.testing.expect(std.mem.indexOf(u8, ring.get(6).?.message, "Inside Open Shadow") != null);
    // Non-serializable imperative shadow root is omitted by serializableShadowRoots alone,
    // but included when passed explicitly in shadowRoots: [impSr].
    try std.testing.expectEqualStrings("imp_default:", ring.get(7).?.message);
    try std.testing.expect(std.mem.indexOf(u8, ring.get(8).?.message, "<template shadowrootmode=\"open\"") != null);
    try std.testing.expect(std.mem.indexOf(u8, ring.get(8).?.message, "<b class=\"badge\">Imp</b>") != null);

    // Second attachShadow on the same host must throw.
    try std.testing.expectError(
        error.JsException,
        engine.evalJs("document.getElementById('imp-host').attachShadow({ mode: 'open' });"),
    );
}

test "CSS @container, @scope donut, Color 4, light-dark(), getComputedStyle, matchMedia, and dark-mode render" {
    const alloc = std.testing.allocator;
    var engine = try BrowserEngine.init(alloc, .{
        .viewport_width = 640,
        .viewport_height = 240,
        .color_scheme = .light,
        .background = layout_mod.Color.white,
    });
    defer engine.deinit();

    const html =
        \\<!doctype html>
        \\<html>
        \\<head>
        \\<style>
        \\  body { margin: 0; padding: 0; }
        \\  .card { container-type: inline-size; container-name: card; }
        \\  #wide-card { width: 500px; }
        \\  #narrow-card { width: 200px; }
        \\  .label { color: #111111; }
        \\  @container card (min-width: 400px) {
        \\    .label { color: #00aa00; }
        \\  }
        \\  @scope (.panel) to (.donut) {
        \\    :scope { background-color: #223344; }
        \\    p { color: #cc00cc; }
        \\  }
        \\  #themed {
        \\    width: 100px;
        \\    height: 60px;
        \\    background-color: light-dark(#ee2222, #2222ee);
        \\    color: color-mix(in srgb, #ff0000 50%, #0000ff);
        \\  }
        \\  #oklch-box {
        \\    color: oklch(0.627955 0.257683 29.233885);
        \\  }
        \\</style>
        \\</head>
        \\<body>
        \\  <div id="themed">Theme</div>
        \\  <div id="wide-card" class="card"><span id="wide-lbl" class="label">W</span></div>
        \\  <div id="narrow-card" class="card"><span id="narrow-lbl" class="label">N</span></div>
        \\  <div id="panel" class="panel">
        \\    <p id="in-scope">In</p>
        \\    <div class="donut"><p id="in-donut">Hole</p></div>
        \\  </div>
        \\  <p id="out-scope">Out</p>
        \\  <div id="oklch-box">Color4</div>
        \\</body>
        \\</html>
    ;
    try engine.navigateHtml("https://example.test/css", html);

    // 1. Light mode checks via JS getComputedStyle + matchMedia.
    _ = try engine.evalJs(
        \\console.log("wide:" + getComputedStyle(document.getElementById("wide-lbl")).color);
        \\console.log("narrow:" + getComputedStyle(document.getElementById("narrow-lbl")).color);
        \\console.log("scope_in:" + getComputedStyle(document.getElementById("in-scope")).color);
        \\console.log("scope_donut:" + getComputedStyle(document.getElementById("in-donut")).getPropertyValue("color"));
        \\console.log("scope_root:" + getComputedStyle(document.getElementById("panel")).backgroundColor);
        \\console.log("themed_light:" + getComputedStyle(document.getElementById("themed")).backgroundColor);
        \\console.log("mix:" + getComputedStyle(document.getElementById("themed")).color);
        \\console.log("oklch:" + getComputedStyle(document.getElementById("oklch-box")).color);
        \\console.log("mm_light:" + window.matchMedia("(prefers-color-scheme: light)").matches + "," + window.matchMedia("(prefers-color-scheme: dark)").matches + "," + window.matchMedia("(min-width: 500px)").matches);
    );

    const ring = engine.consoleRing();
    try std.testing.expectEqual(@as(usize, 9), ring.len());
    try std.testing.expectEqualStrings("wide:rgb(0, 170, 0)", ring.get(0).?.message);
    try std.testing.expectEqualStrings("narrow:rgb(17, 17, 17)", ring.get(1).?.message);
    try std.testing.expectEqualStrings("scope_in:rgb(204, 0, 204)", ring.get(2).?.message);
    try std.testing.expectEqualStrings("scope_donut:rgb(0, 0, 0)", ring.get(3).?.message);
    try std.testing.expectEqualStrings("scope_root:rgb(34, 51, 68)", ring.get(4).?.message);
    try std.testing.expectEqualStrings("themed_light:rgb(238, 34, 34)", ring.get(5).?.message);
    try std.testing.expectEqualStrings("mix:rgb(128, 0, 128)", ring.get(6).?.message);
    try std.testing.expect(std.mem.startsWith(u8, ring.get(7).?.message, "oklch:rgb("));
    try std.testing.expectEqualStrings("mm_light:true,false,true", ring.get(8).?.message);

    // Render in light mode: #themed at (20, 20) should be red (#ee2222).
    const rgba_light = try engine.renderRgba(alloc);
    defer alloc.free(rgba_light);
    const px_light = readPixelRgba(rgba_light, 640, 20, 20);
    try std.testing.expect(px_light[0] > 200 and px_light[2] < 60);

    // 2. Flip color scheme to dark: light-dark(), matchMedia, and renderRgba must update!
    engine.setColorScheme(.dark);
    try std.testing.expect(engine.colorScheme() == .dark);
    try std.testing.expect(try engine.matchMedia(alloc, "(prefers-color-scheme: dark)"));
    try std.testing.expect(!(try engine.matchMedia(alloc, "(prefers-color-scheme: light)")));

    engine.clearConsole();
    _ = try engine.evalJs(
        \\console.log("themed_dark:" + getComputedStyle(document.getElementById("themed")).backgroundColor);
        \\console.log("mm_dark:" + window.matchMedia("(prefers-color-scheme: dark)").matches);
    );
    try std.testing.expectEqualStrings("themed_dark:rgb(34, 34, 238)", engine.consoleRing().get(0).?.message);
    try std.testing.expectEqualStrings("mm_dark:true", engine.consoleRing().get(1).?.message);

    // Render in dark mode: #themed at (20, 20) should now be blue (#2222ee).
    const rgba_dark = try engine.renderRgba(alloc);
    defer alloc.free(rgba_dark);
    const px_dark = readPixelRgba(rgba_dark, 640, 20, 20);
    try std.testing.expect(px_dark[2] > 200 and px_dark[0] < 60);
}

test "DocumentStream incremental HTML ingestion parity, reload, and abandoned-stream cleanup" {
    const alloc = std.testing.allocator;
    var engine_whole = try BrowserEngine.init(alloc, .{
        .viewport_width = 240,
        .viewport_height = 160,
    });
    defer engine_whole.deinit();

    var engine_stream = try BrowserEngine.init(alloc, .{
        .viewport_width = 240,
        .viewport_height = 160,
        .ssrf_mode = .public_web,
    });
    defer engine_stream.deinit();

    // SSRF must be enforced at beginStreamingNavigation time.
    try std.testing.expectError(
        error.SsrfBlocked,
        engine_stream.beginStreamingNavigation("http://127.0.0.1/secret", .{}),
    );

    const html =
        \\<!doctype html>
        \\<html><head><title>Streamed &amp; Parity</title></head>
        \\<body>
        \\  <div id="card">
        \\    <template shadowrootmode="open" shadowrootserializable>
        \\      <span id="sh">Shadow OK</span>
        \\    </template>
        \\    <p id="msg">Hello</p>
        \\  </div>
        \\  <script>
        \\    console.log("ran:" + document.getElementById("msg").textContent + "|" + document.getElementById("card").shadowRoot.getElementById("sh").textContent);
        \\  </script>
        \\</body></html>
    ;

    try engine_whole.navigateHtml("https://stream.test/doc", html);

    // Stream 1 byte at a time to stress every tokenizer/tree-builder boundary.
    {
        var stream = try engine_stream.beginStreamingNavigation("https://stream.test/doc", .{});
        defer stream.deinit();
        var i: usize = 0;
        while (i < html.len) : (i += 1) {
            try stream.feed(html[i .. i + 1]);
        }
        try stream.finish();
        try std.testing.expectError(error.StreamAlreadyFinished, stream.feed("extra"));
        try std.testing.expectError(error.StreamAlreadyFinished, stream.finish());
    }

    const t_whole = try engine_whole.titleAlloc(alloc);
    defer alloc.free(t_whole);
    const t_stream = try engine_stream.titleAlloc(alloc);
    defer alloc.free(t_stream);
    try std.testing.expectEqualStrings(t_whole, t_stream);
    try std.testing.expectEqualStrings("Streamed & Parity", t_stream);

    try std.testing.expectEqual(@as(usize, 1), engine_stream.consoleRing().len());
    try std.testing.expectEqualStrings(
        engine_whole.consoleRing().get(0).?.message,
        engine_stream.consoleRing().get(0).?.message,
    );
    try std.testing.expectEqualStrings("ran:Hello|Shadow OK", engine_stream.consoleRing().get(0).?.message);

    // Reloading a streamed page must work via recorded history snapshot.
    try std.testing.expect(try engine_stream.reload());
    try std.testing.expectEqualStrings("https://stream.test/doc", engine_stream.currentUrl());

    // Abandoned stream (deinit without finish) must not leak or clobber current document.
    {
        var abandoned = try engine_stream.beginStreamingNavigation("https://stream.test/aborted", .{});
        defer abandoned.deinit();
        try abandoned.feed("<!doctype html><html><body><div id=\"partial\">half");
    }
    try std.testing.expectEqualStrings("https://stream.test/doc", engine_stream.currentUrl());
    try std.testing.expect(engine_stream.dom().getElementById("card") != null);
}

fn oomModernScenario(alloc: std.mem.Allocator) !void {
    var eng = try BrowserEngine.init(alloc, .{
        .viewport_width = 500,
        .viewport_height = 200,
        .color_scheme = .light,
    });
    defer eng.deinit();

    const chunks = [_][]const u8{
        "<!doctype html><html><head><style>",
        ".box { container-type: inline-size; width: 450px; }",
        "@container (min-width: 400px) { .t { color: light-dark(#111111, #eeeeee); } }",
        "</style></head><body>",
        "<div id='h' class='box'><template shadowrootmode='open' shadowrootserializable><span id='s'>Hi</span></template><p id='p' class='t'>X</p></div>",
        "</body></html>",
    };
    try eng.navigateHtmlStreamed("https://oom-modern.test/", &chunks);

    _ = try eng.evalJs(
        \\var p = document.getElementById("p");
        \\p.innerHTML = "<b>Y &amp; Z</b>";
        \\p.insertAdjacentHTML("beforeend", "<i>!</i>");
        \\var h = document.getElementById("h");
        \\var htmlOut = h.getHTML({ serializableShadowRoots: true });
        \\var cs = getComputedStyle(p);
        \\var c = cs.color;
        \\var m = window.matchMedia("(prefers-color-scheme: light)").matches;
    );

    eng.setColorScheme(.dark);
    var cs2 = try eng.computeElementStyle(alloc, eng.dom().getElementById("p").?);
    defer cs2.deinit();
    _ = try eng.matchMedia(alloc, "(prefers-color-scheme: dark)");
}

test "OOM sweep: FailingAllocator across StreamParser, Declarative Shadow DOM, fragment innerHTML/getHTML, @container, light-dark, matchMedia" {
    try std.testing.checkAllAllocationFailures(std.testing.allocator, oomModernScenario, .{});
}

test "a page cannot put a host into its own shadow tree, and the deepest shadow trees still work" {
    var engine = try BrowserEngine.init(std.testing.allocator, .{ .viewport_width = 200, .viewport_height = 100 });
    defer engine.deinit();
    try engine.navigateHtml("https://site.example/", "<!doctype html><html><body><div id=\"d\">a</div></body></html>");
    _ = try engine.evalJs(
        \\var d = document.getElementById('d'), s = d.attachShadow({mode: 'open'}), refused = '';
        \\try { s.appendChild(d) } catch (e) { refused = e.name; }
        \\s.innerHTML = '<div id="e"></div>';
        \\var inner = document.createElement('div'); inner.attachShadow({mode: 'open'}).appendChild(d);
        \\// Down to the limit of 256 levels.
        \\var p = document.body, levels = 0, stopped = '';
        \\try { for (;;) { var h = document.createElement('div'); p.appendChild(h); p = h.attachShadow({mode: 'open', serializable: true}); levels++; } } catch (e) { stopped = String(e); }
        \\var body = document.body, html = body.getHTML({serializableShadowRoots: true}), count = html.split('<template').length - 1;
        \\var color = getComputedStyle(h).display, plain = body.innerHTML;
    );
    const values = try engine.evalJs("[refused, levels, stopped.indexOf('NestingLimitExceeded') >= 0, count, plain].join('|')");
    try std.testing.expectEqualStrings("HierarchyRequestError|127|true|127|<div></div>", values.string.bytes);
    _ = try engine.ensureLayout();
}
