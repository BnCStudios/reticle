//! `Range`, `StaticRange` and `Selection`.

const std = @import("std");
const engine_mod = @import("engine");
const input_support_mod = @import("input_support.zig");
const recorded_mod = @import("recorded.zig");

const BrowserEngine = engine_mod.BrowserEngine;
const testing = std.testing;
const expectJs = input_support_mod.expectJs;
const open = recorded_mod.open;

const page =
    \\<!doctype html><html><head></head><body><main id=main><p id=p>one<b id=b>two</b>three</p><p id=q>four</p><input id=i value=typed><div id=h></div></main>
    \\<script>
    \\  var el = id => document.getElementById(id), log = [];
    \\  var called = n => n === null ? 'null' : n.id || n.nodeName + (n.nodeValue === null ? '' : ':' + n.nodeValue);
    \\  var ends = r => [called(r.startContainer), r.startOffset, called(r.endContainer), r.endOffset].join(',');
    \\  var of = (a, b, c, d) => { const r = new Range(); r.setStart(a, b); r.setEnd(c, d); return r };
    \\  var html = n => { const d = document.createElement('div'); d.append(n); return d.innerHTML };
    \\  var threw = f => { try { return f() } catch (e) { return e.name } };
    \\  var s = getSelection();
    \\</script></body></html>
;

/// With and without a collection at every safe point.
fn onBoth(comptime check: fn (*BrowserEngine) anyerror!void) !void {
    for ([_]bool{ false, true }) |stress| {
        errdefer std.debug.print("stress {}\n", .{stress});
        var engine = try open(.{ .js = .{ .heap = .{ .stress = stress } } }, page);
        defer engine.deinit();
        try check(&engine);
    }
}

test "a range has the interface of the standard" {
    try onBoth(struct {
        fn check(engine: *BrowserEngine) !void {
            try expectJs(engine, "var r = new Range(); [ends(r), r.collapsed, r instanceof AbstractRange, String(Object.prototype.toString.call(r)), Range.END_TO_START, r.START_TO_END].join()", "#document,0,#document,0,true,true,[object Range],3,1");
            try expectJs(engine, "ends(document.createRange()) + threw(() => Range()) + threw(() => new AbstractRange())", "#document,0,#document,0TypeErrorTypeError");
            try expectJs(engine, "var r = of(el('p').firstChild, 1, el('b').firstChild, 2); [r, called(r.commonAncestorContainer), r.comparePoint(el('p'), 0), r.isPointInRange(el('b'), 0), r.intersectsNode(el('q')), r.intersectsNode(el('b'))].join()", "netw,p,-1,true,false,true");
            try expectJs(engine, "var r = new Range(), t = document.createRange(); r.selectNode(el('p')); t.selectNode(el('q')); [r.compareBoundaryPoints(0, t), t.compareBoundaryPoints(Range.END_TO_END, r), threw(() => r.compareBoundaryPoints(4, t)), threw(() => r.compareBoundaryPoints(0, {}))].join()", "-1,1,NotSupportedError,TypeError");
            try expectJs(engine, "var r = new Range(); [threw(() => r.setStart(el('b'), 2)), threw(() => r.setStart(document.doctype, 0)), threw(() => r.selectNode(document)), threw(() => r.setStart(null, 0)), threw(() => r.surroundContents(document))].join()", "IndexSizeError,InvalidNodeTypeError,InvalidNodeTypeError,TypeError,InvalidNodeTypeError");
        }
    }.check);
}

test "a range follows the changes of the tree" {
    try onBoth(struct {
        fn check(engine: *BrowserEngine) !void {
            _ = try engine.evalJs("var r = of(el('p').firstChild, 2, el('p').lastChild, 4), t = of(el('p'), 1, el('p'), 2)");
            try expectJs(engine, "el('p').firstChild.insertData(0, 'xx'); ends(r)", "#text:xxone,4,#text:three,4");
            try expectJs(engine, "el('p').prepend('new'); ends(t)", "p,2,p,3");
            try expectJs(engine, "el('p').lastChild.splitText(2); ends(r)", "#text:xxone,4,#text:ree,2");
            try expectJs(engine, "el('p').normalize(); ends(r) + ' ' + ends(t)", "#text:newxxone,7,#text:three,4 p,1,p,2");
            try expectJs(engine, "el('b').remove(); ends(t) + t.collapsed", "p,1,p,1true");
            try expectJs(engine, "el('p').innerHTML = ''; ends(r)", "p,0,p,0");
            try expectJs(engine, "el('p').remove(); ends(r) + ends(t)", "main,0,main,0main,0,main,0");
        }
    }.check);
}

