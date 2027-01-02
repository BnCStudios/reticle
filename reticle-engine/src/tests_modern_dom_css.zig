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

fn expectJs(engine: *BrowserEngine, script: []const u8, expected: []const u8) !void {
    errdefer std.debug.print("{s}\n", .{script});
    const got = try engine.evalJs(script);
    try std.testing.expectEqualStrings(expected, if (got == .bool_val) (if (got.bool_val) "true" else "false") else got.string.bytes);
}

/// The answers of the tests from here on are those of Chrome 159.
fn opened(html: []const u8) !BrowserEngine {
    var engine = try BrowserEngine.init(std.testing.allocator, .{ .viewport_width = 1280, .viewport_height = 720 });
    errdefer engine.deinit();
    try engine.navigateHtml("https://site.example/dir/page", html);
    return engine;
}

test "a menu in a slot opens and closes with the state of its host, as on MDN" {
    var engine = try opened(
        \\<!doctype html><my-menu id=menu><template shadowrootmode=open><style>
        \\:host(:not([loaded], :focus-within)) slot[name="dropdown"] { display: none; }
        \\</style><slot name=button></slot><slot name=dropdown></slot></template>
        \\<button id=b slot=button>HTML</button><div slot=dropdown><a id=link href="#">Elements</a></div><em id=lost>x</em></my-menu>
        \\<script>const el = (id) => document.getElementById(id);
        \\const shown = () => ['b', 'link', 'lost'].filter((id) => el(id).checkVisibility()).join();</script>
    );
    defer engine.deinit();
    try expectJs(&engine, "shown()", "b");
    try expectJs(&engine, "el('b').focus(), shown()", "b,link");
    try expectJs(&engine, "el('b').blur(), shown()", "b");
    try expectJs(&engine, "el('menu').setAttribute('loaded', ''), shown()", "b,link");
    try expectJs(&engine, "el('menu').removeAttribute('loaded'), shown()", "b");
}

test "a page closes the menus of an element that is not loaded, until the focus is in one, as on MDN" {
    var engine = try opened(
        \\<!doctype html><style>body { margin: 0; } my-menu { display: contents; } button { height: 20px; }
        \\my-menu:not([loaded], :focus-within) [slot=dropdown] { display: none; }
        \\[slot=dropdown] { position: absolute; top: 20px; left: 0; width: 300px; height: 200px; }</style>
        \\<my-menu id=menu><button id=b slot=button>HTML</button><div id=panel slot=dropdown><a href="#">Elements</a></div></my-menu>
        \\<h1 id=title style="margin: 40px 0 0; height: 40px">Resources</h1>
        \\<script>const el = (id) => document.getElementById(id);
        \\const seen = () => el('panel').getBoundingClientRect().height + ' ' + document.elementFromPoint(50, 80).id;</script>
    );
    defer engine.deinit();
    try expectJs(&engine, "seen()", "0 title");
    try expectJs(&engine, "el('b').focus(), seen()", "200 panel");
    try expectJs(&engine, "el('b').blur(), seen()", "0 title");
    try expectJs(&engine, "el('menu').setAttribute('loaded', ''), seen()", "200 panel");
    try expectJs(&engine, "el('menu').removeAttribute('loaded'), seen()", "0 title");
}

test "controls in a shadow tree are as visible as their host" {
    var engine = try opened(
        \\<!doctype html><style>#out { visibility: hidden; }</style><my-app id=in></my-app><my-app id=out></my-app>
        \\<script>const controls = [...document.querySelectorAll('my-app')].map((host) => {
        \\  const root = host.attachShadow({ mode: 'open' }); root.innerHTML = '<div><button>Go</button></div>'; return root.querySelector('button'); });
        \\const seen = () => controls.map((control) => control.checkVisibility({ visibilityProperty: true })).join();</script>
    );
    defer engine.deinit();
    try expectJs(&engine, "seen()", "true,false");
    try expectJs(&engine, "document.getElementById('out').style.visibility = 'visible', seen()", "true,true");
    try expectJs(&engine, "document.getElementById('in').style.display = 'none', seen()", "false,true");
}

