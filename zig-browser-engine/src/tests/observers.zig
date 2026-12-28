//! `MutationObserver`, `TreeWalker`, `NodeIterator` and the arguments of timers.

const std = @import("std");
const engine_mod = @import("engine");
const input_support_mod = @import("input_support.zig");
const recorded_mod = @import("recorded.zig");

const BrowserEngine = engine_mod.BrowserEngine;
const testing = std.testing;
const expectJs = input_support_mod.expectJs;
const open = recorded_mod.open;

const page =
    \\<!doctype html><html><head></head><body><main id=main><p id=p class=x>one<b id=b>two</b><!--c--></p><ul id=u><li>1</li><li>2</li></ul></main>
    \\<script>
    \\  var el = id => document.getElementById(id), log = [];
    \\  var called = n => n === null ? 'null' : n.id || (n.nodeType === 1 ? n.localName : n.nodeName + ':' + n.nodeValue);
    \\  var names = list => Array.from(list, called).join('+');
    \\  var line = r => [r.type, called(r.target), names(r.addedNodes), names(r.removedNodes), called(r.previousSibling), called(r.nextSibling), r.attributeName, r.attributeNamespace, r.oldValue].join(',');
    \\  var lines = list => list.map(line).join(' ');
    \\  var threw = f => { try { return f() } catch (e) { return e.name + ': ' + e.message } };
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

test "records say what changed, in one call per observer after the script" {
    try onBoth(struct {
        fn check(engine: *BrowserEngine) !void {
            _ = try engine.evalJs(
                \\var first = new MutationObserver(function (list, own) { log.push('first ' + (this === own && own === first) + ' ' + lines(list)) });
                \\var second = new MutationObserver(list => log.push('second ' + list.length));
                \\second.observe(document, { childList: true, subtree: true });
                \\first.observe(el('p'), { attributes: true, attributeOldValue: true, childList: true, characterData: true, characterDataOldValue: true, subtree: true });
                \\el('p').className = 'y'; el('p').setAttribute('title', 't'); el('p').firstChild.data = 'uno';
                \\el('p').append(document.createElement('i')); el('b').remove(); el('p').querySelector('i').textContent = 'z';
                \\log.push('end')
            );
            try expectJs(engine, "log.join('|')", "end|first true attributes,p,,,null,null,class,,x attributes,p,,,null,null,title,, " ++
                "characterData,#text:uno,,,null,null,,,one childList,p,i,,#comment:c,null,,, childList,p,,b,#text:uno,#comment:c,,, childList,i,#text:z,,null,null,,,|second 3");
            try expectJs(engine, "log = []; el('main').setAttribute('title', 'x'); first.disconnect(); el('p').setAttribute('title', 'q'); first.takeRecords().length", "0");
            try expectJs(engine, "log.length", "0");
        }
    }.check);
}

test "a change in a callback is delivered next, and one that throws stops nobody" {
    try onBoth(struct {
        fn check(engine: *BrowserEngine) !void {
            _ = try engine.evalJs(
                \\addEventListener('error', e => { log.push('error ' + e.message.includes('oops')); e.preventDefault() });
                \\new MutationObserver(() => { throw new Error('oops') }).observe(el('u'), { attributes: true });
                \\new MutationObserver((list, own) => { log.push(lines(list)); if (log.length < 4) el('u').setAttribute('title', log.length); else own.disconnect() }).observe(el('u'), { attributes: true, attributeOldValue: true });
                \\Promise.resolve().then(() => log.push('before')); el('u').setAttribute('title', 'a'); Promise.resolve().then(() => log.push('after'))
            );
            try expectJs(engine, "log.join('|')", "before|error true|attributes,u,,,null,null,title,,|after|error true|attributes,u,,,null,null,title,,a");
        }
    }.check);
}

test "records and their nodes are objects of their own that stay the same" {
    try onBoth(struct {
        fn check(engine: *BrowserEngine) !void {
            _ = try engine.evalJs("var o = new MutationObserver(() => {}); o.observe(el('u'), { childList: true, attributeFilter: ['title'] }); var li = el('u').firstChild; li.mark = 7; li.remove(); li = null; el('u').setAttribute('title', 't'); el('u').setAttribute('lang', 'l'); var got = o.takeRecords()");
            try expectJs(engine, "[got.length, got[0] instanceof MutationRecord, String(got[0]), got[0].removedNodes instanceof NodeList, got[0].removedNodes === got[0].removedNodes, got[0].removedNodes[0].mark, got[0].addedNodes.length, got[1].attributeName, got[1].oldValue].join()", "2,true,[object MutationRecord],true,true,7,0,title,");
            // Without a name to look at them by, what was removed keeps what script put on it until then.
            _ = try engine.evalJs("var seen; new MutationObserver(l => seen = l[0].removedNodes[0].mark).observe(el('u'), { childList: true }); el('u').firstChild.mark = 8; el('u').firstChild.remove(); [1, 2, 3].map(x => ({ x }))");
            try expectJs(engine, "seen", "8");
        }
    }.check);
}

