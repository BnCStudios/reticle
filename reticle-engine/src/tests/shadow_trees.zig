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
    return openWith(&.{}, script);
}

fn openWith(external_stylesheets: []const []const u8, comptime script: []const u8) !BrowserEngine {
    var engine = try BrowserEngine.init(testing.allocator, .{ .viewport_width = 320, .viewport_height = 240, .external_stylesheets = external_stylesheets });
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

test "a slot that was given only what nobody sees does not show its own content" {
    var engine = try open(
        \\host.append(document.createTextNode(''));
        \\host.insertAdjacentHTML('beforeend', '<script type="application/json" slot=data>{}</scr' + 'ipt>');
        \\show('<style>button{width:80px;height:24px;border:0;margin:0;padding:0;display:block}</style><slot><button id=a></button></slot><slot name=data><button id=b></button></slot><slot name=none data-zbe-filled><button id=c></button></slot>', 'closed');
        \\for (const b of root.querySelectorAll('button')) b.onclick = () => log.push(b.id);
        \\function boxes() { return [...root.querySelectorAll('button')].map(b => b.getClientRects().length).join(); }
    );
    defer engine.deinit();
    try expectJs(&engine, "[...root.querySelectorAll('slot')].map(s => s.assignedNodes().length).join()", "1,1,0");
    try expectJs(&engine, "boxes()", "0,0,1");
    _ = try engine.click(5, 5);
    try expectJs(&engine, "log.join()", "c");
    // Without them it does.
    try expectJs(&engine, "host.firstChild.remove(); boxes()", "1,0,1");
    try expectJs(&engine, "host.textContent = ''; boxes()", "1,1,1");
    _ = try engine.click(5, 5);
    try expectJs(&engine, "log.join()", "c,a");
}

test "external style sheets are of the document, not of its shadow trees" {
    var engine = try openWith(&.{"button { display: none }"},
        \\show('<button id=in style="width:60px;height:20px"></button>', 'closed');
        \\document.body.insertAdjacentHTML('beforeend', '<button id=out></button>');
        \\var both = [root.getElementById('in'), document.getElementById('out')];
    );
    defer engine.deinit();
    try expectJs(&engine, "both.map(b => b.getClientRects().length).join()", "1,0");
    try expectJs(&engine, "both.map(b => getComputedStyle(b).display === 'none').join()", "false,true");
}

test "an element without a box does not have that of its pseudo-element" {
    var engine = try open(
        \\host.style.display = 'contents';
        \\show('<style>:host::before{content:"";display:block;width:40px;height:12px}</style>');
        \\document.head.insertAdjacentHTML('beforeend', '<style>#plain::after{content:"";display:block;width:40px;height:12px}</style>');
        \\document.body.insertAdjacentHTML('beforeend', '<p id=plain style="display:contents"></p>');
        \\var both = [host, document.getElementById('plain')];
    );
    defer engine.deinit();
    try expectJs(&engine, "both.map(e => e.getClientRects().length + ':' + box(e)).join(' ')", "0:0,0,0,0 0:0,0,0,0");
    // What is painted there still belongs to it.
    try expectJs(&engine, "[document.elementFromPoint(5, 5).id, document.elementFromPoint(5, 17).id].join()", "host,plain");
    try expectJs(&engine, "host.style.display = 'block'; box(host)", "0,0,320,12");
}

test "an id in a shadow tree says nothing about the element of the document with that id" {
    var engine = try open(
        \\show('<button id=same style="display:block;width:60px;height:30px;margin:0"></button><button id=inner style="display:block;height:10px;margin:0"></button>', 'closed');
        \\document.body.insertAdjacentHTML('beforeend', '<button id=same style="display:block;width:80px;height:45px;margin:0"></button>');
    );
    defer engine.deinit();
    const rect = (try engine.elementRectById("same")).?;
    try testing.expectEqualDeep([4]f32{ 0, 40, 80, 45 }, [4]f32{ rect.x, rect.y, rect.w, rect.h });
    try testing.expect(try engine.elementRectById("inner") == null);

    var tree = try support.cdp(&engine, "{{\"id\":1,\"method\":\"Accessibility.getFullAXTree\"}}", .{});
    defer tree.deinit();
    const same = support.nodeById(&engine, "same");
    var found = false;
    for (tree.value.object.get("result").?.object.get("nodes").?.array.items) |node| {
        if (node.object.get("backendDOMNodeId").?.integer != engine.state.devtools.numberOf(same)) continue;
        found = true;
        const box = node.object.get("boundingBox").?.object;
        for ([_][]const u8{ "x", "y", "width", "height" }, [_]f64{ 0, 40, 80, 45 }) |name, want| {
            const got: f64 = switch (box.get(name).?) {
                .integer => |v| @floatFromInt(v),
                .float => |v| v,
                else => return error.TestUnexpectedResult,
            };
            try testing.expectEqual(want, got);
        }
    }
    try testing.expect(found);
}

test "selectors see the mode of a template that makes no shadow tree" {
    var engine = try open(
        \\document.head.insertAdjacentHTML('beforeend', '<style>template[shadowrootmode] + b { display: none }</style>');
        \\host.innerHTML = '<template shadowrootmode=bogus></template><b>x</b>';
    );
    defer engine.deinit();
    try expectJs(&engine, "host.querySelector('b').getClientRects().length", "0");
}

test "slots that script fills have nothing else, and show what they were given" {
    var engine = try open(
        \\host.innerHTML = '<b slot=x style="display:block;height:10px"></b><i style="display:block;height:20px"></i>';
        \\root = host.attachShadow({ mode: 'open', slotAssignment: 'manual' });
        \\root.innerHTML = '<slot id=s><u style="display:block;height:7px"></u></slot><slot id=x name=x></slot>';
        \\var b = host.querySelector('b'), i = host.querySelector('i'), u = root.querySelector('u'), [s, x] = root.querySelectorAll('slot');
        \\var t = host.appendChild(document.createTextNode('text'));
        \\function shown() { return [b, i, u].map(e => e.getBoundingClientRect()).map(r => r.y + ':' + r.height).join(' '); }
        \\function slots() { return [s, x].map(e => e.assignedNodes().map(n => n.nodeName).join('+')).join() + ' ' + [b, i, t].map(n => n.assignedSlot && n.assignedSlot.id).join(); }
        \\function thrown(f) { try { f(); return 'nothing' } catch (e) { return e.name } }
    );
    defer engine.deinit();
    const Case = [2][]const u8;
    for ([_]Case{
        .{ "slots() + ' ' + [s, x].map(e => e.assignedElements().length).join()", ", ,, 0,0" },
        .{ "[shown(), host.offsetHeight].join(' ')", "0:0 0:0 0:7 7" },
        .{ "[s.assign(i), slots()].join()", ",I, ,s," },
        .{ "[shown(), host.offsetHeight].join(' ')", "0:0 0:20 0:0 20" },
        // What is given to another slot leaves the first, and giving replaces what was there.
        .{ "x.assign(b, i, b); slots()", ",B+I x,x," },
        .{ "shown()", "7:10 17:20 0:7" },
        .{ "x.assign(t, b); slots()", ",#text+B x,,x" },
        .{ "var line = host.offsetHeight - 17; [line > 0, shown().startsWith((7 + line) + ':10')].join()", "true,true" },
        .{ "s.assign(t); [slots(), host.offsetHeight === line + 10].join()", "#text,B x,,s,true" },
        .{ "s.assign(); x.assign(); [slots(), shown()].join()", ", ,,,0:0 0:0 0:7" },
        // It counts only for children of the host and slots of its shadow tree, and holds outside of them.
        .{ "s.assign(b, i); b.remove(); var out = slots(); host.append(b); [out, slots()].join(' ')", "I, ,s, B+I, s,s," },
        .{ "s.remove(); out = slots(); root.append(s); [out, slots()].join(' ')", ", ,, B+I, s,s," },
        .{ "s.assign(u); [s.assignedNodes().length, s.assignedNodes({ flatten: true })[0] === u, u.assignedSlot].join()", "0,true," },
        .{ "[[null], ['b'], [document], [document.createComment('')], [b, root]].map(a => thrown(() => s.assign(...a))).join()", "TypeError,TypeError,TypeError,TypeError,TypeError" },
        .{ "[s.assign.length, thrown(() => s.assign.call(b)), Object.hasOwn(HTMLSlotElement.prototype, 'assign')].join()", "0,TypeError,true" },
    }) |case| try expectJs(&engine, case[0], case[1]);
}

test "what assign gives a slot is shown in that order, and selectors see that of the document" {
    var engine = try open(assigned_order.script);
    defer engine.deinit();
    for (assigned_order.cases) |case| try expectJs(&engine, case[0], case[1]);
}

/// For a page with an element `host`. `xml_pages.zig` has the same for XHTML.
pub const assigned_order = struct {
    pub const script =
        \\document.head.appendChild(document.createElement('style')).textContent = '#host b, #host i { display: block; width: 50px; height: 10px } #host b:first-child { width: 30px } #host b + i { height: 20px } #host span { display: inline-block; width: 40px; height: 5px } #host span + span { width: 60px }';
        \\var host = document.getElementById('host'), make = (name) => host.appendChild(name ? document.createElement(name) : document.createTextNode('text'));
        \\var b = make('b'), i = make('i'), t = make(), v = make('span'), w = make('span');
        \\var root = host.attachShadow({ mode: 'open', slotAssignment: 'manual' }), [s, x] = [1, 2].map(() => root.appendChild(document.createElement('slot')));
        \\function left(e) { return e.getBoundingClientRect().x - host.getBoundingClientRect().x; }
        \\function top_of(e) { return e.getBoundingClientRect().y - host.getBoundingClientRect().y; }
        \\function blocks() { return [b, i].map(e => [top_of(e), e.offsetWidth, e.offsetHeight].join(':')).join(' '); }
    ;
    pub const cases = [_][2][]const u8{
        .{ "s.assign(b, i); blocks()", "0:30:10 10:50:20" },
        // What selectors say of the order in the document stays.
        .{ "s.assign(i, b); blocks()", "20:30:10 0:50:20" },
        // Texts among blocks.
        .{ "s.assign(i, t, b); var line = host.offsetHeight - 30; [line > 0, top_of(i), top_of(b) === 20 + line].join()", "true,0,true" },
        .{ "s.assign(t, i, b); [top_of(i) === line, top_of(b) === line + 20].join()", "true,true" },
        // And in a line.
        .{ "s.assign(w, v); [left(w), left(v)].join()", "0,60" },
        .{ "s.assign(w, t, v); var text = left(v) - 60; [left(w), text > 0].join()", "0,true" },
        .{ "s.assign(t, w, v); [left(w) === text, left(v) === text + 60].join()", "true,true" },
        // Each slot has an order of its own, of any length.
        .{ "x.assign(i, b); s.assign(w, v); [left(w), left(v), top_of(b) - top_of(i)].join()", "0,60,20" },
        .{ "var many = Array.from({ length: 12 }, () => make('i')); s.assign(...many.toReversed()); many.map(top_of).join()", "110,100,90,80,70,60,50,40,30,20,10,0" },
    };
};

test "assign says nothing while the names decide" {
    var engine = try open(
        \\host.innerHTML = '<b slot=x></b><i></i>';
        \\show('<slot></slot><slot name=x></slot>');
        \\var [s, x] = root.children, [b, i] = host.children;
        \\function slots() { return [s, x].map(e => e.assignedNodes().map(n => n.nodeName).join('+')).join() + ' ' + (b.assignedSlot === x) + (i.assignedSlot === s); }
    );
    defer engine.deinit();
    try expectJs(&engine, "slots()", "I,B truetrue");
    try expectJs(&engine, "x.assign(i); s.assign(b); slots()", "I,B truetrue");
    // Given to a slot of a tree that is filled by hand, they count there.
    try expectJs(&engine, "var by_hand = document.createElement('div'); by_hand.attachShadow({ mode: 'closed', slotAssignment: 'manual' }).append(x); x.assign(b); by_hand.append(b); [x.assignedNodes()[0] === b, b.assignedSlot].join()", "true,");
}
