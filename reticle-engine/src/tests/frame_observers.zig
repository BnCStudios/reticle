//! Observers of a page and of its frames, in a viewport of 320 by 240.

const std = @import("std");
const engine_mod = @import("engine");
const input_support_mod = @import("input_support.zig");
const recorded_mod = @import("recorded.zig");

const BrowserEngine = engine_mod.BrowserEngine;
const testing = std.testing;
const expectJs = input_support_mod.expectJs;

/// `w` and `d` are those of a frame whose content begins at 10, 60 and is 200 by 100.
const page =
    \\<!doctype html><html><head><style>
    \\  body { margin: 0 } #gap { height: 58px } #after { height: 900px } iframe { display: block; margin-left: 8px; width: 200px; height: 100px }
    \\</style></head><body><div id=gap></div><iframe id=f width=200 height=100></iframe><div id=after></div>
    \\<script>
    \\  var f = document.getElementById('f'), w = f.contentWindow, d = w.document, log = [];
    \\  var box = r => r && [r.x, r.y, r.width, r.height].join();
    \\  var realm = (x, name) => x instanceof window[name] ? 'page' : x instanceof w[name] ? 'frame' : 'none';
    \\  var view = list => list.map(e => [realm(e, 'IntersectionObserverEntry'), realm(e.rootBounds, 'DOMRectReadOnly'), e.isIntersecting, box(e.boundingClientRect), box(e.intersectionRect), box(e.rootBounds)].join(' ')).join(' ');
    \\  d.body.innerHTML = '<style>body { margin: 0 } #t { width: 50px; height: 40px } #far { height: 500px }</style><div id=t></div><div id=far></div>';
    \\  var t = d.getElementById('t');
    \\</script></body></html>
;

fn onBoth(comptime check: fn (*BrowserEngine) anyerror!void) !void {
    for ([_]bool{ false, true }) |stress| {
        errdefer std.debug.print("stress {}\n", .{stress});
        var engine = try recorded_mod.open(.{ .js = .{ .heap = .{ .stress = stress } } }, page);
        defer engine.deinit();
        try check(&engine);
    }
}

fn frame(engine: *BrowserEngine) !void {
    _ = try engine.stepAnimationFrame();
}

test "mutation observers hear of the nodes of other windows, with objects of their own" {
    try onBoth(struct {
        fn check(engine: *BrowserEngine) !void {
            _ = try engine.evalJs(
                \\var tell = who => function (list, own) {
                \\  log.push([who, this === own, realm(own, 'MutationObserver'), realm(list, 'Array'), realm(list[0], 'MutationRecord'), realm(list[0].addedNodes, 'NodeList'), list[0].target === d.body, list.length].join(' '));
                \\};
                \\new MutationObserver(tell('a')).observe(d.body, { childList: true });
                \\new w.MutationObserver(tell('b')).observe(d.body, { childList: true });
                \\new w.MutationObserver(tell('c')).observe(document.body, { childList: true });
                \\var kept = new w.MutationObserver(() => {}); kept.observe(d.body, { childList: true });
                \\d.body.append(d.createElement('p')); document.body.append('x');
                \\log.push(realm(kept.takeRecords(), 'Array'));
            );
            try expectJs(engine, "log.join('; ')", "frame; a true page page page page true 1; b true frame frame frame frame true 1; c true frame frame frame frame false 1");
            _ = try engine.evalJs("log = []; d.body.lastChild.remove()");
            try expectJs(engine, "log.length", "2");
        }
    }.check);
}

test "the viewport of the page is the root for what a frame shows" {
    try onBoth(struct {
        fn check(engine: *BrowserEngine) !void {
            _ = try engine.evalJs("new IntersectionObserver(l => log.push('a ' + view(l))).observe(t); new w.IntersectionObserver(l => log.push('b ' + view(l))).observe(t)");
            try frame(engine);
            try expectJs(engine, "log.join('; ')", "a page page true 0,0,50,40 0,0,50,40 0,0,320,240; b frame frame true 0,0,50,40 0,0,50,40 0,0,320,240");
            try testing.expectEqual(null, engine.nextDueMs());
            // The first 30 pixels of what the frame shows are above the viewport.
            _ = try engine.evalJs("log = []; new IntersectionObserver(l => log.push(view(l)), { threshold: [0, 0.5] }).observe(t); scrollTo(0, 90)");
            try frame(engine);
            try expectJs(engine, "log.join('; ')", "page page true 0,0,50,40 0,30,50,10 0,0,320,240");
            _ = try engine.evalJs("log = []; scrollTo(0, 200)");
            try frame(engine);
            try expectJs(engine, "log.length + ' ' + log[0]", "3 a page page false 0,0,50,40 0,0,0,0 0,0,320,240");
            _ = try engine.evalJs("log = []; scrollTo(0, 0)");
            try frame(engine);
            try expectJs(engine, "log.length", "3");
            // Out of sight in the frame, though not outside the viewport of the page.
            _ = try engine.evalJs("log = []; w.scrollTo(0, 45)");
            try frame(engine);
            try expectJs(engine, "log.length + ' ' + log[0]", "3 a page page false 0,-45,50,40 0,0,0,0 0,0,320,240");
        }
    }.check);
}

test "a frame that nothing shows has nothing in view" {
    var engine = try recorded_mod.open(.{}, page);
    defer engine.deinit();
    _ = try engine.evalJs("new IntersectionObserver(l => log.push(l[0].isIntersecting)).observe(t)");
    try frame(&engine);
    _ = try engine.evalJs("f.style.display = 'none'");
    try frame(&engine);
    _ = try engine.evalJs("f.style.display = 'block'");
    try frame(&engine);
    try expectJs(&engine, "log.join()", "true,false,true");
}