test "the styles of a shadow tree reach its host, and what is in it inherits through the tree that is shown" {
    var engine = try opened("<!doctype html><body style='color: rgb(1, 2, 3)'>");
    defer engine.deinit();
    _ = try engine.evalJs(
        \\const cs = (e, name, pseudo) => getComputedStyle(e, pseudo)[name];
        \\function make(css, inner, light, attributes = '', outer = '') {
        \\  document.body.innerHTML = `<style>${outer}</style><my-x ${attributes}>${light}</my-x>`;
        \\  const x = document.body.lastChild, s = x.attachShadow({ mode: 'open' });
        \\  s.innerHTML = `<style>${css}</style>${inner}`;
        \\  return [x, s, s.querySelector('i')];
        \\}
    );
    for ([_][2][]const u8{
        .{ "{ const [x, s, i] = make('', '<i></i><slot></slot>', '<u>l</u>', 'style=\"color: rgb(9, 9, 9); visibility: hidden\"'); [cs(i, 'color'), cs(i, 'visibility'), cs(x.firstChild, 'color')].join(' ') }", "rgb(9, 9, 9) hidden rgb(9, 9, 9)" },
        .{ "{ const [x] = make('slot { color: rgb(7, 7, 7) }', '<div><slot name=a></slot></div>', '<u slot=a>l</u>'); cs(x.firstChild, 'color') }", "rgb(7, 7, 7)" },
        .{ "{ const [x, s, i] = make(':host { display: flex; color: rgb(5, 5, 5) } :host::before { content: \"q\" }', '<i></i>', ''); [cs(x, 'display'), cs(i, 'color'), cs(i, 'display'), cs(x, 'content', '::before')].join(' ') }", "flex rgb(5, 5, 5) block \"q\"" },
        // The document knows better, but for what is important.
        .{ "{ const [x] = make(':host { color: rgb(5, 5, 5); top: 1px !important; left: 3px }', '', '', 'style=\"left: 4px\"', 'my-x { color: rgb(6, 6, 6); top: 2px !important }'); [cs(x, 'color'), cs(x, 'top'), cs(x, 'left')].join(' ') }", "rgb(6, 6, 6) 1px 4px" },
        .{ "{ const [x] = make('@layer a { :host { top: 1px } } :host { top: 2px }', '', '', '', 'my-x { top: revert-layer }'); cs(x, 'top') }", "2px" },
        .{ "{ const [x] = make(':host(#q) { top: 1px } :host { top: 2px } :host(.a) { top: 3px }', '', '', 'class=a id=q'); cs(x, 'top') }", "1px" },
        .{ "{ const [x, s, i] = make(':host(.a) i { top: 1px } :host > i { left: 2px } :host(.no) i { top: 9px } :host + i { right: 9px }', '<i></i>', '', 'class=a'); [cs(i, 'top'), cs(i, 'left'), cs(i, 'right')].join(' ') }", "1px 2px auto" },
        // Seen from its shadow tree the host has no name, class or other quality.
        .{ "{ const [x, s, i] = make('my-x i { top: 1px } .a i { left: 1px } * > i { right: 1px } :host.a i { bottom: 1px } my-x { color: red } :root { order: 4 }', '<i></i>', '', 'class=a'); [cs(i, 'top'), cs(i, 'left'), cs(i, 'right'), cs(i, 'bottom'), cs(x, 'color'), cs(i, 'order')].join(' ') }", "auto auto auto auto rgb(1, 2, 3) 0" },
        .{ "{ const [x] = make(':host(.a .b) { top: 1px } :host(.a, .b) { top: 2px } :host() { top: 3px }', '', '', 'class=a'); cs(x, 'top') }", "auto" },
        .{ "{ make('', '', '', '', ':host { top: 1px } :host my-x { top: 2px }'); cs(document.body.lastChild, 'top') + cs(document.documentElement, 'top') }", "autoauto" },
    }) |case| try expectJs(&engine, case[0], case[1]);
}