test "the contents of a range go, are copied, and are put around" {
    try onBoth(struct {
        fn check(engine: *BrowserEngine) !void {
            _ = try engine.evalJs("var r = of(el('p').firstChild, 1, el('b').firstChild, 1)");
            try expectJs(engine, "html(r.cloneContents())", "ne<b id=\"b\">t</b>");
            try expectJs(engine, "threw(() => r.surroundContents(document.createElement('i')))", "InvalidStateError");
            try expectJs(engine, "html(r.extractContents()) + '|' + el('p').innerHTML + '|' + ends(r)", "ne<b id=\"b\">t</b>|o<b id=\"b\">wo</b>three|p,1,p,1");
            try expectJs(engine, "r.insertNode(document.createElement('hr')); el('p').innerHTML + ends(r)", "o<hr><b id=\"b\">wo</b>threep,1,p,2");
            try expectJs(engine, "var i = document.createElement('i'); r.surroundContents(i); el('p').innerHTML + ends(r)", "o<i><hr></i><b id=\"b\">wo</b>threep,1,p,2");
            try expectJs(engine, "r.selectNodeContents(el('b')); r.deleteContents(); el('b').outerHTML", "<b id=\"b\"></b>");
            try expectJs(engine, "var f = r.createContextualFragment('<u>x</u><script>log.push(1)<\\/script>'); const made = f.childNodes.length; el('q').append(f); made + ',' + log", "2,1");
        }
    }.check);
}

test "markup is parsed for where a range starts" {
    try onBoth(struct {
        fn check(engine: *BrowserEngine) !void {
            _ = try engine.evalJs("var parsed = (node, text) => { const r = new Range(); r.selectNodeContents(node); return r.createContextualFragment(text) }");
            try expectJs(engine, "html(parsed(document.createElement('tr'), '<td>1<td>2')) + html(parsed(el('p'), '<td>1<td>2')) + html(parsed(document.documentElement, '<td>1<p>2'))", "<td>1</td><td>2</td>121<p>2</p>");
            try expectJs(engine, "parsed(document.createElementNS('http://www.w3.org/2000/svg', 'g'), '<a/><b/>').firstChild.namespaceURI", "http://www.w3.org/2000/svg");
            try expectJs(engine, "const t = document.createElement('template'); html(parsed(t, '<td>1')) + t.content.childNodes.length", "<td>1</td>0");
        }
    }.check);
}

test "script keeps a range with its nodes, and a range that nobody has goes" {
    var engine = try open(.{}, page);
    defer engine.deinit();
    _ = try engine.evalJs("var r = (() => { const d = document.createElement('div'); d.innerHTML = '<i id=far>x</i>'; const r = new Range(); r.selectNodeContents(d.firstChild); return r })()");
    _ = try engine.evalJs("for (let i = 0; i < 20000; i++) { const t = new Range(); t.selectNode(el('b')) }");
    try expectJs(&engine, "ends(r) + r.startContainer.parentNode.localName", "far,0,far,1div");
    try testing.expect(engine.dom().nodes.ranges.count < 10000);
}

test "a selection is one range with a direction" {
    try onBoth(struct {
        fn check(engine: *BrowserEngine) !void {
            try expectJs(engine, "[s === document.getSelection(), s.rangeCount, s.type, s.anchorNode, s.anchorOffset, s.isCollapsed, s.direction, String(s), threw(() => s.getRangeAt(0)), threw(() => s.collapseToStart()), threw(() => s.extend(el('p'), 0))].join()", "true,0,None,,0,true,none,,IndexSizeError,InvalidStateError,InvalidStateError");
            try expectJs(engine, "var r = of(el('b').firstChild, 1, el('q').firstChild, 2); s.addRange(r); [s.getRangeAt(0) === r, s.type, s.direction, String(s)].join()", "true,Range,forward,wothree\n\nfo");
            try expectJs(engine, "s.addRange(new Range()); s.getRangeAt(0).collapse(true); [s.type, called(s.focusNode), s.focusOffset].join()", "Caret,#text:two,1");
            try expectJs(engine, "s.extend(el('p'), 0); [s.direction, called(s.anchorNode), s.anchorOffset, called(s.focusNode), s.focusOffset, ends(s.getRangeAt(0))].join()", "backward,#text:two,1,p,0,p,0,#text:two,1");
            try expectJs(engine, "[s.containsNode(el('p').firstChild), s.containsNode(el('b')), s.containsNode(el('b'), true)].join()", "true,false,true");
            try expectJs(engine, "s.deleteFromDocument(); el('p').innerHTML + s.isCollapsed", "<b id=\"b\">wo</b>threetrue");
            try expectJs(engine, "s.setBaseAndExtent(el('q'), 1, el('p'), 0); s.collapseToEnd(); called(s.anchorNode) + s.anchorOffset", "q1");
            try expectJs(engine, "s.selectAllChildren(el('q')); el('q').remove(); [called(s.anchorNode), s.rangeCount].join()", "main,1");
            try expectJs(engine, "threw(() => s.removeRange(new Range())) + (s.removeRange(s.getRangeAt(0)), s.rangeCount)", "NotFoundError0");
        }
    }.check);
}