test "a root that is named holds only what is in its document" {
    var engine = try recorded_mod.open(.{}, page);
    defer engine.deinit();
    _ = try engine.evalJs(
        \\var see = (root, target) => new IntersectionObserver(l => log.push(l[0].isIntersecting + ' ' + box(l[0].rootBounds)), { root, rootMargin: '10px' }).observe(target);
        \\see(d, t); see(document, t); see(document.body, t); see(d.body, t); see(d, f);
    );
    try frame(&engine);
    try expectJs(&engine, "log.join('; ')", "true -10,-10,220,120; false -10,-10,340,260; false -10,-10,340,1082; true -10,-10,220,560; false -10,-10,220,120");
}

test "resize observers measure in the window of the element" {
    try onBoth(struct {
        fn check(engine: *BrowserEngine) !void {
            _ = try engine.evalJs(
                \\var size = who => list => log.push(who + ' ' + list.map(e => [realm(e, 'ResizeObserverEntry'), realm(e.contentBoxSize, 'Array'), e.target.id, box(e.contentRect)].join(' ')).join(' '));
                \\var o = new ResizeObserver(size('a')); o.observe(t); o.observe(document.getElementById('gap'));
                \\new w.ResizeObserver(size('b')).observe(t);
            );
            try frame(engine);
            try expectJs(engine, "log.join('; ')", "a page page t 0,0,50,40 page page gap 0,0,320,58; b frame frame t 0,0,50,40");
            _ = try engine.evalJs("log = []; t.style.width = '70px'");
            try frame(engine);
            try expectJs(engine, "log.join('; ')", "a page page t 0,0,70,40; b frame frame t 0,0,70,40");
            try testing.expectEqual(null, engine.nextDueMs());
        }
    }.check);
}

/// Has collections run, some of which find the closed window without a use.
fn pass(engine: *BrowserEngine) !void {
    for (0..4) |_| {
        _ = try engine.evalJs("(() => { let list = []; for (let i = 0; i < 2000; i++) list.push({ i }); })()");
        engine.state.js.inner.collect();
        try frame(engine);
    }
}

test "the observers of a window that closes hear nothing more" {
    try onBoth(struct {
        fn check(engine: *BrowserEngine) !void {
            _ = try engine.evalJs(
                \\var mine = new MutationObserver(l => log.push('page ' + l.length)); mine.observe(d.body, { childList: true });
                \\var theirs = new w.MutationObserver(() => log.push('frame')); theirs.observe(d.body, { childList: true }); theirs.observe(document.body, { childList: true });
                \\var lent = new MutationObserver(w.eval('(log => () => log.push("lent"))')(log)); lent.observe(document.body, { childList: true });
                \\var sizes = new w.ResizeObserver(() => log.push('size')); sizes.observe(t); sizes.observe(f);
                \\var views = new w.IntersectionObserver(() => log.push('view')); views.observe(t); views.observe(f);
                \\var walk = d.createNodeIterator(d.body);
                \\d.body.append('x'); document.body.append('y');
                \\f.remove();
            );
            try expectJs(engine, "log.join()", "page 1");
            try pass(engine);
            // Script can still use all of them.
            _ = try engine.evalJs(
                \\log = []; walk.nextNode(); walk.nextNode();
                \\theirs.observe(document.body, { childList: true }); sizes.observe(document.body); views.observe(document.body);
                \\d.body.append('z'); document.body.append('z');
                \\log.push(theirs.takeRecords().length, views.takeRecords().length);
                \\theirs.disconnect(); sizes.disconnect(); views.disconnect(); lent.disconnect(); sizes.unobserve(t);
            );
            try pass(engine);
            try expectJs(engine, "log.join()", "0,0,page 1");
            _ = try engine.evalJs("log = []; w = d = t = theirs = sizes = views = lent = walk = mine = null");
            try pass(engine);
            try expectJs(engine, "log.length", "0");
            try testing.expectEqual(1, engine.state.bridge.shared.bridges.items.len);
            try testing.expectEqual(0, engine.state.bridge.shared.views.entries.items.items.len);
        }
    }.check);
}

test "a callback can end the window that it is called for" {
    try onBoth(struct {
        fn check(engine: *BrowserEngine) !void {
            for ([_][]const u8{ "MutationObserver", "ResizeObserver", "IntersectionObserver" }) |name| {
                errdefer std.debug.print("{s}\n", .{name});
                var buf: [900]u8 = undefined;
                _ = try engine.evalJs(try std.fmt.bufPrint(&buf,
                    \\log = []; f = document.createElement('iframe'); document.body.prepend(f); w = f.contentWindow;
                    \\w.make = w.eval('(who => (list, own) => {{ const log = top.log; log.push(who); if (frameElement) frameElement.remove(); own.observe(list[0].target, {{ childList: true }}); log.push(typeof list[0].target) }})');
                    \\new w.{0s}(w.make('one')).observe(w.document.body, {{ childList: true }});
                    \\new w.{0s}(w.make('two')).observe(w.document.body, {{ childList: true }});
                    \\new {0s}(() => log.push('three')).observe(w.document.body, {{ childList: true }});
                    \\w.document.body.append('x'); w = f = null;
                , .{name}));
                try pass(engine);
                try expectJs(engine, "log.filter(x => x !== 'three').join() + ' ' + log.length", "one,object 3");
                // The page and the frame that it began with.
                try testing.expectEqual(2, engine.state.bridge.shared.bridges.items.len);
            }
        }
    }.check);
}