test "the header of a documentation page stays in one row, as on docs.python.org" {
    var engine = try opened(
        \\<!doctype html><style>
        \\ul { list-style: none; margin: 0; padding: 0; line-height: 30px; }
        \\li { display: inline; } li.right { float: right; margin-right: 5px; }
        \\form, form input { display: inline; } input[type=submit] { width: auto; min-width: 40px; }
        \\</style><ul id=nav><li class=right id=index>index</li>
        \\<li><a>Python</a></li> <li id=versions><select id=version></select></li>
        \\<li class=right id=search><form><input id=q type=search><input type=submit value=Go><input type=hidden id=h></form></li>
        \\<li class=right id=themes><label>Theme <select id=theme><option value=auto selected>Auto</option><option value=light>Light</option><option value=dark>Dark</option></select></label></li></ul>
        \\<script>const el = (id) => document.getElementById(id), box = (id) => el(id).getBoundingClientRect();
        \\for (const name of ['3.15', '3.14']) { const o = document.createElement('option'); o.text = o.value = name; o.selected = name === '3.14'; el('version').add(o); }
        \\const isRow = () => box('nav').height < 40 && ['index', 'versions', 'search', 'themes'].every((id) => box(id).top < 20) && box('themes').right < box('search').left && box('search').right < box('index').left;
        \\const options = () => [...el('theme').options].map((o) => o.checkVisibility() + ' ' + o.getClientRects().length).join();</script>
    );
    defer engine.deinit();
    try expectJs(&engine, "isRow()", "true");
    try expectJs(&engine, "['q', 'h', 'theme'].map((id) => getComputedStyle(el(id)).display).join()", "inline-block,none,inline-block");
    try expectJs(&engine, "el('version').value + ' of ' + el('version').options.length", "3.14 of 2");
    // A closed list shows no option, whichever is chosen.
    try expectJs(&engine, "options()", "false 0,false 0,false 0");
    try expectJs(&engine, "const was = box('theme'); el('theme').value = 'dark'; [options(), isRow(), box('theme').width === was.width, box('theme').height === was.height].join()", "false 0,false 0,false 0,true,true,true");
    // One that is always open shows them all.
    try expectJs(&engine, "el('theme').setAttribute('size', 3), options()", "true 1,true 1,true 1");
    try expectJs(&engine, "el('theme').removeAttribute('size'), [options(), isRow()].join()", "false 0,false 0,false 0,true");
}

const Files = struct {
    asked: std.ArrayList(u8) = .empty,
    later: std.ArrayList(struct { id: u64, name: []const u8 }) = .empty,
    waits: bool = false,

    const all = std.StaticStringMap([]const u8).initComptime(.{
        .{ "basic.css", "@import 'deep/more.css'; #a { width: 1px; height: 1px; color: rgb(1, 1, 1); }" },
        .{ "more.css", "@import '../basic.css'; #a { width: 2px; top: 2px; }" },
        .{ "wide.css", "#a { left: 3px; }" },
        .{ "layered.css", "#a { right: 4px !important; bottom: 4px; }" },
        .{ "linked.css", "@import url(basic.css); #a { height: 5px; }" },
        .{ "lacking.css", "@import 'gone.css'; #a { height: 6px; }" },
    });

    fn load(ctx: ?*anyopaque, request: engine_mod.loads.Request) anyerror!engine_mod.loads.Reply {
        const self: *Files = @ptrCast(@alignCast(ctx.?));
        const name = request.url[std.mem.lastIndexOfScalar(u8, request.url, '/').? + 1 ..];
        try self.asked.print(std.testing.allocator, "{s}{s} ", .{ request.url["https://site.example/dir/".len..], if (request.is_blocking) "!" else "" });
        if (self.waits and !request.is_blocking) {
            try self.later.append(std.testing.allocator, .{ .id = request.id, .name = all.keys()[all.getIndex(name).?] });
            return .later;
        }
        return if (all.get(name)) |body| .{ .answer = answer(body) } else .failed;
    }

    fn answer(body: []const u8) engine_mod.loads.Answer {
        return .{ .status = 200, .headers = &.{.{ .name = "content-type", .value = "text/css" }}, .body = body };
    }

    fn open(self: *Files, head: []const u8, headers: engine_mod.security.ResponseHeaders) !BrowserEngine {
        var engine = try BrowserEngine.init(std.testing.allocator, .{ .viewport_width = 1280, .viewport_height = 720, .loader = .{ .ctx = self, .load = load } });
        errdefer engine.deinit();
        const html = try std.mem.concat(std.testing.allocator, u8, &.{
            \\<!doctype html><script>const seen = []; for (const type of ['load', 'error']) document.addEventListener(type, (e) => seen.push(e.target.id + ' ' + type), true);
            \\const a = () => { const s = getComputedStyle(document.getElementById('a')); return [s.width, s.height, s.top, s.left, s.right, s.bottom].join(' '); };</script>
            ,
            head,
            "<p id=a style='position: relative'></p>",
        });
        defer std.testing.allocator.free(html);
        try engine.navigateHtmlWithHeaders("https://site.example/dir/page", html, headers);
        _ = try engine.tickTimers(0);
        return engine;
    }

    fn deinit(self: *Files) void {
        self.asked.deinit(std.testing.allocator);
        self.later.deinit(std.testing.allocator);
    }
};