test "a selection is not in two places" {
    try onBoth(struct {
        fn check(engine: *BrowserEngine) !void {
            try expectJs(engine, "var t = el('i'); t.focus(); t.select(); String(s)", "typed");
            try expectJs(engine, "s.selectAllChildren(el('b')); String(s)", "two");
            try expectJs(engine, "var root = el('h').attachShadow({ mode: 'open' }); root.innerHTML = '<u id=u>deep</u>'; s.setBaseAndExtent(el('b'), 0, root.firstChild, 1); const [r] = s.getComposedRanges({ shadowRoots: [root] }), [o] = s.getComposedRanges(); ends(r) + ' ' + ends(o)", "b,0,u,1 b,0,main,4");
            try expectJs(engine, "s.getComposedRanges()[0] instanceof StaticRange", "true");
        }
    }.check);
}

test "what nobody sees or can select is not in the text of a selection" {
    var engine = try open(.{}, "<div id=a>start <span style='user-select: none'>x <b>y</b><i style='user-select: text'>z</i></span> <u hidden>h</u>end</div><p id=b>one<br>two<select><option>o</select>");
    defer engine.deinit();
    try expectJs(&engine, "getSelection().selectAllChildren(a); String(getSelection())", "start z end");
    try expectJs(&engine, "getSelection().selectAllChildren(a.children[0].firstElementChild); String(getSelection())", "");
    try expectJs(&engine, "getSelection().setBaseAndExtent(b.firstChild, 1, b, 3); String(getSelection())", "ne\ntwo");
}

test "selectionchange comes before a timer that is set after it" {
    var engine = try open(.{}, page);
    defer engine.deinit();
    _ = try engine.evalJs("document.addEventListener('selectionchange', () => log.push('change')); setTimeout(() => { s.collapse(el('p'), 0); setTimeout(() => { log.push('timer'); s.collapse(el('p'), 0) }) })");
    _ = try engine.tickTimers(50);
    try expectJs(&engine, "log.join()", "change,timer");
}

test "selectionchange is fired once for the changes of a frame" {
    var engine = try open(.{}, page);
    defer engine.deinit();
    _ = try engine.evalJs("document.addEventListener('selectionchange', e => log.push(e.target.nodeName)); s.collapse(el('p'), 0); s.extend(el('p'), 2); s.getRangeAt(0).collapse(); var before = log.length");
    _ = try engine.tickTimers(50);
    try expectJs(&engine, "before + log.join()", "0#document");
}

test "what a listener of selectionchange selects has a task of its own" {
    try onBoth(struct {
        fn check(engine: *BrowserEngine) !void {
            _ = try engine.evalJs("var heard = (name, again) => () => { log.push(name); queueMicrotask(() => log.push('microtask')); if (log.length < 2) again() }, t = el('i')");
            // From a timer, as what a script leaves waiting is fired when it ends. The `select` event of the
            // field waits beside the change.
            _ = try engine.evalJs("t.addEventListener('selectionchange', heard('change', () => t.setSelectionRange(2, 3))); setTimeout(() => t.setSelectionRange(0, 1))");
            _ = try engine.tickTimers(50);
            try expectJs(engine, "log.join()", "change,microtask,change,microtask");
            // The one that waits for the field already comes before that of the listener.
            _ = try engine.evalJs("log = []; var told = heard('document', () => s.collapse(el('p'), 1)); document.onselectionchange = e => { if (e.target === document) told() }; setTimeout(() => { s.collapse(el('p'), 0); t.setSelectionRange(3, 3) })");
            _ = try engine.tickTimers(50);
            try expectJs(engine, "log.join()", "document,change,microtask,microtask,document,microtask");
        }
    }.check);
}

