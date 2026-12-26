//! What `document` and `location` say of the page.

const std = @import("std");
const engine_mod = @import("engine");

const BrowserEngine = engine_mod.BrowserEngine;
const testing = std.testing;

const page_url = "https://www.site.example/a/b?q=1#here";

fn open(html: []const u8, stress: bool) !BrowserEngine {
    var limits: engine_mod.EngineLimits = .{};
    limits.js.heap.stress = stress;
    var engine = try BrowserEngine.init(testing.allocator, .{ .limits = limits });
    errdefer engine.deinit();
    try engine.navigateHtml(page_url, html);
    _ = try engine.tickTimers(50);
    return engine;
}

/// Each script runs in a page of its own and leaves its answer in `out`.
fn expectAll(comptime before: []const u8, cases: []const struct { []const u8, []const u8 }) !void {
    var failed = false;
    for ([_]bool{ false, true }) |stress| for (cases) |case| {
        const script, const expected = case;
        const html = try std.mem.concat(testing.allocator, u8, &.{ "<!doctype html>" ++ before ++ "<script>", script, "</script>" });
        defer testing.allocator.free(html);
        var engine = try open(html, stress);
        defer engine.deinit();
        const result = try engine.evalJs("String(window.out)");
        if (std.mem.eql(u8, result.string.bytes, expected)) continue;
        std.debug.print("{s}\n  expected {s}\n  got      {s}\n", .{ script, expected, result.string.bytes });
        failed = true;
    };
    try testing.expect(!failed);
}

const thrown = "function thrown(f) { try { f(); return 'nothing' } catch (e) { return e.name + (e instanceof DOMException ? ' DOM' : '') } }";

test "currentScript is the script that runs, and nothing outside of one" {
    try expectAll("<script id=one>var seen = [document.currentScript && document.currentScript.id]; addEventListener('load', () => seen.push(document.currentScript)); setTimeout(() => seen.push(document.currentScript)); Promise.resolve().then(() => seen.push(document.currentScript && document.currentScript.id))</script>", &.{
        .{ "document.currentScript.id = 'two'; seen.push(document.currentScript === document.scripts[1]); setTimeout(() => { out = seen.map(String).join() }, 9)", "one,one,true,null,null" },
        .{ "document.addEventListener('x', () => seen.push(document.currentScript === document.scripts[1])); document.dispatchEvent(new Event('x')); out = seen.join()", "one,one,true" },
    });
    var engine = try open("<!doctype html><script type=module>window.out = document.currentScript</script><script>try { throw document.currentScript.tagName } catch (e) { window.also = e }</script><script>throw 1</script>", false);
    defer engine.deinit();
    try testing.expectEqualStrings("null,SCRIPT,null", (try engine.evalJs("[String(out), also, String(document.currentScript)].join()")).string.bytes);
}

test "the document has live lists of its scripts, forms, images, links, anchors and embeds" {
    try expectAll("<form id=f1></form><form name=f2></form><img id=i><a href=x id=l>l</a><a name=n>n</a><map><area href=y></map><embed><svg><a href=z></a><script></script></svg>", &.{
        .{ "out = ['scripts', 'forms', 'images', 'links', 'anchors', 'embeds', 'plugins', 'applets'].map((k) => document[k].length).join()", "1,2,1,2,1,1,1,0" },
        .{ "out = ['scripts', 'forms', 'images', 'links', 'anchors', 'embeds', 'applets'].every((k) => document[k] === document[k] && document[k] instanceof HTMLCollection) && document.plugins === document.embeds", "true" },
        .{ "const { forms } = document; for (let i = 0; i < 20; i++) document.getElementsByClassName('c' + i); out = [forms === document.forms, forms.f1.id, forms.f2 === forms[1], forms.namedItem('f1') === forms[0], String(forms.gone)].join()", "true,f1,true,true,undefined" },
        .{ "const { forms, links, anchors } = document; forms[0].remove(); links[0].removeAttribute('href'); document.querySelector('[name=n]').name = ''; const n = [forms.length, links.length]; document.querySelector('a').name = 'm'; out = n.concat(anchors.length).join()", "1,1,2" },
    });
}

test "readystatechange tells of each state of the document" {
    try expectAll("", &.{
        .{ "const seen = [document.readyState]; document.onreadystatechange = (e) => seen.push(document.readyState, e.bubbles, e.isTrusted, e.target === document); addEventListener('readystatechange', () => seen.push('window')); document.addEventListener('DOMContentLoaded', () => seen.push('content')); addEventListener('load', () => { seen.push('load'); out = seen.join() })", "loading,interactive,false,true,true,content,complete,false,true,true,load" },
        .{ "document.onreadystatechange = () => { throw 1 }; addEventListener('load', () => { out = document.readyState })", "complete" },
    });
}

test "document tells its address, direction and visibility" {
    try expectAll("<script>" ++ thrown ++ "</script>", &.{
        .{ "out = [document.domain, document.referrer, document.hidden, document.visibilityState, document.hasFocus(), document.scrollingElement.tagName].join()", "www.site.example,,false,visible,true,HTML" },
        .{ "document.domain = 'SITE.example'; out = [document.domain, thrown(() => { document.domain = 'example' }), thrown(() => { document.domain = 'other.example' }), thrown(() => { document.domain = '' }), thrown(() => { document.domain = 'ite.example' })].join()", "site.example,SecurityError DOM,SecurityError DOM,SecurityError DOM,SecurityError DOM" },
        .{ "const d = new Date(document.lastModified); out = [/^\\d\\d\\/\\d\\d\\/\\d{4} \\d\\d:\\d\\d:\\d\\d$/.test(document.lastModified), Math.abs(d - Date.now()) < 2000].join()", "true,true" },
        .{ "const seen = [document.dir]; document.dir = 'RTL'; seen.push(document.dir, document.documentElement.getAttribute('dir')); document.dir = 'up'; out = seen.concat(document.dir, document.documentElement.getAttribute('dir')).join()", ",rtl,RTL,,up" },
    });
}