test "a style sheet has the rules of what it imports before its own" {
    for ([_]struct { []const u8, []const u8, []const u8, []const u8 }{
        // Relative to the file, and not again what is being imported.
        .{ "<style id=s>@import 'basic.css'; #a { height: 9px; }</style>", "basic.css deep/more.css", "1px 9px 2px 0px 0px -2px", "s load" },
        .{ "<link id=l rel=stylesheet href=linked.css>", "linked.css basic.css deep/more.css", "1px 5px 2px 0px 0px -2px", "l load" },
        .{ "<style id=s>@import 'wide.css' (min-width: 100px); @import 'basic.css' print;</style>", "wide.css basic.css deep/more.css", "1280px 0px 0px 3px -3px 0px", "s load" },
        .{ "<style id=s>@import 'layered.css' layer(x); #a { right: 1px !important; bottom: 1px; }</style>", "layered.css", "1280px 0px -1px -4px 4px 1px", "s load" },
        .{ "<style id=s>@import 'wide.css' supports(no: such); @import 'basic.css' supports(display: grid);</style>", "basic.css deep/more.css", "1px 1px 2px 0px 0px -2px", "s load" },
        // Too late, or not there.
        .{ "<style id=s>#a { top: 1px; } @import 'wide.css';</style>", "", "1280px 0px 1px 0px 0px -1px", "s load" },
        .{ "<style id=s>@import 'gone.css'; #a { height: 7px; }</style>", "gone.css", "1280px 7px 0px 0px 0px 0px", "s error" },
        .{ "<link id=l rel=stylesheet href=lacking.css>", "lacking.css gone.css", "1280px 6px 0px 0px 0px 0px", "l error" },
    }) |case| {
        errdefer std.debug.print("{s}\n", .{case[0]});
        var files: Files = .{};
        defer files.deinit();
        const head = try std.mem.concat(std.testing.allocator, u8, &.{ "<style>body, p { margin: 0 }</style>", case[0] });
        defer std.testing.allocator.free(head);
        var engine = try files.open(head, .{});
        defer engine.deinit();
        const asked = try std.mem.replaceOwned(u8, std.testing.allocator, std.mem.trimEnd(u8, files.asked.items, " "), "!", "");
        defer std.testing.allocator.free(asked);
        try std.testing.expectEqualStrings(case[1], asked);
        try expectJs(&engine, "a()", case[2]);
        try expectJs(&engine, "seen.filter((text) => text[0] != ' ').join()", case[3]);
    }
}

test "removing a subtree releases its style imports" {
    var files: Files = .{};
    defer files.deinit();
    var engine = try files.open("<div id=holder><style>@import 'wide.css';</style></div>", .{});
    defer engine.deinit();
    const imports = &engine.state.bridge.imports;
    try std.testing.expectEqual(Files.all.get("wide.css").?.len, imports.bytes);
    _ = try engine.evalJs("document.getElementById('holder').remove()");
    try std.testing.expectEqual(0, imports.of.count());
    try std.testing.expectEqual(0, imports.bytes);
}