test "an observer nobody has a name for stays as long as its target and goes with it" {
    var engine = try open(.{ .js = .{ .heap = .{ .stress = true } } }, page);
    defer engine.deinit();
    _ = try engine.evalJs("(() => { new MutationObserver(l => log.push(l.length)).observe(el('u'), { attributes: true }); for (let i = 0; i < 20; i++) new MutationObserver(() => {}).observe(document.createElement('i'), { attributes: true }) })()");
    _ = try engine.evalJs("[1].map(x => ({ x })); el('u').setAttribute('title', 1)");
    try expectJs(&engine, "log.join()", "1");
    try testing.expectEqual(1, engine.state.bridge.shared.mutations.entries.items.items.len);
    _ = try engine.evalJs("el('u').remove(); [1].map(x => ({ x }))");
    _ = try engine.evalJs("[1].map(x => ({ x }))");
    try testing.expectEqual(0, engine.state.bridge.shared.mutations.entries.items.items.len);
    try testing.expectEqual(0, engine.state.dom.nodes.observers.items.len);
}

test "what observe refuses" {
    var engine = try open(.{}, page);
    defer engine.deinit();
    const start = "Failed to execute 'observe' on 'MutationObserver': ";
    const Case = struct { []const u8, []const u8 };
    for ([_]Case{
        .{ "o.observe()", "TypeError: " ++ start ++ "1 argument required, but only 0 present." },
        .{ "o.observe({}, { childList: true })", "TypeError: " ++ start ++ "parameter 1 is not of type 'Node'." },
        .{ "o.observe(el('p'))", "TypeError: " ++ start ++ "The options object must set at least one of 'attributes', 'characterData', or 'childList' to true." },
        .{ "o.observe(el('p'), { attributes: false, attributeOldValue: true, childList: true })", "TypeError: " ++ start ++ "The options object may only set 'attributeOldValue' to true when 'attributes' is true or not present." },
        .{ "o.observe(el('p'), { attributes: false, attributeFilter: ['a'], childList: true })", "TypeError: " ++ start ++ "The options object may only set 'attributeFilter' when 'attributes' is true or not present." },
        .{ "o.observe(el('p'), { characterData: false, characterDataOldValue: true, childList: true })", "TypeError: " ++ start ++ "The options object may only set 'characterDataOldValue' to true when 'characterData' is true or not present." },
        .{ "o.observe(el('p'), { attributeOldValue: false }) + ''", "undefined" },
        .{ "MutationObserver(() => {})", "TypeError: Failed to construct 'MutationObserver': Please use the 'new' operator, this DOM object constructor cannot be called as a function." },
        .{ "new MutationObserver", "TypeError: Failed to construct 'MutationObserver': 1 argument required, but only 0 present." },
        .{ "new MutationObserver({})", "TypeError: Failed to construct 'MutationObserver': parameter 1 is not of type 'Function'." },
        .{ "new MutationRecord", "TypeError: Failed to construct 'MutationRecord': Illegal constructor" },
        .{ "MutationObserver.prototype.observe.call({}, el('p'), { childList: true })", "TypeError: Illegal invocation" },
    }) |case| {
        const code = try std.fmt.allocPrint(testing.allocator, "var o = new MutationObserver(() => {{}}); threw(() => {s})", .{case[0]});
        defer testing.allocator.free(code);
        try expectJs(&engine, code, case[1]);
    }
}

test "a script that queues too many records is told" {
    var engine = try open(.{ .dom = .{ .max_mutation_records_per_observer = 3 } }, page);
    defer engine.deinit();
    _ = try engine.evalJs("var o = new MutationObserver(l => log.push(l.length)); o.observe(el('p'), { attributes: true })");
    try expectJs(&engine, "threw(() => { for (var i = 0; i < 5; i++) { log.push(i); el('p').setAttribute('title', i) } }).includes('MutationLimitExceeded')", "true");
    try expectJs(&engine, "o.takeRecords().length + ' ' + log.join()", "0 0,1,2,3,3");
    _ = try engine.evalJs("el('p').setAttribute('title', 'later')");
    try expectJs(&engine, "log.pop()", "1");
}

test "walkers go through the tree as their filter says" {
    try onBoth(struct {
        fn check(engine: *BrowserEngine) !void {
            _ = try engine.evalJs(
                \\var all = (w, step) => { var out = [], n; while (n = w[step]()) out.push(called(n)); return out.join() };
                \\var w = document.createTreeWalker(el('main'), NodeFilter.SHOW_ELEMENT, { acceptNode(n) { return n.id === 'p' ? NodeFilter.FILTER_SKIP : n.id === 'u' ? NodeFilter.FILTER_REJECT : 1 } });
            );
            try expectJs(engine, "all(w, 'nextNode') + '|' + called(w.currentNode) + '|' + called(w.parentNode()) + '|' + w.parentNode() + '|' + called(w.firstChild()) + '|' + w.nextSibling()", "b|b|main|null|b|null");
            try expectJs(engine, "all(document.createTreeWalker(el('main')), 'nextNode')", "p,#text:one,b,#text:two,#comment:c,u,li,#text:1,li,#text:2");
            try expectJs(engine, "var t = document.createTreeWalker(el('main'), 4, n => n.data > '1' && 65537); t.currentNode = el('u'); [all(t, 'nextNode'), all(t, 'previousNode'), String(t), t.whatToShow, called(t.root), typeof t.filter, document.createTreeWalker(document, 0xffffffff, null).whatToShow].join('|')", "#text:2|#text:two,#text:one|[object TreeWalker]|4|main|function|4294967295");
            try expectJs(engine, "threw(() => t.currentNode = null)", "TypeError: Failed to set the 'currentNode' property on 'TreeWalker': Failed to convert value to 'Node'.");
        }
    }.check);
}

