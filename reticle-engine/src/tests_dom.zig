//! The interfaces of the document: what scripts read and change of its tree, and the errors.

const std = @import("std");
const engine_mod = @import("engine");
const input_support_mod = @import("tests/input_support.zig");
const recorded_mod = @import("tests/recorded.zig");

const BrowserEngine = engine_mod.BrowserEngine;
const testing = std.testing;
const expectJs = input_support_mod.expectJs;
const page_url = input_support_mod.page_url;

test {
    _ = @import("tests/links.zig");
    _ = @import("tests/shown_attributes.zig");
    _ = @import("tests/small_interfaces.zig");
    _ = @import("tests/native_stack.zig");
    _ = @import("tests/inner_text.zig");
    _ = @import("tests/named_globals.zig");
    _ = @import("tests/event_classes.zig");
    _ = @import("tests/clicks.zig");
    _ = @import("tests/document_writing.zig");
    _ = @import("tests/crypto.zig");
    _ = @import("tests/xml_http_request.zig");
    _ = @import("tests/request_policies.zig");
}

const recorded = @embedFile("tests/dom_api.txt");
const helpers = recorded_mod.helpers;
const open = recorded_mod.open;
const page = recorded_mod.page;
const replay = recorded_mod.replay;

test "detached changes queue records and insertion exposes landmarks to script" {
    var engine = try open(.{}, "<!doctype html><body id=old>");
    defer engine.deinit();
    try expectJs(&engine,
        \\var b = document.createElement('body'), seen = '', delivered = 0;
        \\var watch = new MutationObserver(records => delivered += records.length);
        \\watch.observe(b, {attributes:true, childList:true});
        \\b.id = 'new';
        \\var s = document.createElement('script');
        \\s.textContent = 'seen = document.body.id';
        \\b.appendChild(s);
        \\var before = seen + document.body.id;
        \\document.documentElement.replaceChild(b, document.body);
        \\[before, seen, delivered, watch.takeRecords().map(r => r.type)].join('|')
    , "old|new|0|attributes,childList");
    try expectJs(&engine, "b.appendChild(document.createTextNode('x')); delivered", "0");
    try expectJs(&engine, "delivered", "1");
}

test "live children follow detached inserts moves and removal immediately" {
    var engine = try open(.{}, "<!doctype html><body>");
    defer engine.deinit();
    try expectJs(&engine,
        \\var box = document.createElement('div'), live = box.children;
        \\var a = document.createElement('p'), b = document.createElement('p');
        \\var sizes = [live.length];
        \\box.appendChild(a); sizes.push(live.length);
        \\box.appendChild(b); sizes.push(live.length);
        \\box.insertBefore(b, a); sizes.push(live[0] === b);
        \\document.body.appendChild(box); a.remove();
        \\sizes.push(live.length, live[0] === b, box.children === live);
        \\sizes.join(',')
    , "0,1,2,true,1,true,true");
}

test "a wrapper distinguishes text and both serializations across collection" {
    var engine = try open(.{ .js = .{ .heap = .{ .stress = true } } }, "<body><p><b>a</b></p>");
    defer engine.deinit();
    try expectJs(&engine,
        \\var p = document.body.firstChild, old = p.innerHTML;
        \\[p.textContent, p.outerHTML, p.innerHTML, p.textContent].join('|')
    , "a|<p><b>a</b></p>|<b>a</b>|a");
    try expectJs(&engine,
        \\p.firstChild.textContent = '<';
        \\[p.innerHTML, p.outerHTML, p.textContent, old].join('|')
    , "<b>&lt;</b>|<p><b>&lt;</b></p>|<|<b>a</b>");
}

test "navigation isolates realm timers policies and origin data" {
    var engine = try BrowserEngine.init(testing.allocator, .{});
    defer engine.deinit();
    const first = "https://one.example/";
    try engine.navigateHtmlWithHeaders(first, "<body><script>window.blocked = 1</script>", .{ .content_security_policy = "script-src 'none'" });
    try expectJs(&engine,
        \\Object.prototype.oldPage = 1;
        \\window.name = 'old';
        \\document.cookie = 'a=1';
        \\localStorage.setItem('k', 'one');
        \\setTimeout(() => localStorage.setItem('k', 'late'), 0);
        \\[typeof blocked, document.cookie, localStorage.getItem('k')].join('|')
    , "undefined|a=1|one");
    try engine.navigateHtml("https://two.example/", "<body><script>window.fresh = 2</script>");
    try expectJs(&engine, "[fresh, typeof ({}).oldPage, window.name, document.cookie, localStorage.getItem('k')].join('|')", "2|undefined|||");
    try testing.expectEqual(0, engine.state.timers.entries.items.len);
    try engine.navigateHtml(first, "<body>");
    try expectJs(&engine, "[typeof fresh, typeof ({}).oldPage, document.cookie, localStorage.getItem('k')].join('|')", "undefined|undefined|a=1|one");
}

test "the document answers scripts as in Chrome" {
    var engine = try open(.{}, page);
    defer engine.deinit();
    try testing.expectEqual(0, try replay(&engine, recorded, 1));
}