test "a script waits for what the style sheets before it import, and a page forbids imports like other files" {
    var files: Files = .{ .waits = true };
    defer files.deinit();
    var engine = try files.open("<style>@import 'basic.css';</style><script>const now = document.styleSheets[0].cssRules.length;</script>", .{});
    defer engine.deinit();
    try std.testing.expect(std.mem.startsWith(u8, files.asked.items, "basic.css! deep/more.css! "));

    // One that a script adds comes when it is there.
    files.asked.clearRetainingCapacity();
    _ = try engine.evalJs("const late = document.createElement('style'); late.id = 't'; late.textContent = \"@import 'wide.css';\"; document.head.append(late);");
    _ = try engine.tickTimers(0);
    try std.testing.expectEqualStrings("wide.css ", files.asked.items);
    try expectJs(&engine, "getComputedStyle(document.getElementById('a')).left + seen.includes('t load')", "0pxfalse");
    try engine.finishLoad(files.later.items[0].id, Files.answer(Files.all.get(files.later.items[0].name).?));
    _ = try engine.tickTimers(0);
    try expectJs(&engine, "getComputedStyle(document.getElementById('a')).left + seen.includes('t load')", "3pxtrue");

    var refused: Files = .{};
    defer refused.deinit();
    var strict = try refused.open("<style id=s>@import 'wide.css';</style>", .{ .content_security_policy = "default-src 'unsafe-inline'" });
    defer strict.deinit();
    try std.testing.expectEqualStrings("", refused.asked.items);
    try expectJs(&strict, "getComputedStyle(document.getElementById('a')).left + seen.join()", "0pxs error");
}

const shadow_page =
    \\<!doctype html><body><script>function thrown(f) { try { f(); return 'nothing' } catch (e) { return e.name + (e instanceof DOMException ? ' DOM' : '') } }
    \\function flags(r) { return [r.mode, r.delegatesFocus, r.clonable, r.serializable, r.slotAssignment].join() }</script>
    \\<div id=h><template shadowrootmode=open shadowrootdelegatesfocus shadowrootclonable shadowrootserializable><b>old</b><i></i></template><u>light</u></div>
    \\<div id=c><template shadowrootmode=closed><b>old</b></template></div><div id=plain></div>
;

/// Each expression is for the same page, one after another.
fn expectShadows(cases: []const [2][]const u8) !void {
    for ([_]bool{ false, true }) |is_streamed| {
        var engine = try BrowserEngine.init(std.testing.allocator, .{ .viewport_width = 320, .viewport_height = 200 });
        defer engine.deinit();
        if (is_streamed) {
            const half = shadow_page.len / 2;
            try engine.navigateHtmlStreamed("https://site.example/", &.{ shadow_page[0..half], shadow_page[half..] });
        } else try engine.navigateHtml("https://site.example/", shadow_page);
        for (cases) |case| try expectJs(&engine, case[0], case[1]);
    }
}

test "attachShadow takes over the shadow root of a template once, which stays as its markup says" {
    const other_options = "{ delegatesFocus: false, clonable: false, serializable: false, slotAssignment: 'manual', mode: 'open' }";
    try expectShadows(&.{
        .{ "var r = h.shadowRoot, b = r.firstChild, copy = h.cloneNode(true); flags(r)", "open,true,true,true,named" },
        .{ "thrown(() => h.attachShadow({ mode: 'closed' })) + ' ' + r.innerHTML", "NotSupportedError DOM <b>old</b><i></i>" },
        .{ "[h.attachShadow(" ++ other_options ++ ") === r, h.shadowRoot === r, r.childNodes.length, b.parentNode === null, h.innerHTML, flags(r)].join()", "true,true,0,true,<u>light</u>,open,true,true,true,named" },
        .{ "r.innerHTML = '<s>new</s>'; thrown(() => h.attachShadow({ mode: 'open' })) + ' ' + r.innerHTML", "NotSupportedError DOM <s>new</s>" },
        // A copy can be taken over as well, and one that is made of what was taken over cannot.
        .{ "var s = copy.shadowRoot; [s.innerHTML, copy.attachShadow({ mode: 'open' }) === s, s.innerHTML, flags(s)].join()", "<b>old</b><i></i>,true,,open,true,true,true,named" },
        .{ "thrown(() => h.cloneNode(true).attachShadow({ mode: 'open' }))", "NotSupportedError DOM" },
        // The markup says nothing of a closed one, and the script that takes it over cannot change that.
        .{ "thrown(() => c.attachShadow({ mode: 'open' })) + ' ' + flags(r = c.attachShadow({ mode: 'closed', delegatesFocus: true, clonable: true, serializable: true })) + r.childNodes.length", "NotSupportedError DOM closed,false,false,false,named0" },
        .{ "plain.setHTMLUnsafe('<p><template shadowrootmode=open shadowrootclonable>t</template></p>'); var p = plain.firstChild; r = p.shadowRoot; [p.attachShadow({ mode: 'open', serializable: true }) === r, r.innerHTML, flags(r), thrown(() => p.attachShadow({ mode: 'open' }))].join()", "true,,open,false,true,false,named,NotSupportedError DOM" },
    });
}