test "what a listener selects when a script ends has a task of its own" {
    try onBoth(struct {
        fn check(engine: *BrowserEngine) !void {
            // The change of the listener would come before the `select` event, were it in the same task.
            _ = try engine.evalJs("var t = el('i'), heard = (name, again) => () => { log.push(name); queueMicrotask(() => log.push('microtask')); if (log.length < 2) again() }; t.onselect = () => log.push('select')");
            _ = try engine.evalJs("t.addEventListener('selectionchange', heard('change', () => t.setSelectionRange(2, 3))); t.setSelectionRange(0, 1)");
            _ = try engine.tickTimers(50);
            try expectJs(engine, "log.join()", "change,microtask,select,change,microtask,select");
        }
    }.check);
}

test "a field that a listener of the document changes tells of both changes" {
    try onBoth(struct {
        fn check(engine: *BrowserEngine) !void {
            _ = try engine.evalJs("var t = el('i'), change = at => { s.collapse(el('p'), at); t.setSelectionRange(3, 3) }; t.onselect = () => log.push('select'); t.onselectionchange = () => log.push('field' + t.selectionStart)");
            _ = try engine.evalJs("document.onselectionchange = e => { if (e.target !== document) return; log.push('document'); setTimeout(() => log.push('timer')); t.setSelectionRange(1, 2) }");
            _ = try engine.evalJs("setTimeout(() => change(0))");
            _ = try engine.tickTimers(50);
            try expectJs(engine, "log.join()", "document,field1,timer,field1,select,select");
            _ = try engine.evalJs("log = []; change(1)");
            _ = try engine.tickTimers(50);
            try expectJs(engine, "log.join()", "document,field1,select,field1,select,timer");
        }
    }.check);
}

test "selectionchange tells of an offset that children before it change" {
    try onBoth(struct {
        fn check(engine: *BrowserEngine) !void {
            _ = try engine.evalJs("var q = el('q'); q.innerHTML = '<i></i><b></b><u></u>'; s.collapse(q, 2); document.onselectionchange = () => log.push(s.anchorOffset)");
            _ = try engine.tickTimers(50);
            try expectJs(engine, "log.join()", "2");
            _ = try engine.evalJs("q.prepend(document.createElement('a'))");
            _ = try engine.tickTimers(50);
            _ = try engine.evalJs("q.append(document.createElement('a')); q.lastChild.before('text'); q.lastChild.remove()");
            _ = try engine.tickTimers(50);
            _ = try engine.evalJs("q.firstChild.remove()");
            _ = try engine.tickTimers(50);
            _ = try engine.evalJs("q.firstChild.remove()");
            _ = try engine.tickTimers(50);
            try expectJs(engine, "log.join()", "2,3,2,1");
        }
    }.check);
}

test "a node that is replaced with itself takes the points in it out" {
    try onBoth(struct {
        fn check(engine: *BrowserEngine) !void {
            _ = try engine.evalJs("var r = of(el('b').firstChild, 1, el('p').lastChild, 2), seen = new MutationObserver(() => {}); seen.observe(el('p'), { childList: true })");
            try expectJs(engine, "var same = el('p').replaceChild(el('b'), el('b')) === el('b'); same + seen.takeRecords().map(m => m.removedNodes.length + '' + m.addedNodes.length + called(m.previousSibling) + called(m.nextSibling)).join()", "true10#text:one#text:three,01#text:one#text:three");
            try expectJs(engine, "ends(r) + el('p').textContent", "p,1,#text:three,2onetwothree");
        }
    }.check);
}

test "emptying a field whose caret is at its start fires no selectionchange" {
    try onBoth(struct {
        fn check(engine: *BrowserEngine) !void {
            _ = try engine.evalJs("el('q').append(document.createElement('textarea')); var fields = [el('i'), el('q').lastChild, el('i').cloneNode()]; for (const t of fields) { t.addEventListener('selectionchange', () => log.push(t.localName)); t.select() }");
            _ = try engine.tickTimers(50);
            _ = try engine.evalJs("for (const t of fields) { t.value = 'XXXX'; t.blur(); t.setSelectionRange(0, 0) }");
            _ = try engine.tickTimers(50);
            for ([_][]const u8{ "fields[0]", "fields[1]", "fields[2]" }) |field| {
                var buf: [128]u8 = undefined;
                _ = try engine.evalJs(try std.fmt.bufPrint(&buf, "log = []; {s}.value = ''; {s}.setRangeText('foo')", .{ field, field }));
                _ = try engine.tickTimers(50);
                try expectJs(engine, "log.join()", "");
            }
        }
    }.check);
}