test "nothing that scripts get from the document is freed too early" {
    var engine = try open(.{ .js = .{ .heap = .{ .stress = true } } }, page);
    defer engine.deinit();
    try testing.expectEqual(0, try replay(&engine, recorded, 7));
}

const long_page = "<!doctype html><html><body><ul id=list></ul><script>" ++ helpers ++
    \\var list = el('list');
    \\for (var i = 0; i < 1500; i++) list.appendChild(document.createElement('li')).setAttribute('class', i % 3 ? 'a' : 'b');
++ "</script></body></html>";

test "the document knows its body after markup or text replaced it" {
    var engine = try BrowserEngine.init(testing.allocator, .{});
    defer engine.deinit();
    try engine.navigateHtml("https://site.example/", "<!doctype html><title>t</title><body id=old>");
    for ([_][2][]const u8{
        .{ "document.body.outerHTML = '<body id=a></body>'", "a true" },
        .{ "document.body.insertAdjacentHTML('beforebegin', '<body id=b></body>')", "b true" },
        .{ "document.documentElement.innerHTML = '<head></head><body id=c></body>'", "c true" },
        .{ "document.documentElement.textContent = ''", "none" },
    }) |case| {
        errdefer std.debug.print("{s}\n", .{case[0]});
        _ = try engine.evalJs(case[0]);
        const found = try engine.evalJs("document.body ? document.body.id + ' ' + document.body.isConnected : 'none'");
        try testing.expectEqualStrings(case[1], found.string.bytes);
    }
}

test "a loop over the indices of a live list walks the document once" {
    var engine = try open(.{ .js = .{} }, long_page);
    defer engine.deinit();
    // Walking for every index would take more than the script may.
    try expectJs(&engine,
        \\var seen = 0;
        \\for (var all = document.getElementsByTagName('li'), i = 0; i < all.length; i++) if (all[i].parentNode === list) seen++;
        \\for (var some = document.getElementsByClassName('b'), i = 0; i < some.length; i++) if (some[i]) seen++;
        \\for (var i = 0; i < list.children.length; i++) if (list.children[i] === list.childNodes[i]) seen++;
        \\String(seen)
    , "3500");
}

test "work that script asks of the tree is counted" {
    var engine = try open(.{ .js = .{} }, long_page);
    defer engine.deinit();
    for ([_][]const u8{
        "list.appendChild(list.firstChild); all.length",
        "document.querySelector('li + li.none')",
        "list.cloneNode(true)",
        "list.normalize()",
        "list.isEqualNode(list)",
    }) |code| {
        errdefer std.debug.print("{s}\n", .{code});
        const endless = try std.fmt.allocPrint(testing.allocator, "var rounds = 0, all = document.getElementsByTagName('li'); for (;;) {{ rounds++; {s} }}", .{code});
        defer testing.allocator.free(endless);
        if (engine.evalJs(endless)) |_| return error.TestUnexpectedResult else |err| switch (err) {
            error.InstructionLimitExceeded, error.JsException => {},
            else => return err,
        }
        // Without the elements that each round looks at it would be tens of thousands.
        try expectJs(&engine, "rounds < 6000 || rounds", "true");
    }
    try expectJs(&engine, "String(all.length)", "1500");
}

test "an engine that ran out of memory in the tree goes on" {
    const Scenario = struct {
        fn run(engine: *BrowserEngine) !void {
            const val = try engine.evalJs(
                \\var box = document.createElement('div'); document.body.append(box, 'x');
                \\box.innerHTML = '<p class="a" title="t">1</p><!--c-->2';
                \\var p = box.querySelector('.a'), lists = [box.childNodes, box.children, p.attributes, p.classList];
                \\box.insertBefore(box.lastChild, p); p.before(box.cloneNode(true)); p.classList.add('b');
                \\try { p.appendChild(box) } catch (e) { lists.push(e.name) }
                \\var seen = lists.map(l => l.length + ':' + Array.from(l, n => n.name || n.nodeName || n).length).join();
                \\box.remove(); seen
            );
            try testing.expectEqualStrings("4:4,2:2,2:2,2:2,21:21", val.string.bytes);
        }
    };
    var fail_index: usize = 0;
    while (true) : (fail_index += 1 + fail_index / 16) {
        errdefer std.debug.print("allocation {d}\n", .{fail_index});
        var failing: testing.FailingAllocator = .init(testing.allocator, .{});
        var engine = try BrowserEngine.init(failing.allocator(), .{});
        defer engine.deinit();
        try engine.navigateHtml(page_url, "<!doctype html><html><body></body></html>");
        failing.fail_index = failing.alloc_index + fail_index;
        const result = Scenario.run(&engine);
        failing.fail_index = std.math.maxInt(usize);
        const done = if (result) |_| !failing.has_induced_failure else |_| false;
        try expectJs(&engine, "document.body.lastChild === null || document.body.contains(document.body.lastChild) ? 'fine' : 'broken'", "fine");
        if (done) break;
    }
}
