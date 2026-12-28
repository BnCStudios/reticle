//! `ResizeObserver`, `IntersectionObserver` and `visualViewport` in a viewport of 320 by 240.

const std = @import("std");
const engine_mod = @import("engine");
const input_support_mod = @import("input_support.zig");
const recorded_mod = @import("recorded.zig");

const BrowserEngine = engine_mod.BrowserEngine;
const testing = std.testing;
const expectJs = input_support_mod.expectJs;
const open = recorded_mod.open;

const page =
    \\<!doctype html><html><head><style>
    \\  body { margin: 0 } div { box-sizing: content-box }
    \\  #a { width: 100px; height: 50px; padding: 5px 10px; border: 1px solid }
    \\  #gap { height: 400px } #b { width: 100px; height: 100px }
    \\  #scroller { width: 200px; height: 100px; overflow: auto } #inner { height: 300px } #deep { height: 20px; width: 40px }
    \\</style></head><body><div id=a>x<span id=s>y</span></div><div id=gap></div><div id=b></div><div id=scroller><div id=inner></div><div id=deep></div></div>
    \\<script>
    \\  var el = id => document.getElementById(id), log = [];
    \\  var box = r => [r.x, r.y, r.width, r.height].join();
    \\  var sizes = list => list.map(e => e.target.id + ' ' + box(e.contentRect) + ' ' + [e.borderBoxSize, e.contentBoxSize, e.devicePixelContentBoxSize].map(s => s.length + ':' + s[0].inlineSize + 'x' + s[0].blockSize).join(' ')).join(' ');
    \\  var views = list => list.map(e => [e.target.id, e.isIntersecting, e.intersectionRatio, box(e.boundingClientRect), box(e.intersectionRect), box(e.rootBounds)].join(' ')).join(' ');
    \\  var threw = f => { try { return f() } catch (e) { return e.name + ': ' + e.message } };
    \\</script></body></html>
;

fn onBoth(comptime check: fn (*BrowserEngine) anyerror!void) !void {
    for ([_]bool{ false, true }) |stress| {
        errdefer std.debug.print("stress {}\n", .{stress});
        var engine = try open(.{ .js = .{ .heap = .{ .stress = stress } } }, page);
        defer engine.deinit();
        try check(&engine);
    }
}

fn frame(engine: *BrowserEngine) !void {
    _ = try engine.stepAnimationFrame();
}

test "a resize observer hears of new sizes once per frame, in all its boxes" {
    try onBoth(struct {
        fn check(engine: *BrowserEngine) !void {
            _ = try engine.evalJs("var o = new ResizeObserver(function (list, own) { log.push((this === own && own === o) + ' ' + sizes(list)) }); o.observe(el('a')); o.observe(el('s')); o.observe(document.createElement('p'))");
            try testing.expectEqual(0, engine.nextDueMs());
            try expectJs(engine, "log.length", "0");
            try frame(engine);
            try expectJs(engine, "log.pop()", "true a 10,5,100,50 1:122x62 1:100x50 1:100x50");
            try testing.expectEqual(null, engine.nextDueMs());
            _ = try engine.evalJs("el('a').style.color = 'red'");
            try frame(engine);
            try expectJs(engine, "log.length", "0");
            _ = try engine.evalJs("el('a').style.width = '30.5px'; el('a').style.width = '40.5px'");
            try frame(engine);
            try expectJs(engine, "log.pop()", "true a 10,5,40.5,50 1:62.5x62 1:40.5x50 1:41x50");
            _ = try engine.evalJs("el('a').style.display = 'none'");
            try frame(engine);
            try expectJs(engine, "log.pop()", "true a 0,0,0,0 1:0x0 1:0x0 1:0x0");
            _ = try engine.evalJs("o.unobserve(el('a')); el('a').style.display = 'block'");
            try frame(engine);
            try expectJs(engine, "log.length", "0");
        }
    }.check);
}

test "only the box that is watched counts" {
    var engine = try open(.{}, page);
    defer engine.deinit();
    _ = try engine.evalJs("new ResizeObserver(() => log.push('content')).observe(el('a')); new ResizeObserver(() => log.push('border')).observe(el('a'), { box: 'border-box' })");
    try frame(&engine);
    _ = try engine.evalJs("el('a').style.padding = 0");
    try frame(&engine);
    try expectJs(&engine, "log.join()", "content,border,border");
}

