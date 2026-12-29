//! `window` is the global object.

const std = @import("std");
const engine_mod = @import("engine");

const testing = std.testing;

fn expectAll(cases: []const struct { []const u8, []const u8 }) !void {
    var failed = false;
    for (cases) |case| {
        const script, const expected = case;
        var engine = try engine_mod.BrowserEngine.init(testing.allocator, .{});
        defer engine.deinit();
        const html = try std.fmt.allocPrint(testing.allocator, "<!doctype html><title>t</title><body><p id=p></p><script>{s}</script></body>", .{script});
        defer testing.allocator.free(html);
        try engine.navigateHtml("https://site.example/a", html);
        _ = try engine.tickTimers(100);
        const result = try engine.evalJs("String(window.out)");
        if (std.mem.eql(u8, result.string.bytes, expected)) continue;
        std.debug.print("{s}\n  expected {s}\n  got      {s}\n", .{ script, expected, result.string.bytes });
        failed = true;
    }
    try testing.expect(!failed);
}

test "variables of scripts are properties of window" {
    try expectAll(&.{
        .{ "window.x = 1; var y = 2; function f() {} let z = 3; out = [x, window.y, window.f === f, window.z, typeof z].join()", "1,2,true,,number" },
        .{ "out = [window === globalThis, window === self, window === this, window === top, window === parent, window === frames, window.window === window].join()", "true,true,true,true,true,true,true" },
        .{ "(function () { out = this === window; })()", "true" },
        .{ "(function (root) { root.lib = { v: 4 }; })(this); out = lib.v", "4" },
        .{ "out = [typeof window.Math, window.Array === Array, 'Promise' in window, window.undefined, typeof window.fetch, window.setTimeout === setTimeout].join()", "object,true,true,,function,true" },
        .{ "window.onload = function () { out = this === window; }", "true" },
        .{ "document.addEventListener('DOMContentLoaded', function (e) { out = [this === document, e.target === document, e.currentTarget === document].join(); })", "true,true,true" },
        .{ "onload = () => { out = 'loaded'; }", "loaded" },
        .{ "addEventListener('load', function () { out = 'heard'; })", "heard" },
        .{ "setTimeout(function () { window.out = this === window; }, 1)", "true" },
    });
}

test "what script can and cannot replace on window" {
    try expectAll(&.{
        .{ "window = 1; document = 2; top = 3; out = [window === globalThis, typeof document, top === window, delete window.document].join()", "true,object,true,false" },
        .{ "var self = 1, name = 'n'; out = self + window.name", "1n" },
        .{ "try { (function () { 'use strict'; document = 1; })(); } catch (e) { out = e.name; }", "TypeError" },
        .{ "const seen = []; for (const k in window) seen.push(k); out = [seen.includes('document'), seen.includes('Math'), seen.includes('Headers'), seen.includes('fetch')].join()", "true,false,false,true" },
    });
}

test "the browser does not use the JSON object of the page" {
    const wait = "setTimeout(() => {}, 1);";
    for ([_][]const u8{ "JSON = null;", "JSON.parse = JSON.stringify = () => 'of the page';", "delete window.JSON;", "var JSON = { parse() { throw 1; }, stringify() { throw 1; } };" }) |change| {
        for ([_]struct { []const u8, []const u8 }{
            .{ "history.pushState({ a: [1, 'b'] }, ''); out = history.state.a.join();", "1,b" },
            .{ "Response.json({ a: 3 }).text().then((t) => { out = t; });", "{\"a\":3}" },
            .{ "new Response('{\"a\":4}').json().then((v) => { out = v.a; });", "4" },
            .{ "const r = indexedDB.open('d', 1); r.onupgradeneeded = (e) => e.target.result.createObjectStore('s', { keyPath: 'k' }); r.onsuccess = (e) => { const s = e.target.result.transaction(['s'], 'readwrite').objectStore('s'); s.put({ k: 1, v: 5 }); s.get(1).onsuccess = (e) => { out = e.target.result.v; }; };", "5" },
        }) |case| {
            const script = try std.mem.concat(testing.allocator, u8, &.{ change, wait, case[0] });
            defer testing.allocator.free(script);
            try expectAll(&.{.{ script, case[1] }});
        }
    }
}

test "assigning to location navigates" {
    for ([_][]const u8{ "location = '#there'", "window.location = '#there'", "location.href = '#there'" }) |script| {
        var engine = try engine_mod.BrowserEngine.init(testing.allocator, .{});
        defer engine.deinit();
        try engine.navigateHtml("https://site.example/a", "<!doctype html><body></body>");
        _ = try engine.evalJs(script);
        errdefer std.debug.print("{s}\n", .{script});
        try testing.expectEqualStrings("https://site.example/a#there", (try engine.evalJs("location.href + ''")).string.bytes);
    }
}

test "a new document has new globals" {
    var engine = try engine_mod.BrowserEngine.init(testing.allocator, .{});
    defer engine.deinit();
    try engine.navigateHtml("https://site.example/a", "<!doctype html><body><script>var kept = 1; window.also = 2;</script></body>");
    try testing.expectEqualStrings("numbernumber", (try engine.evalJs("typeof kept + typeof also")).string.bytes);
    try engine.navigateHtml("https://site.example/b", "<!doctype html><body></body>");
    try testing.expectEqualStrings("undefinedundefined", (try engine.evalJs("typeof kept + typeof also")).string.bytes);
}