test "attachShadow reads its options, and only some elements of HTML can have a shadow root" {
    const svg = "http://www.w3.org/2000/svg";
    const mathml = "http://www.w3.org/1998/Math/MathML";
    try expectShadows(&.{
        .{ "var made = (o, name = 'div') => document.createElement(name).attachShadow(o); flags(made({ mode: 'open' }))", "open,false,false,false,named" },
        .{ "flags(made({ mode: 'closed', delegatesFocus: 1, clonable: {}, serializable: 'x', slotAssignment: 'manual' }))", "closed,true,true,true,manual" },
        .{ "flags(made(Object.create({ mode: 'open', slotAssignment: 'manual', clonable: true })))", "open,false,true,false,manual" },
        .{ "flags(made({ mode: 'open', slotAssignment: undefined, clonable: undefined }))", "open,false,false,false,named" },
        .{ "flags((() => { const d = document.createElement('div'); d.attachShadow({ mode: 'open', slotAssignment: 'manual', clonable: true }); return d.cloneNode().shadowRoot })())", "open,false,true,false,manual" },
        .{ "var read = []; made(new Proxy({ mode: 'open' }, { get(o, name) { read.push(name); return o[name] } })); read.join()", "clonable,delegatesFocus,mode,serializable,slotAssignment" },
        .{ "[undefined, null, {}, 1, { mode: 'ajar' }, { mode: 'open', slotAssignment: 'Manual' }].map(o => thrown(() => made(o))).join()", "TypeError,TypeError,TypeError,TypeError,TypeError,TypeError" },
        .{ "[thrown(() => plain.attachShadow()), plain.attachShadow.length, plain.shadowRoot].join()", "TypeError,1," },
        .{ "var each = list => [...new Set(list), list.length].join(); each(['" ++ svg ++ "', '" ++ mathml ++ "', null, 'urn:x'].flatMap(ns => ['div', 'x-a'].map(name => thrown(() => document.createElementNS(ns, name).attachShadow({ mode: 'open' })))))", "NotSupportedError DOM,8" },
        .{ "plain.innerHTML = '<svg><g></g></svg><math><mi></mi></math>'; each([...plain.querySelectorAll('*')].map(e => thrown(() => e.attachShadow({ mode: 'open' }))))", "NotSupportedError DOM,4" },
        .{ "['input', 'a', 'template', 'x-a', 'section'].map(name => thrown(() => made({ mode: 'open' }, name))).join()", "NotSupportedError DOM,NotSupportedError DOM,NotSupportedError DOM,nothing,nothing" },
    });
}