test "a callback that changes sizes is told of deeper elements at once and of others in the next frame" {
    try onBoth(struct {
        fn check(engine: *BrowserEngine) !void {
            _ = try engine.evalJs(
                \\addEventListener('error', e => { log.push(e.message + ' ' + e.error); e.preventDefault() });
                \\var n = 0, o = new ResizeObserver(list => { log.push(list.map(e => e.target.id).join('+')); if (n++ === 0) { el('inner').style.height = '10px'; el('scroller').style.height = '150px' } });
                \\o.observe(el('scroller')); o.observe(el('inner'))
            );
            try frame(engine);
            try expectJs(engine, "log.join('|')", "scroller+inner|inner|ResizeObserver loop completed with undelivered notifications. null");
            try frame(engine);
            try expectJs(engine, "log.length + log[3]", "4scroller");
            try frame(engine);
            try expectJs(engine, "log.length", "4");
        }
    }.check);
}

test "an intersection observer hears of what comes into view and leaves it" {
    try onBoth(struct {
        fn check(engine: *BrowserEngine) !void {
            _ = try engine.evalJs("var o = new IntersectionObserver(function (list, own) { log.push((this === own && own === o) + ' ' + views(list)) }, { threshold: [1, 0.5] }); o.observe(el('b')); o.observe(el('b'))");
            try frame(engine);
            try expectJs(engine, "log.pop()", "true b false 0 0,462,100,100 0,0,0,0 0,0,320,240");
            for ([_]struct { []const u8, []const u8 }{
                // Less than half of it is not yet in view, as in Chrome.
                .{ "232", "" },
                .{ "272", "true b true 0.5 0,190,100,100 0,190,100,50 0,0,320,240" },
                .{ "282", "" },
                .{ "322", "true b true 1 0,140,100,100 0,140,100,100 0,0,320,240" },
                .{ "0", "true b false 0 0,462,100,100 0,0,0,0 0,0,320,240" },
            }) |case| {
                const code = try std.fmt.allocPrint(testing.allocator, "scrollTo(0, {s})", .{case[0]});
                defer testing.allocator.free(code);
                _ = try engine.evalJs(code);
                try frame(engine);
                try expectJs(engine, "log.pop() || ''", case[1]);
            }
            _ = try engine.evalJs("o.disconnect(); scrollTo(0, 400)");
            try frame(engine);
            try expectJs(engine, "log.length", "0");
        }
    }.check);
}

test "boxes that clip and margins of the root count" {
    var engine = try open(.{}, page);
    defer engine.deinit();
    _ = try engine.evalJs(
        \\var make = (name, options) => { let o = new IntersectionObserver(l => log.push(name + ' ' + views(l)), options); o.observe(el('deep')); return o };
        \\scrollTo(0, 422); make('page', {}); make('root', { root: el('scroller'), rootMargin: '0px 10% 250px' }); make('other', { root: el('gap') })
    );
    try frame(&engine);
    // The document ends 100 below the scroller's top, so that it is at 140.
    try expectJs(&engine, "log.join('|')", "page deep false 0 0,440,40,20 0,0,0,0 0,0,320,240|root deep true 1 0,440,40,20 0,440,40,20 -20,140,240,350|other deep false 0 0,440,40,20 0,0,0,0 0,-360,320,400");
    _ = try engine.evalJs("log = []; el('scroller').scrollTop = 230");
    try frame(&engine);
    try expectJs(&engine, "log.join('|')", "page deep true 1 0,220,40,20 0,220,40,20 0,0,320,240");
    // Below the scroller, which cuts it off there and then in the middle, with room for it in the viewport.
    _ = try engine.evalJs("log = []; document.body.style.paddingBottom = '200px'; el('scroller').scrollTop = 190; scrollTo(0, 522)");
    try frame(&engine);
    try expectJs(&engine, "log.join('|')", "page deep false 0 0,150,40,20 0,0,0,0 0,0,320,240");
    _ = try engine.evalJs("log = []; el('scroller').scrollTop = 210");
    try frame(&engine);
    try expectJs(&engine, "log.join('|')", "page deep true 0.5 0,130,40,20 0,130,40,10 0,0,320,240");
}