test "document.fonts is ready when the document is complete" {
    try expectAll("<script>" ++ thrown ++ "</script>", &.{
        .{ "const early = document.readyState; document.fonts.ready.then((f) => { out = [early, document.readyState, f === document.fonts, document.fonts.ready === document.fonts.ready].join() })", "loading,complete,true,true" },
        .{ "addEventListener('load', () => document.fonts.ready.then((f) => { out = f.status }))", "loaded" },
        .{ "out = [document.fonts instanceof FontFaceSet, document.fonts instanceof EventTarget, document.fonts.size, document.fonts.check('12px serif'), [...document.fonts.values()].length, ['', 'nonsense', '12px', 'bold'].every((f) => thrown(() => document.fonts.check(f)) === 'SyntaxError DOM') && document.fonts.check('caption'), thrown(() => document.fonts.check()), thrown(() => document.fonts.add({})), thrown(() => new FontFaceSet())].join()", "true,true,0,true,0,true,TypeError,TypeError,TypeError" },
        .{ "document.fonts.load('bold 12px x').then((all) => document.fonts.load('').catch((e) => { out = [all.length, e.name].join() }))", "0,SyntaxError" },
        .{ "document.fonts.addEventListener('x', function () { out = this === document.fonts }); document.fonts.dispatchEvent(new Event('x'))", "true" },
    });
}

test "location shows the parts of the address" {
    try expectAll("", &.{
        .{ "out = ['href', 'origin', 'protocol', 'host', 'hostname', 'port', 'pathname', 'search', 'hash'].map((k) => location[k]).join(' ')", "https://www.site.example/a/b?q=1#here https://www.site.example https: www.site.example www.site.example  /a/b ?q=1 #here" },
        .{ "out = [document.location === location, '' + location === location.href, location instanceof Location, Object.prototype.toString.call(location), location.valueOf() === location].join()", "true,true,true,[object Location],true" },
        .{ "history.replaceState(null, '', '/c?r#s'); out = location.pathname + location.search + location.hash", "/c?r#s" },
    });
}

test "script can neither replace the members of location nor take them elsewhere" {
    try expectAll("<script>" ++ thrown ++ "</script>", &.{
        .{ "out = Object.getOwnPropertyNames(location).every((k) => !Object.getOwnPropertyDescriptor(location, k).configurable && !delete location[k]) && Object.getOwnPropertyNames(location).length", "14" },
        .{ "location.assign = 1; location.reload = 1; out = typeof location.assign + typeof location.reload + thrown(() => Object.defineProperty(location, 'href', { get() { return 'x' } }))", "functionfunctionTypeError" },
        .{ "out = ['href', 'hash', 'search'].map((k) => { const d = Object.getOwnPropertyDescriptor(location, k); return [thrown(() => d.get.call({})), thrown(() => d.set.call(Object.create(location), 'x'))] }).join()", "TypeError,TypeError,TypeError,TypeError,TypeError,TypeError" },
        .{ "out = ['assign', 'replace', 'reload', 'toString'].map((k) => thrown(() => location[k].call({}, '#x'))).join() + location.hash", "TypeError,TypeError,TypeError,TypeError#here" },
        .{ "const d = Object.getOwnPropertyDescriptor(document, 'location'); out = [d.configurable, thrown(() => d.get.call({})), thrown(() => new Location()), delete window.location, delete document.location].join()", "false,TypeError,TypeError,false,false" },
        .{ "out = [thrown(() => location.assign()), thrown(() => location.assign('http://')), thrown(() => { location.href = 'https://a<b/' }), thrown(() => location.replace('//')), thrown(() => { location.protocol = '1' })].join() + location.hash", "TypeError,SyntaxError DOM,SyntaxError DOM,SyntaxError DOM,SyntaxError DOM#here" },
    });
}

test "each part of location can be assigned" {
    for ([_]struct { []const u8, []const u8 }{
        .{ "document.location = '#x'", "https://www.site.example/a/b?q=1#x" },
        .{ "location.protocol = 'http:'", "http://www.site.example/a/b?q=1#here" },
        .{ "location.host = 'other.example:81'", "https://other.example:81/a/b?q=1#here" },
        .{ "location.hostname = 'other.example'", "https://other.example/a/b?q=1#here" },
        .{ "location.hostname = 'other.example:81'", page_url },
        .{ "location.port = '8443x'", "https://www.site.example:8443/a/b?q=1#here" },
        .{ "location.port = '99999'", page_url },
        .{ "location.pathname = 'c?d'", "https://www.site.example/c%3Fd?q=1#here" },
        .{ "location.search = 'r=\\n2#3'", "https://www.site.example/a/b?r=2%233#here" },
        .{ "location.search = ''", "https://www.site.example/a/b#here" },
        .{ "location.protocol = 'mailto'", page_url },
        .{ "location.assign('\\tc\\n')", "https://www.site.example/a/c" },
    }) |case| {
        const script, const url = case;
        var engine = try open("<!doctype html><body>", false);
        defer engine.deinit();
        const cut = std.mem.indexOfScalar(u8, url, '#') orelse url.len;
        if (!std.mem.eql(u8, url[0..cut], page_url[0 .. page_url.len - 5])) try engine.addRoute(url[0..cut], "<!doctype html><title>next</title>");
        _ = try engine.evalJs(script);
        errdefer std.debug.print("{s}\n", .{script});
        try testing.expectEqualStrings(url, (try engine.evalJs("location.href")).string.bytes);
    }
}
