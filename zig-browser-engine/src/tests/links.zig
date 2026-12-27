//! The addresses of links in parts, and `dataset`.

const std = @import("std");
const engine_mod = @import("engine");
const input_support_mod = @import("input_support.zig");
const recorded_mod = @import("recorded.zig");

const BrowserEngine = engine_mod.BrowserEngine;
const testing = std.testing;
const expectJs = input_support_mod.expectJs;
const page_url = input_support_mod.page_url;
const open = recorded_mod.open;
const page = recorded_mod.page;
const recorded = @embedFile("links.txt");
const replay = recorded_mod.replay;

test "links and data attributes answer as in Chrome" {
    var engine = try open(.{}, page);
    defer engine.deinit();
    try testing.expectEqual(0, try replay(&engine, recorded, 1));
}

test "nothing that links and data attributes give is freed too early" {
    var engine = try open(.{ .js = .{ .heap = .{ .stress = true } } }, page);
    defer engine.deinit();
    try testing.expectEqual(0, try replay(&engine, recorded, 1));
}

test "a link follows the page, its base and the script that changes it meanwhile" {
    var engine = try open(.{}, page);
    defer engine.deinit();
    try expectJs(&engine, "var a = document.createElement('a'); a.href = '?q'; a.href + ' ' + a.origin", "https://form.example/page?q https://form.example");
    // The address is read after the value was made into text.
    try expectJs(&engine, "a.hash = { toString() { a.href = 'https://other.example/'; return 'h' } }; a.getAttribute('href')", "https://other.example/#h");
    try expectJs(&engine,
        \\var bases = ['https://one.example/x/', 'https://two.example/'].map(address => { var b = document.createElement('base'); b.href = address; return b });
        \\document.head.append(...bases); a.href = 'y'; var seen = [a.href];
        \\bases[0].removeAttribute('href'); seen.push(a.href); bases[1].remove(); seen.push(a.href); seen.join(' ')
    , "https://one.example/x/y https://two.example/y https://form.example/y");
}

test "a link in another document follows that document" {
    var engine = try open(.{}, page);
    defer engine.deinit();
    try expectJs(&engine,
        \\var other = document.implementation.createHTMLDocument(''), parsed = new DOMParser().parseFromString('<base href="https://base.example/d/e"><a href=x>', 'text/html');
        \\var a = other.createElement('a'); a.href = 'x'; a.dataset.of = 'other'; other.body.append(a); var seen = [a.href, parsed.querySelector('a').href, parsed.querySelector('base').href];
        \\document.body.append(a, parsed.querySelector('a')); seen.push(...Array.from(document.body.querySelectorAll('a'), e => e.href), a.dataset.of); seen.join(' ')
    , "x https://base.example/d/x https://base.example/d/e https://form.example/x https://form.example/x other");
}

test "script that runs while a data attribute is set may change the element" {
    var engine = try open(.{ .js = .{ .heap = .{ .stress = true } } }, page);
    defer engine.deinit();
    try expectJs(&engine,
        \\var e = document.createElement('p'), d = e.dataset;
        \\for (var i = 0; i < 9; i++) d['k' + i] = i;
        \\d['k' + 8] = { toString() { for (var k in d) delete d[k]; e = null; return 'v' } };
        \\JSON.stringify(d)
    , "{\"k8\":\"v\"}");
    // The map keeps its element, also when only the map is left.
    try expectJs(&engine, "d = document.createElement('p').dataset; d.a = 1; for (var i = 0; i < 50; i++) document.createElement('b'); d.b = 2; JSON.stringify(d)", "{\"a\":\"1\",\"b\":\"2\"}");
    try expectJs(&engine, "var o = Object.create(d); o.a = 'own'; [Object.keys(o), o.a, d.a, o.b].join()", "a,own,1,2");
}

test "attributes with a namespace are no data attributes" {
    var engine = try open(.{}, page);
    defer engine.deinit();
    try expectJs(&engine,
        \\var e = document.createElement('p'); e.setAttributeNS('ns', 'data-x', 1); e.setAttributeNS('ns', 'p:data-y', 1);
        \\var seen = [Object.keys(e.dataset).length, e.dataset.x, delete e.dataset.x]; e.dataset.x = 2; e.dataset['p:y'] = 3;
        \\seen.push(e.getAttributeNS('ns', 'data-x'), Object.keys(e.dataset), e.attributes.length); seen.join()
    , "0,,true,1,x,p:y,4");
}

test "the length of addresses and of data counts as work" {
    var engine = try open(.{ .js = .{} }, page);
    defer engine.deinit();
    try engine.navigateHtml(page_url, "<!doctype html><body><script>var a = document.createElement('a'), d = a.dataset; a.href = 'https://h/' + 'x'.repeat(1e5); d.long = 'y'.repeat(1e5); for (var i = 0; i < 50; i++) d['k' + i] = i;</script></body>");
    for ([_][]const u8{ "a.href", "a.pathname", "a.host", "a.hash = 1", "d.long", "d.long = d.long", "Object.keys(d)" }) |code| {
        errdefer std.debug.print("{s}\n", .{code});
        const long = try std.fmt.allocPrint(testing.allocator, "for (var i = 0; i < 5000; i++) {{ {s} }}", .{code});
        defer testing.allocator.free(long);
        try testing.expectError(error.InstructionLimitExceeded, engine.evalJs(long));
    }
    try expectJs(&engine, "a.pathname.length + d.long.length", "200001");
}

test "an engine that ran out of memory in a link or its data goes on" {
    const Scenario = struct {
        fn run(engine: *BrowserEngine) !void {
            const val = try engine.evalJs(
                \\var a = document.createElement('a'); a.href = 'https://b\u00fccher.example:81/a?b#c'; a.hash = 'd'; a.host = 'h';
                \\a.dataset.fooBar = a.href; delete a.dataset.fooBar; a.dataset.x = 1; a.getAttributeNode('data-x'); delete a.dataset.x; a.dataset.y = 2;
                \\a.host + Object.keys(a.dataset)
            );
            try testing.expectEqualStrings("h:81y", val.string.bytes);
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
        try expectJs(&engine, "var b = document.createElement('a'); b.href = 'https://h/'; b.dataset.z = 1; b.host + b.dataset.z", "h1");
        if (done) break;
    }
}
