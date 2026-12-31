//! Shadow trees that are shown: their boxes, what they take from slots and style sheets, and clicks.

const std = @import("std");
const engine_mod = @import("engine");
const support = @import("input_support.zig");

const BrowserEngine = engine_mod.BrowserEngine;
const expectJs = support.expectJs;
const testing = std.testing;

/// `box` is a box as `x,y,width,height`.
const start =
    \\<!doctype html><style>body { margin: 0 } button { width: 1px }</style><body><div id=host></div><script>
    \\var log = [], host = document.getElementById('host'), root;
    \\function show(html, mode) { root = host.attachShadow({ mode: mode || 'open' }); root.innerHTML = html; }
    \\function box(e) { const r = e.getBoundingClientRect(); return [r.x, r.y, r.width, r.height].join(); }
    \\</script>
;

fn open(comptime script: []const u8) !BrowserEngine {
    var engine = try support.initEngine();
    errdefer engine.deinit();
    try engine.navigateHtml(support.page_url, start);
    _ = try engine.evalJs(script);
    return engine;
}

test "controls of open, closed and nested shadow trees have boxes in their host" {
    var engine = try open(
        \\host.style = 'position:absolute;left:20px;top:30px;width:200px';
        \\show('<style>button{width:50px;height:20px;border:0;margin:0;padding:0;display:block}</style><button id=go></button><x-in></x-in>', 'closed');
        \\var inner = root.querySelector('x-in').attachShadow({ mode: 'open' });
        \\inner.innerHTML = '<style>:host{display:block;padding:5px}</style><button id=deep style="display:block;height:10px"></button>';
    );
    defer engine.deinit();
    try expectJs(&engine, "box(root.getElementById('go'))", "20,30,50,20");
    try expectJs(&engine, "box(inner.host)", "20,50,200,20");
    // The style sheets of the trees around it say nothing about its size.
    try expectJs(&engine, "var d = box(inner.getElementById('deep')).split(','); [d[0], d[1], d[2] > 1, d[3]].join()", "25,55,true,10");
    try expectJs(&engine, "box(host)", "20,30,200,40");
    try expectJs(&engine, "[root.getElementById('go').offsetParent === host, root.getElementById('go').offsetLeft].join()", "true,0");
}

test "a layout follows the shadow tree, its slots and its style sheets as they change" {
    var engine = try open(
        \\host.innerHTML = '<b style="display:block;height:10px"></b><i slot=x style="display:block;height:20px"></i>';
        \\show('<slot name=x></slot><slot id=s><u style="display:block;height:7px"></u></slot>');
        \\var b = host.querySelector('b'), i = host.querySelector('i'), u = root.querySelector('u');
    );
    defer engine.deinit();
    try expectJs(&engine, "[box(i), box(b), box(u)].join(' ')", "0,0,320,20 0,20,320,10 0,0,0,0");
    try expectJs(&engine, "b.setAttribute('slot', 'none'); host.lastChild.setAttribute('slot', 'x'); [box(i), box(b), box(u)].join(' ')", "0,0,320,20 0,0,0,0 0,20,320,7");
    try expectJs(&engine, "var sheet = new CSSStyleSheet(); sheet.replaceSync('u { margin-left: 9px } :host { padding-top: 3px } b, i { margin-left: 99px }'); root.adoptedStyleSheets = [sheet]; [box(i), box(u)].join(' ')", "0,3,320,20 9,23,311,7");
    try expectJs(&engine, "sheet.replaceSync(''); [box(i), box(u)].join(' ')", "0,0,320,20 0,20,320,7");
    try expectJs(&engine, "root.append(Object.assign(document.createElement('style'), { textContent: 'u { margin-left: 4px }' })); box(u)", "4,20,316,7");
    try expectJs(&engine, "root.innerHTML = ''; [box(i), box(host)].join(' ')", "0,0,0,0 0,0,320,0");
}

test "clicks reach the controls of a shadow tree, through text in a slot too" {
    var engine = try open(
        \\host.textContent = 'Go';
        \\show('<style>button{width:80px;height:20px;border:0;margin:0;padding:0;display:block;text-align:left}</style><button id=go><slot></slot></button><input type=checkbox id=c style="display:block;margin:0">');
        \\root.getElementById('go').onclick = e => log.push('go ' + (e.target.id || e.target.tagName));
        \\document.onclick = e => log.push('page ' + e.target.id);
    );
    defer engine.deinit();
    _ = try engine.click(4, 10);
    _ = try engine.click(70, 10);
    try expectJs(&engine, "log.join()", "go SLOT,page host,go go,page host");
    try expectJs(&engine, "[root.querySelector(':focus').id, document.activeElement.id].join()", "go,host");
    _ = try engine.click(5, 25);
    try expectJs(&engine, "root.getElementById('c').checked", "true");
    // The page only sees the host.
    try expectJs(&engine, "[document.elementFromPoint(70, 10).id, document.elementsFromPoint(70, 10).map(e => e.id || e.tagName).join()].join(' ')", "host host,BODY,HTML");
}

test "the content of a template stays hidden whatever its attributes say" {
    var engine = try open(
        \\host.innerHTML = '<template></template>x';
        \\host.firstChild.setAttribute('shadowrootmode', 'open'); host.firstChild.content.append('hidden');
        \\host.style = 'display:inline-block';
    );
    defer engine.deinit();
    try expectJs(&engine, "var w = host.getBoundingClientRect().width; host.firstChild.remove(); [w > 0, w === host.getBoundingClientRect().width].join()", "true,true");
}

test "deeply nested shadow trees are laid out" {
    var engine = try open(
        \\var at = host;
        \\for (let i = 0; i < 100; i++) { const r = at.attachShadow({ mode: 'closed' }); r.innerHTML = '<x-a style="display:block"><slot></slot></x-a>'; at = r.firstChild; }
        \\at.style.height = '5px';
    );
    defer engine.deinit();
    try expectJs(&engine, "box(at)", "0,0,320,5");
}