test "records can be taken, and an element of no size is in view when it touches" {
    var engine = try open(.{}, page);
    defer engine.deinit();
    _ = try engine.evalJs(
        \\var second, first = new IntersectionObserver(() => log.push('first ' + second.takeRecords().length)); second = new IntersectionObserver(() => log.push('second'));
        \\var line = document.createElement('div'); document.body.prepend(line); new IntersectionObserver(l => log.push([l[0].isIntersecting, l[0].intersectionRatio, l[0].time > 0])).observe(line);
        \\first.observe(el('a')); second.observe(el('a'))
    );
    try frame(&engine);
    try expectJs(&engine, "log.join('|')", "first 1|true,1,true");
}

test "an observer nobody has a name for stays as long as it watches something" {
    var engine = try open(.{ .js = .{ .heap = .{ .stress = true } } }, page);
    defer engine.deinit();
    _ = try engine.evalJs("(() => { new IntersectionObserver(() => log.push('view')).observe(el('a')); new ResizeObserver(() => log.push('size')).observe(el('a')); for (let i = 0; i < 9; i++) new ResizeObserver(() => {}).observe(document.createElement('i')) })()");
    _ = try engine.evalJs("[1].map(x => ({ x }))");
    try frame(&engine);
    try expectJs(&engine, "log.join()", "size,view");
    try testing.expectEqual(2, engine.state.bridge.shared.views.entries.items.items.len);
    _ = try engine.evalJs("el('a').remove(); [1].map(x => ({ x }))");
    _ = try engine.evalJs("[1].map(x => ({ x }))");
    try testing.expectEqual(0, engine.state.bridge.shared.views.entries.items.items.len);
}

test "what the observers say of themselves and refuse" {
    var engine = try open(.{}, page);
    defer engine.deinit();
    const start = "Failed to construct 'IntersectionObserver': ";
    for ([_]struct { []const u8, []const u8 }{
        .{ "var o = new IntersectionObserver(() => {}, { rootMargin: '5px 10%', threshold: [1, 0.25] }); [o.root, o.rootMargin, o.thresholds.join(), Object.isFrozen(o.thresholds), String(o), IntersectionObserver.length].join('|')", "|5px 10% 5px 10%|0.25,1|true|[object IntersectionObserver]|1" },
        .{ "var o = new IntersectionObserver(() => {}, { root: document, threshold: 0.5 }); [o.root === document, o.rootMargin, o.thresholds.join()].join('|')", "true|0px 0px 0px 0px|0.5" },
        .{ "new IntersectionObserver(() => {}, { rootMargin: '1em' })", "SyntaxError: " ++ start ++ "rootMargin must be specified in pixels or percent." },
        .{ "new IntersectionObserver(() => {}, { rootMargin: '1px 1px 1px 1px 1px' })", "SyntaxError: " ++ start ++ "Extra text found at the end of rootMargin." },
        .{ "new IntersectionObserver(() => {}, { threshold: 1.1 })", "RangeError: " ++ start ++ "Threshold values must be numbers between 0 and 1" },
        .{ "new IntersectionObserver(() => {}, { root: {} })", "TypeError: " ++ start ++ "Failed to read the 'root' property from 'IntersectionObserverInit': The provided value is not of type '(Document or Element)'." },
        .{ "new IntersectionObserver", "TypeError: " ++ start ++ "1 argument required, but only 0 present." },
        .{ "new IntersectionObserver(() => {}).observe(document)", "TypeError: Failed to execute 'observe' on 'IntersectionObserver': parameter 1 is not of type 'Element'." },
        .{ "new ResizeObserver(() => {}).observe(el('a'), { box: 'x' })", "TypeError: Failed to execute 'observe' on 'ResizeObserver': Failed to read the 'box' property from 'ResizeObserverOptions': The provided value 'x' is not a valid enum value of type ResizeObserverBoxOptions." },
    }) |case| {
        const code = try std.fmt.allocPrint(testing.allocator, "threw(() => {{ return eval({f}) }})", .{std.json.fmt(case[0], .{})});
        defer testing.allocator.free(code);
        engine.state.js.setCodePolicy(.always);
        try expectJs(&engine, code, case[1]);
    }
}