test "getHTML shows the serializable shadow roots, the given ones, or both, each as it is" {
    const from_markup = "<div id=\"h\"><template shadowrootmode=\"open\" shadowrootdelegatesfocus=\"\" shadowrootserializable=\"\" shadowrootclonable=\"\"><b>old</b><i></i></template><u>light</u></div>";
    const without = "<div id=\"h\"><u>light</u></div>";
    const is_serializable = "<p><template shadowrootmode=\"closed\" shadowrootserializable=\"\">s</template></p>";
    const is_not = "<p><template shadowrootmode=\"open\">n<p><template shadowrootmode=\"closed\" shadowrootclonable=\"\">in</template></p></template></p>";
    try expectShadows(&.{
        .{ "function add(to, o, text) { const e = to.appendChild(document.createElement('p')), r = e.attachShadow(o); r.append(text); return r } plain.append(h); var s = add(plain, { mode: 'closed', serializable: true }, 's'), n = add(plain, { mode: 'open' }, 'n'), i = add(n, { mode: 'closed', clonable: true }, 'in'); plain.getHTML()", without ++ "<p></p><p></p>" },
        .{ "plain.getHTML({ serializableShadowRoots: true })", from_markup ++ is_serializable ++ "<p></p>" },
        .{ "plain.getHTML({ shadowRoots: [n, i] })", without ++ "<p></p>" ++ is_not },
        .{ "plain.getHTML({ serializableShadowRoots: false, shadowRoots: [n, i] })", without ++ "<p></p>" ++ is_not },
        .{ "plain.getHTML({ shadowRoots: [h.shadowRoot] })", from_markup ++ "<p></p><p></p>" },
        .{ "plain.getHTML({ serializableShadowRoots: true, shadowRoots: [n, i] })", from_markup ++ is_serializable ++ is_not },
        // One that is in the shadow tree of another is not there without that.
        .{ "plain.getHTML({ shadowRoots: [i] }) + n.getHTML({ shadowRoots: [i] })", without ++ "<p></p><p></p>n<p><template shadowrootmode=\"closed\" shadowrootclonable=\"\">in</template></p>" },
        // The options are a dictionary, and the roots any iterable of nothing else.
        .{ "plain.getHTML(Object.create({ serializableShadowRoots: true })) === plain.getHTML({ get serializableShadowRoots() { return 1 } })", "true" },
        .{ "plain.getHTML({ shadowRoots: new Set([n, i]) })", without ++ "<p></p>" ++ is_not },
        .{ "plain.getHTML(Object.create({ shadowRoots: (function* () { yield n; yield i })() }))", without ++ "<p></p>" ++ is_not },
        .{ "[undefined, null, {}, { shadowRoots: undefined }, { shadowRoots: [] }].every(o => plain.getHTML(o) === plain.getHTML())", "true" },
        .{ "[[null], [undefined], [n, plain], ['x'], [document], new Set([{}]), null, 1, {}].map(shadowRoots => thrown(() => plain.getHTML({ shadowRoots }))).join()", "TypeError,TypeError,TypeError,TypeError,TypeError,TypeError,TypeError,TypeError,TypeError" },
        // A wrong one ends it before the next is asked for, and closes the iterator.
        .{ "var ran = []; [thrown(() => plain.getHTML({ shadowRoots: (function* () { ran.push('first'); yield null; ran.push('late'); throw new Error('late') })() })), ran].join()", "TypeError,first" },
        .{ "ran = []; [thrown(() => plain.getHTML({ shadowRoots: (function* () { try { yield n; ran.push('second'); yield plain; ran.push('late') } finally { ran.push('closed') } })() })), ran].join()", "TypeError,second,closed" },
        .{ "ran = []; var steps = { [Symbol.iterator]() { return this }, next() { ran.push('next'); return { value: 1 } }, return() { ran.push('return'); throw new RangeError } }; [thrown(() => plain.getHTML({ shadowRoots: steps })), ran].join()", "TypeError,next,return" },
        // What the iterator itself throws is thrown, and does not close it.
        .{ "ran = []; steps.next = () => { ran.push('next'); throw new RangeError }; [thrown(() => plain.getHTML({ shadowRoots: steps })), ran].join()", "RangeError,next" },
        .{ "[thrown(() => plain.getHTML(1)), thrown(() => plain.getHTML({ get shadowRoots() { throw new RangeError } })), thrown(() => plain.getHTML.call(document)), plain.getHTML.length].join()", "TypeError,RangeError,TypeError,0" },
        .{ "read = []; plain.getHTML(new Proxy({}, { get(_, name) { read.push(name) } })); read.join()", "serializableShadowRoots,shadowRoots" },
        .{ "[n.serializable, i.serializable, plain.innerHTML.includes('template')].join()", "false,false,false" },
        // What was asked for makes the same again, but for what its markup does not say.
        .{ "var again = document.createElement('div'); again.setHTMLUnsafe(plain.getHTML({ serializableShadowRoots: true, shadowRoots: [n] })); [flags(again.firstChild.shadowRoot), flags(again.lastChild.shadowRoot)].join(' ')", "open,true,true,true,named open,false,false,false,named" },
    });
}