test "iterators follow the document, and their filter may do anything" {
    try onBoth(struct {
        fn check(engine: *BrowserEngine) !void {
            try expectJs(engine, "var i = document.createNodeIterator(el('main'), 1); i.nextNode(); i.nextNode(); i.nextNode(); el('p').remove(); [called(i.referenceNode), i.pointerBeforeReferenceNode, called(i.nextNode()), called(i.previousNode()), i.detach(), called(i.previousNode()), i.previousNode(), String(i), i.filter].join()", "main,false,u,u,,main,,[object NodeIterator],");
            // The filter takes nodes out, starts the same walk again and throws.
            try expectJs(engine,
                \\var again, j = document.createNodeIterator(el('main'), 1, n => { again ??= threw(() => j.nextNode()); if (n.id === 'u') { n.remove(); throw new Error('no') } return 1 });
                \\[called(j.nextNode()), threw(() => j.nextNode()), called(j.referenceNode), j.nextNode(), again].join('|')
            , "main|Error: no|main||InvalidStateError: Failed to execute 'nextNode' on 'NodeIterator': The filter is already running.");
            try expectJs(engine, "[threw(() => document.createNodeIterator(null)), threw(() => document.createTreeWalker(document, 1, 5)), threw(() => document.createTreeWalker(document, 1, {}).nextNode())].join('|')", "TypeError: Failed to execute 'createNodeIterator' on 'Document': parameter 1 is not of type 'Node'.|TypeError: Failed to execute 'createTreeWalker' on 'Document': parameter 3 is not of type 'NodeFilter'.|" ++
                "TypeError: Failed to execute 'nextNode' on 'TreeWalker': The provided callback interface 'NodeFilter' has no function 'acceptNode'.");
        }
    }.check);
}

test "iterators that script forgot go, and those it has go on" {
    var engine = try open(.{}, page);
    defer engine.deinit();
    _ = try engine.evalJs("var kept = document.createNodeIterator(el('main'), 1); kept.nextNode(); kept.nextNode(); for (let i = 0; i < 20000; i++) document.createNodeIterator(document); el('p').remove()");
    try testing.expect(engine.state.dom.nodes.iterators.items.len < 2000);
    try expectJs(&engine, "called(kept.nextNode())", "u");
}

test "timers give their callback what follows the delay" {
    try onBoth(struct {
        fn check(engine: *BrowserEngine) !void {
            _ = try engine.evalJs("var f = (...args) => log.push(args.length + ':' + args.map(a => a?.x ?? a).join()); setTimeout(f, 1, { x: 'object' }, 2); setTimeout(f, 2); var n = 0, t = setInterval((a, b) => { a.count = (a.count || 0) + 1; f(a.count, b); if (a.count === 2) clearInterval(t) }, 5, {}, 'b')");
            _ = try engine.tickTimers(30);
            try expectJs(engine, "log.join('|')", "2:object,2|0:|2:1,b|2:2,b");
        }
    }.check);
}

test "a list of tokens that is written again queues a record" {
    var engine = try open(.{}, page);
    defer engine.deinit();
    // As in Chrome: also when nothing changes, but not when the method had nothing to do.
    _ = try engine.evalJs(
        \\var nodes = [document.createElement('p'), document.createElementNS('http://www.w3.org/2000/svg', 'g'), document.createElementNS('http://example.org/', 'x')];
        \\var count = (n, f) => { var o = new MutationObserver(() => {}); o.observe(n, { attributes: true, attributeOldValue: true }); var res = f(n.classList); return res + ':' + o.takeRecords().map(r => r.attributeName + '=' + r.oldValue).join() };
        \\for (var n of nodes) {
        \\  n.setAttribute('class', 'a b');
        \\  log.push([l => l.replace('a', 'a'), l => l.replace('c', 'c'), l => l.add('a'), l => l.remove('c'), l => l.toggle('a', true), l => l.toggle('c', false), l => l.replace('a', 'c')].map(f => count(n, f)).join(' '));
        \\  n.removeAttribute('class'); log.push(count(n, l => l.remove('c')));
        \\}
    );
    const once = "true:class=a b false: undefined:class=a b undefined:class=a b true: false: true:class=a b|undefined:";
    try expectJs(&engine, "log.join('|')", once ++ "|" ++ once ++ "|" ++ once);
}