test "the visual viewport is that of the page" {
    try onBoth(struct {
        fn check(engine: *BrowserEngine) !void {
            _ = try engine.evalJs("var v = visualViewport; v.onresize = function (e) { log.push('own ' + (this === v && e.target === v) + v.width) }; v.addEventListener('resize', e => log.push(e.type + e.isTrusted + v.height)); addEventListener('resize', () => log.push('window')); scrollTo(0, 30)");
            try expectJs(engine, "[v === visualViewport, String(v), v instanceof EventTarget, v.width, v.height, v.scale, v.offsetLeft, v.offsetTop, v.pageLeft, v.pageTop, v.onscroll].join()", "true,[object VisualViewport],true,320,240,1,0,0,0,30,");
            try engine.setViewport(400, 200);
            try expectJs(engine, "log.join('|')", "window|own true400|resizetrue200");
            _ = try engine.evalJs("log = []; v.onresize = null");
            try engine.setViewport(300, 200);
            try expectJs(engine, "log.join('|')", "window|resizetrue200");
        }
    }.check);
}

test "a callback without end spends the budget of its frame, and the page goes on" {
    var engine = try open(.{ .js = .{ .max_instructions = 200_000 } }, page);
    defer engine.deinit();
    _ = try engine.evalJs("new ResizeObserver(() => { for (;;) ; }).observe(el('a')); new IntersectionObserver(() => log.push('view')).observe(el('a'))");
    try frame(&engine);
    try expectJs(&engine, "log.join()", "view");
    try testing.expectEqual(null, engine.nextDueMs());
}

test "observers of a page that is left hear nothing more" {
    var engine = try open(.{}, page);
    defer engine.deinit();
    _ = try engine.evalJs("new ResizeObserver(() => { throw 1 }).observe(el('a')); new MutationObserver(() => { throw 1 }).observe(document, { childList: true, subtree: true }); document.createNodeIterator(document)");
    try engine.navigateHtml("https://form.example/next", page);
    try testing.expectEqual(null, engine.nextDueMs());
    _ = try engine.evalJs("el('a').remove(); new IntersectionObserver(l => log.push(l.length)).observe(el('b'))");
    try frame(&engine);
    try expectJs(&engine, "log.join()", "1");
}

fn checkVisible(engine: *BrowserEngine) !void {
    try expectJs(engine,
        \\document.body.innerHTML = `<p id=p>x</p><div id=none style="display:none"><b id=in>x</b></div>
        \\  <div id=con style="display:contents"><b id=shown>x</b></div><div id=hid style="visibility:hidden"><b id=back style="visibility:visible">x</b></div>
        \\  <div id=clear style="opacity:0"><b id=under>x</b></div><details id=det><summary id=sum>s</summary><b id=closed>x</b><summary id=two>t</summary></details>
        \\  <canvas><b id=fall>x</b></canvas><select><option id=opt>o</select><div id=host><b id=slotted slot=s>x</b><b id=lost>x</b></div>`;
        \\var tree = el('host').attachShadow({ mode: 'closed' }); tree.innerHTML = '<i><slot name=s></slot></i><u style="display:none"><q></q></u>';
        \\var seen = o => ['p','none','in','con','shown','hid','back','clear','under','sum','closed','two','fall','opt','slotted','lost'].filter(i => el(i).checkVisibility(o)).join();
        \\seen()
    , "p,shown,hid,back,clear,under,sum,opt,slotted");
    try expectJs(engine, "seen({ visibilityProperty: true })", "p,shown,back,clear,under,sum,opt,slotted");
    try expectJs(engine, "seen({ checkVisibilityCSS: 1, checkOpacity: 1 })", "p,shown,back,sum,opt,slotted");
    try expectJs(engine, "seen({ opacityProperty: true })", "p,shown,hid,back,sum,opt,slotted");
    try expectJs(engine, "[tree.querySelector('i'), tree.querySelector('q'), document.createElement('p'), document.documentElement].map(e => e.checkVisibility()).join()", "true,false,false,true");
    try expectJs(engine, "el('sum').remove(); '' + el('two').checkVisibility() + el('det').toggleAttribute('open') + el('closed').checkVisibility()", "truetruetrue");
    try expectJs(engine, "threw(() => el('p').checkVisibility(1)) + threw(() => el('p').checkVisibility({ get opacityProperty() { el('p').remove() } }))", "TypeError: Failed to execute 'checkVisibility' on 'Element': The provided value is not of type 'CheckVisibilityOptions'.false");
}

test "checkVisibility says whether an element is rendered" {
    try onBoth(checkVisible);
}
