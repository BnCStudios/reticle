//! Which `<script>` elements run, when, and what the element and the window hear of it.

const std = @import("std");
const engine_mod = @import("engine");

const BrowserEngine = engine_mod.BrowserEngine;
const loads = engine_mod.loads;
const testing = std.testing;

const page_url = "https://site.example/dir/page";

const File = struct { []const u8, []const u8 };

/// Shares files whose name starts with "shared" with other origins. Serves `files` by the last part of the address. One whose name starts with "late" comes later.
const Host = struct {
    files: []const File = &.{},
    waiting: std.ArrayList(struct { id: u64, body: []const u8 }) = .empty,
    asked: usize = 0,
    with_loader: bool = true,
    /// Of the last answer, which the engine copies after `load`.
    headers: [2]engine_mod.FetchHeader = undefined,
    has_stress: bool = true,

    fn load(ctx: ?*anyopaque, request: loads.Request) anyerror!loads.Reply {
        const self: *Host = @ptrCast(@alignCast(ctx.?));
        self.asked += 1;
        const path = request.url[0 .. std.mem.indexOfScalar(u8, request.url, '?') orelse request.url.len];
        const name = path[std.mem.lastIndexOfScalar(u8, path, '/').? + 1 ..];
        for (self.files) |file| if (std.mem.eql(u8, file[0], name)) {
            if (std.mem.startsWith(u8, name, "late") and !request.is_blocking) {
                try self.waiting.append(testing.allocator, .{ .id = request.id, .body = file[1] });
                return .later;
            }
            const kind = if (std.mem.endsWith(u8, name, ".json")) "application/json" else if (std.mem.endsWith(u8, name, ".csv")) "text/csv" else if (std.mem.endsWith(u8, name, ".txt")) "text/plain" else "text/javascript; charset=utf-8";
            self.headers = .{ .{ .name = "Content-Type", .value = kind }, .{ .name = "Access-Control-Allow-Origin", .value = "https://site.example" } };
            const count: usize = if (std.mem.startsWith(u8, name, "shared")) 2 else 1;
            return .{ .answer = .{ .body = file[1], .headers = self.headers[0..count], .status = if (std.mem.startsWith(u8, name, "404")) 404 else 200 } };
        };
        return .failed;
    }

    fn open(self: *Host, html: []const u8) !BrowserEngine {
        return self.openWith(html, null);
    }

    fn openWith(self: *Host, html: []const u8, policy: ?[]const u8) !BrowserEngine {
        var limits: engine_mod.EngineLimits = .{};
        limits.js.heap.stress = self.has_stress;
        var engine = try BrowserEngine.init(testing.allocator, .{ .limits = limits, .loader = if (self.with_loader) .{ .ctx = self, .load = load } else null });
        errdefer engine.deinit();
        const text = try std.mem.concat(testing.allocator, u8, &.{ start, html });
        defer testing.allocator.free(text);
        try engine.navigateHtmlWithHeaders(page_url, text, .{ .content_security_policy = policy });
        return engine;
    }

    fn deinit(self: *Host) void {
        self.waiting.deinit(testing.allocator);
    }

    /// The late file number `i` comes.
    fn bring(self: *Host, engine: *BrowserEngine, i: usize) !void {
        try engine.finishLoad(self.waiting.items[i].id, .{ .body = self.waiting.items[i].body });
        _ = try engine.tickTimers(0);
    }
};

/// `add` makes a script with properties and puts it into the document.
const start =
    \\<!doctype html><script nonce=n>
    \\var log = [], note = (text) => { log.push(text); };
    \\var add = (given) => {
    \\  const made = Object.assign(document.createElement('script'), given);
    \\  made.onload = () => note('load ' + made.id); made.onerror = () => note('error ' + made.id);
    \\  document.documentElement.append(made); return made;
    \\};
    \\onerror = (message) => { note(message); };
    \\</script><body>
;

fn expectLog(engine: *BrowserEngine, expected: []const u8) !void {
    try testing.expectEqualStrings(expected, (try engine.evalJs("log.splice(0).join()")).string.bytes);
}

fn expectPage(html: []const u8, expected: []const u8) !void {
    var host: Host = .{};
    defer host.deinit();
    var engine = try host.open(html);
    defer engine.deinit();
    try expectLog(&engine, expected);
}

test "a script that script inserts runs before the call returns, and once" {
    try expectPage(
        \\<script>
        \\note('before');
        \\const s = add({ text: "note('inline ' + document.currentScript.id)", id: 's' });
        \\note('after ' + (document.currentScript !== s && document.currentScript.nodeName));
        \\s.remove(); document.body.append(s, s.cloneNode(true));
        \\s.text = "note('again')";
        \\</script>
    , "before,inline s,after SCRIPT");
}

test "a script waits for its document and its text" {
    try expectPage(
        \\<script>
        \\const s = document.createElement('script'), clone = s.cloneNode();
        \\document.body.append(s); note('empty');
        \\s.append("note(", "'filled')"); note('then');
        \\clone.text = "note('clone')"; document.createElement('div').append(clone); note('outside');
        \\document.body.append(clone.parentNode);
        \\const t = document.createElement('template'); document.body.append(t);
        \\t.content.append(Object.assign(document.createElement('script'), { text: "note('content')" }));
        \\t.append(Object.assign(document.createElement('script'), { text: "note('template')" }));
        \\document.body.append(t.content);
        \\</script>
    , "empty,filled,then,outside,clone,template,content");
}

test "markup from script never runs its scripts" {
    try expectPage(
        \\<div></div><script>
        \\const d = document.querySelector('div'); d.innerHTML = "<b></b><script>note('markup')<\/script>";
        \\d.insertAdjacentHTML('beforeend', "<b></b><script>note('adjacent')<\/script>");
        \\const s = d.childNodes[1]; document.body.append(s, s.cloneNode(true)); note(d.childNodes.length);
        \\</script>
    , "3");
}

test "scripts of one insertion are all there when the first runs" {
    try expectPage(
        \\<script>
        \\const f = document.createDocumentFragment(), make = (text) => Object.assign(document.createElement('script'), { text });
        \\const second = make("note('second')"), third = make("note('third')");
        \\f.append(make("note(second.isConnected); second.remove()"), second, third);
        \\document.body.append(f); document.body.append(second);
        \\</script>
    , "true,third,second");
}

test "what is no script does not run" {
    try expectPage(
        \\<script type="text/plain">note('plain')</script><script type="">note(1)</script><script type=" text/JavaScript ">note(2)</script>
        \\<script language="javascript1.5">note(3)</script><script language=vbs>note('vbs')</script><script type="text/javascript;x=y">note('parameter')</script>
        \\<script nomodule>note('old')</script><script for=window event="onload()">note(4)</script><script for=a event=onload>note('for')</script>
        \\<svg><script>note(5)</script></svg><template><script>note('template')</script></template>
        \\<script>add({ type: 'importmap', text: '{}' }); const s = add({ type: 'x', text: 'note(6)' }); s.type = 'text/javascript'; s.append(''); s.append(' ');</script>
    , "1,2,3,4,5,6");
}

test "the document runs its scripts in the order that defer, async and module give" {
    var host: Host = .{ .files = &.{ .{ "a", "note('a ' + document.currentScript.src)" }, .{ "d", "note('defer ' + document.readyState)" }, .{ "m", "note('module ' + document.currentScript + this)" }, .{ "s", "note('async')" } } };
    defer host.deinit();
    var engine = try host.open(
        \\<script defer src=d></script><script type=module src=m></script><script type=module>note('inline module ' + import.meta.url)</script>
        \\<script async src=s></script><script src=a></script><script defer>note('inline')</script>
        \\<script>document.addEventListener('DOMContentLoaded', () => note('content')); addEventListener('load', () => note('window'));</script>
    );
    defer engine.deinit();
    try expectLog(&engine, "a https://site.example/dir/a,inline,defer interactive,module nullundefined,inline module https://site.example/dir/page,content,async,window");
    try testing.expectEqual(4, host.asked);
}

test "a script cannot remove what the parser only makes after it" {
    // The number of each script that runs, and what it is in then.
    try expectPage(
        \\<script>const el = (id) => document.getElementById(id), seen = (i) => note(i + document.currentScript.parentNode.id);</script>
        \\<div id=a><script>seen(1); el('a').innerHTML = '';</script><p id=in>t<script>seen(2)</script></p><script>seen(3)</script></div>
        \\<div id=b><script>seen(4); el('b').remove();</script><script>seen(5)</script></div>
        \\<div id=c><p id=d><script>seen(6); el('d').remove();</script><script>seen(7)</script></p><script>seen(8)</script></div>
        \\<div id=e><script>document.querySelectorAll('script').forEach((s) => s.remove());</script><script>seen(9)</script><i></i><script>seen(document.currentScript.previousSibling.nodeName)</script></div>
    , "1a,2in,3a,4b,6d,8c,9e,Ie");
}

test "a script comes back to where the parser puts it, or stays away" {
    try expectPage(
        \\<div id=a><script>
        \\const [, second, third] = document.getElementById('a').querySelectorAll('script');
        \\second.remove(); document.createElement('p').append(third);
        \\</script><script>note(document.currentScript.nextSibling.nodeName)</script><b></b><script>note(document.currentScript.previousSibling.nodeName)</script></div>
    , "B,B");
    // What came next has gone too, but not all that came after it.
    try expectPage(
        \\<div id=a><script>
        \\const a = document.getElementById('a'), [, second] = a.querySelectorAll('script');
        \\second.remove(); a.querySelector('b').remove(); a.insertBefore(document.createElement('u'), a.querySelector('i')); a.append(document.createElement('s'));
        \\</script><script>note(document.currentScript.nextSibling.nodeName + document.currentScript.previousSibling.nodeName)</script><b></b><i></i></div>
    , "IU");
    // A tree that has no place for it any more.
    try expectPage(
        \\<div id=a><script>const a = document.getElementById('a'), p = a.querySelector('p'); a.remove(); p.remove(); p.append(a);</script><p><script>note('ran')</script></p></div><script>note('end')</script>
    , "end");
}

test "the console tells of scripts that are too many to run" {
    var host: Host = .{ .has_stress = false };
    defer host.deinit();
    for ([_]struct { usize, usize }{ .{ 127, 0 }, .{ 128, 1 }, .{ 200, 1 } }) |case| {
        const html = try testing.allocator.alloc(u8, "<script>note(1)</script>".len * case[0]);
        defer testing.allocator.free(html);
        for (0..case[0]) |i| @memcpy(html[i * "<script>note(1)</script>".len ..][0.."<script>note(1)</script>".len], "<script>note(1)</script>");
        var engine = try host.open(html);
        defer engine.deinit();
        // The first script is that of `start`.
        try testing.expectEqual(@min(case[0], 127), (try engine.evalJs("log.length")).number);
        const ring = engine.consoleRing();
        var told: usize = 0;
        for (0..ring.len()) |i| told += @intFromBool(std.mem.indexOf(u8, ring.get(i).?.message, "too many scripts") != null);
        try testing.expectEqual(case[1], told);
    }
}

test "every import() of a file hears when the engine cannot run it" {
    const deep = @as([1000]u8, @splat('(')) ++ "1" ++ @as([1000]u8, @splat(')'));
    var host: Host = .{ .files = &.{.{ "late.js", deep }} };
    defer host.deinit();
    var engine = try host.open("<script>for (let i = 0; i < 3; i++) import('./late.js').then(() => note('ran'), (e) => note(i + e.name + e.message));</script>");
    defer engine.deinit();
    try engine.finishLoad(host.waiting.items[0].id, .{ .body = deep, .headers = &.{.{ .name = "content-type", .value = "text/javascript" }} });
    _ = try engine.tickTimers(0);
    try expectLog(&engine, "0ErrorMaxDepthExceeded,1ErrorMaxDepthExceeded,2ErrorMaxDepthExceeded");
}

test "files that script asks for run as they come, unless they are not async" {
    const files = [_]File{ .{ "late1", "note(1)" }, .{ "late2", "note(2)" }, .{ "late3", "note(3)" }, .{ "4", "note(4 + document.currentScript.id)" } };
    var host: Host = .{ .files = &files };
    defer host.deinit();
    var engine = try host.open(
        \\<script>add({ src: 'late1', id: 'a' }); add({ src: 'late2', id: 'b', async: false }); add({ src: 'late3', id: 'c' }); add({ src: '4', id: 'd', async: false });
        \\note('end'); addEventListener('load', () => note('window'));</script>
    );
    defer engine.deinit();
    try expectLog(&engine, "end");
    try host.bring(&engine, 2);
    try expectLog(&engine, "3,load c");
    try host.bring(&engine, 1);
    try expectLog(&engine, "2,load b,4d,load d");
    try host.bring(&engine, 0);
    try expectLog(&engine, "1,load a,window");
}

test "a script that waits keeps what script gave its element" {
    var host: Host = .{ .files = &.{.{ "f", "note('ran ' + document.currentScript); ({});" }} };
    defer host.deinit();
    var engine = try host.open(
        \\<script defer src=f></script><script>(() => { const s = document.querySelector('[defer]'); s.mark = 'mark'; s.onload = (e) => note(e.target.mark); s.remove(); })();</script>
        \\<script>for (let i = 0; i < 9; i++) ({ i });</script>
    );
    defer engine.deinit();
    try expectLog(&engine, "ran [object HTMLScriptElement],mark");
}

test "the element and the window hear what went wrong" {
    var host: Host = .{ .files = &.{ .{ "throws", "note(1); throw new Error('no')" }, .{ "syntax", "}" }, .{ "a.csv", "note('csv')" }, .{ "a.txt", "note('txt')" }, .{ "404", "note('404')" }, .{ "mark", "\u{FEFF}note('mark')" } } };
    defer host.deinit();
    var engine = try host.open(
        \\<script>for (const id of ['throws', 'syntax', 'a.csv', 'a.txt', '404', 'gone', 'mark', '']) add({ id, src: id }); add({ id: 'bad', src: 'https://a<b/' });
        \\add({ text: "throw 'inline'" }); note('on');</script>
        \\<script src=gone onload="note('no')" onerror="note('parser ' + event.type)"></script>
    );
    defer engine.deinit();
    const expected = "Uncaught inline,on,parser error,1,Uncaught Error: no,load throws,Uncaught SyntaxError: Invalid or unexpected code,load syntax,error a.csv,txt,load a.txt,error 404,error gone,mark,load mark,error ,error bad";
    try expectLog(&engine, expected);
}

test "what the page threw stays with it while an inserted script runs" {
    try expectPage(
        \\<script>try { add({ text: "note('in'); throw 1" }); note('on'); } catch (e) { note('caught'); }
        \\const s = document.createElement('script'); s.text = "note('kept')";
        \\try { document.body.append(s, { toString() { throw 'mine'; } }); } catch (e) { note(e); }
        \\note([1].map((n) => { add({ text: 'note(9)' }); return n; })[0]);</script>
    , "in,Uncaught 1,on,mine,9,1");
}

test "currentScript is the script itself, also around others, and null where HTML says so" {
    try expectPage(
        \\<script id=outer>const id = () => document.currentScript && document.currentScript.id;
        \\note(id()); add({ id: 'inner', text: "note(id()); queueMicrotask(() => note('micro ' + id()))" }); note(id());
        \\setTimeout(() => note('timer ' + id())); addEventListener('load', () => note('load ' + id()));
        \\const host = document.createElement('div'); document.body.append(host);
        \\host.attachShadow({ mode: 'open' }).append(Object.assign(document.createElement('script'), { text: "note('shadow ' + id())" }));</script>
    , "outer,inner,outer,shadow null,micro outer,load null");
}

test "modules import each other once and tell what is missing" {
    var host: Host = .{ .files = &.{
        .{ "one.js", "import { b } from './two.js?q'; import data from './d.json' with { type: 'json' }; import text from './t.txt' with { type: 'text' }; note(b + data.n + text); export const a = 1;" },
        .{ "two.js", "note('two'); export const b = import.meta.url;" },
        .{ "d.json", "{\"n\": 7}" },
        .{ "t.txt", "text" },
        .{ "broken.js", "import './gone.js'; note('broken');" },
    } };
    defer host.deinit();
    var engine = try host.open(
        \\<script type=module src=one.js></script><script type=module>import { a } from './one.js'; note('a' + a); note(await import('./one.js').then((m) => m.a));</script>
        \\<script type=module src=broken.js onerror="note('missing')" onload="note('no')"></script><script type=module src=a.csv onerror="note('gone')"></script>
        \\<script type=module>import 'bare';</script>
        \\<script>import('./gone.js').catch((e) => note(e.name)); import('./d.json').catch((e) => note(e.name)); import('./two.js').then((m) => note(Object.keys(m)[0]));
        \\add({ id: 'late', type: 'module', text: "note('inserted ' + document.currentScript)" }); note('end');</script>
    );
    defer engine.deinit();
    try expectLog(&engine, "end,two,https://site.example/dir/two.js?q7text,a1,1,missing,gone,Uncaught TypeError: Failed to resolve module specifier \"bare\". " ++
        "Relative references must start with either \"/\", \"./\", or \"../\".,TypeError,TypeError,two,b,inserted null");
}

test "every script that needs a broken module hears of the same error, but a missing file is asked for again" {
    var host: Host = .{ .files = &.{ .{ "bad.js", "}" }, .{ "of-bad.js", "import './bad.js';" }, .{ "bare.js", "import 'bare';" }, .{ "of-gone.js", "import './gone.js';" } } };
    defer host.deinit();
    var engine = try host.open(
        \\<script>var errors = []; addEventListener('error', (e) => errors.push(e.error));</script>
        \\<script type=module src=bad.js></script><script type=module src=of-bad.js></script><script type=module src=bad.js></script>
        \\<script type=module>note(errors.length + String(errors.every((e) => e === errors[0])) + errors[0].name);
        \\const why = (name) => import(name).catch((e) => e), same = async (name) => await why(name) === await why(name);
        \\const [a, b] = await Promise.all([why('./gone.js'), why('./gone.js')]);
        \\note([await same('./bad.js'), await same('./bare.js'), await same('bare'), await same('./gone.js'), await same('./of-gone.js'), a !== b, a.name].join(' '));</script>
    );
    defer engine.deinit();
    for (0..3) |_| _ = try engine.tickTimers(0);
    _ = try engine.evalJs("log = log.filter((text) => !text.startsWith('Uncaught'))");
    try expectLog(&engine, "3trueSyntaxError,true true false false false true TypeError");
}

test "import.meta knows the address of its module, with the fragment" {
    var host: Host = .{ .files = &.{.{ "m.js", "note(import.meta.url); note(import.meta.resolve('../x#y'));" }} };
    defer host.deinit();
    var engine = try host.open(
        \\<script type=module src=m.js#a></script><script type=module src=m.js#a></script><script type=module>await import('./m.js#b');
        \\const { resolve } = import.meta; note(resolve('https://a.example')); try { resolve('bare'); } catch (e) { note(e.name); }</script>
    );
    defer engine.deinit();
    _ = try engine.tickTimers(0);
    const m = "https://site.example/dir/m.js";
    try expectLog(&engine, m ++ "#a,https://site.example/x#y," ++ m ++ "#b,https://site.example/x#y,https://a.example/,TypeError");
}

test "the window does not wait for import()" {
    var host: Host = .{ .files = &.{.{ "late.js", "note('imported')" }} };
    defer host.deinit();
    var engine = try host.open("<script>addEventListener('load', () => note('window')); import('./late.js');</script>");
    defer engine.deinit();
    try expectLog(&engine, "window");
    try host.bring(&engine, 0);
}

test "modules and scripts with crossorigin need the consent of another origin" {
    const files = [_]File{ .{ "own", "note('own')" }, .{ "shared", "note('shared')" } };
    var host: Host = .{ .files = &files };
    defer host.deinit();
    var engine = try host.open(
        \\<script>const other = 'https://other.example/';
        \\for (const name of ['own', 'shared']) for (const given of [{}, { crossOrigin: '' }, { crossOrigin: 'use-credentials' }, { type: 'module' }])
        \\  add({ id: name[0] + Object.values(given), src: other + name, async: false, ...given });</script>
    );
    defer engine.deinit();
    try expectLog(&engine, "own,load o,error o,error ouse-credentials,error omodule,shared,load s,shared,load s,error suse-credentials,shared,load smodule");
}

test "integrity decides whether a file runs" {
    const of_x = "sha256-LXEWQrcmsEQBYnyp+6wy9chTD7GQPMTbAiWHF5IaSIE=";
    const wrong = "sha384-AAAA";
    const Case = struct { []const u8, []const u8 };
    for ([_]Case{
        .{ of_x, "ran,load a" },
        .{ "sha256-AAAA " ++ of_x ++ "?option", "ran,load a" },
        .{ "SHA256-LXEWQrcmsEQBYnyp-6wy9chTD7GQPMTbAiWHF5IaSIE=", "ran,load a" },
        .{ "md5-AAAA nonsense", "ran,load a" },
        .{ "sha256-AAAA", "error a" },
        .{ of_x ++ " " ++ wrong, "error a" },
        .{ of_x ++ "'", "error a" },
    }) |case| {
        errdefer std.debug.print("{s}\n", .{case[0]});
        var host: Host = .{ .files = &.{.{ "f", "x" }} };
        defer host.deinit();
        // The last case is the right digest of a file that another origin does not share.
        const is_other = std.mem.endsWith(u8, case[0], "'");
        const wanted = if (is_other) of_x else case[0];
        const page = try std.mem.concat(testing.allocator, u8, &.{ "<script>Object.defineProperty(window, 'x', { get() { note('ran'); } }); add({ id: 'a', src: '", if (is_other) "https://other.example/" else "", "f', integrity: '", wanted, "' });</script>" });
        defer testing.allocator.free(page);
        var engine = try host.open(page);
        defer engine.deinit();
        try expectLog(&engine, case[1]);
    }
}

/// What both kinds of listener hear of the error in `file`.
fn shownIn(comptime file: []const u8) []const u8 {
    const text = "ReferenceError: alice_9120 is not defined";
    return "Uncaught " ++ text ++ "|" ++ file ++ "|0|0|" ++ text ++ ",Uncaught " ++ text ++ "/" ++ file ++ "/0/0/" ++ text;
}

test "the page does not learn what goes wrong in a script of another origin" {
    const listen =
        \\<script>onerror = (...all) => { note(all.join('|')); };
        \\addEventListener('error', (e) => { if (e instanceof ErrorEvent) note([e.message, e.filename, e.lineno, e.colno, e.error].join('/')); });</script>
    ;
    const muted = "Script error.||0|0|,Script error.//0/0/";
    const shown = comptime shownIn("https://site.example/dir/page");
    const files = [_]File{
        .{ "secret.txt", "alice_9120" },
        .{ "shared.js", "alice_9120" },
        .{ "syntax.txt", "alice 9120" },
        .{ "timer.js", "setTimeout(() => { alice_9120; })" },
        .{ "frame.js", "requestAnimationFrame(() => { alice_9120; })" },
        .{ "listener.js", "addEventListener('x', () => { alice_9120; }); dispatchEvent(new Event('x'))" },
        .{ "handler.js", "document.body.onclick = () => { alice_9120; }; document.body.click()" },
        .{ "library.js", "var call = (f) => f()" },
    };
    const other = "https://other.example/";
    for ([_]struct { []const u8, []const u8 }{
        .{ "<script src=" ++ other ++ "secret.txt></script>", muted },
        .{ "<script async src=" ++ other ++ "secret.txt></script>", muted },
        .{ "<script defer src=" ++ other ++ "secret.txt></script>", muted },
        .{ "<script src=" ++ other ++ "syntax.txt></script>", muted },
        .{ "<script src=" ++ other ++ "timer.js></script>", muted },
        .{ "<script src=" ++ other ++ "frame.js></script>", muted },
        .{ "<script src=" ++ other ++ "listener.js></script>", muted },
        .{ "<script src=" ++ other ++ "handler.js></script>", muted },
        .{ "<script>document.body.append(Object.assign(document.createElement('script'), { src: '" ++ other ++ "secret.txt' }))</script>", muted },
        .{ "<script src=secret.txt></script>", comptime shownIn("https://site.example/dir/secret.txt") },
        .{ "<script src=timer.js></script>", comptime shownIn("https://site.example/dir/timer.js") },
        .{ "<script crossorigin src=" ++ other ++ "shared.js></script>", comptime shownIn(other ++ "shared.js") },
        .{ "<script src=" ++ other ++ "shared.js></script>", muted },
        .{ "<script src=" ++ other ++ "library.js></script><script>call(() => alice_9120)</script>", shown },
        .{ "<script src='data:text/javascript,alice_9120'></script>", comptime shownIn("data:text/javascript,alice_9120") },
    }) |case| {
        errdefer std.debug.print("{s}\n", .{case[0]});
        var host: Host = .{ .files = &files };
        defer host.deinit();
        const html = try std.mem.concat(testing.allocator, u8, &.{ listen, case[0] });
        defer testing.allocator.free(html);
        var engine = try host.open(html);
        defer engine.deinit();
        for (0..3) |_| _ = try engine.tickTimers(20);
        _ = try engine.stepAnimationFrame();
        try expectLog(&engine, case[1]);
    }
}

test "an error names the file of the script that threw it" {
    const files = [_]File{
        .{ "a.js", "nope" },
        .{ "bad.js", "let let" },
        .{ "lib.js", "var fail = () => nope, call = (f) => f(), later = async () => { await 1; nope; }" },
        .{ "m.js", "nope" },
        .{ "badm.js", "let let" },
        .{ "uses.js", "import './badm.js'" },
    };
    const base = "<script>document.head.append(Object.assign(document.createElement('base'), { href: '/lib/a.js' }))</script>";
    for ([_][2][]const u8{
        .{ "<script>nope</script>", "page" },
        .{ "<script src=a.js></script>", "dir/a.js" },
        .{ "<script src=a.js?x#y></script>", "dir/a.js?x#y" },
        .{ "<script src=bad.js></script>", "dir/bad.js" },
        .{ "<script>document.head.append(Object.assign(document.createElement('script'), { src: 'bad.js' }))</script>", "dir/bad.js" },
        .{ "<script>let let</script>", "page" },
        .{ "<script type=module src=m.js></script>", "dir/m.js" },
        .{ "<script type=module src=badm.js></script>", "dir/badm.js" },
        .{ "<script type=module src=uses.js></script>", "dir/badm.js" },
        .{ "<script type=module>nope</script>", "page" },
        .{ "<script src=lib.js></script><script>setTimeout(fail)</script>", "dir/lib.js" },
        .{ "<script src=lib.js></script><script>call(() => nope)</script>", "page" },
        .{ "<script src=lib.js></script><body onclick='nope'><script>document.body.click()</script>", "page" },
        // The address that relative ones start from is not that of a script in the markup.
        .{ base ++ "<script>nope</script><script src=a.js></script>", "page,lib/a.js" },
        .{ base ++ "<script type=module>nope</script>", "page" },
        .{ "<script src='data:text/javascript,nope'></script>", "data:text/javascript,nope" },
    }) |case| {
        errdefer std.debug.print("{s}\n", .{case[0]});
        var host: Host = .{ .files = &files };
        defer host.deinit();
        const html = try std.mem.concat(testing.allocator, u8, &.{ "<script>onerror = (_, file) => { note(file === location.href ? 'page' : file.replace('https://site.example/', '')); return true; };</script>", case[0] });
        defer testing.allocator.free(html);
        var engine = try host.open(html);
        defer engine.deinit();
        for (0..2) |_| _ = try engine.tickTimers(20);
        try expectLog(&engine, case[1]);
    }
}

test "without a loader the file in an element is still that of another origin" {
    var host: Host = .{ .with_loader = false };
    defer host.deinit();
    var engine = try host.open("<script src=https://other.example/a.js>alice_9120</script><script src=a.js>alice_9120</script>");
    defer engine.deinit();
    try expectLog(&engine, "Script error.,Uncaught ReferenceError: alice_9120 is not defined");
}

test "an error is reported before the microtasks of its script" {
    try expectPage(
        \\<script>addEventListener('error', () => queueMicrotask(() => note('second'))); addEventListener('error', () => note('handler'));</script>
        \\<script>queueMicrotask(() => note('first')); throw 1;</script><script type=module>queueMicrotask(() => note('module')); throw 2;</script>
    , "Uncaught 1,handler,first,second,module,Uncaught 2,handler,second");
}

test "a policy decides on inserted scripts too" {
    const files = [_]File{ .{ "f", "note('file')" }, .{ "m", "import './f'; note('module')" } };
    const Case = struct { []const u8, []const u8 };
    for ([_]Case{
        .{ "script-src 'nonce-n'", "with nonce,error a,error m" },
        .{ "script-src 'nonce-n' 'strict-dynamic'", "no nonce,with nonce,file,load a,file,module,load m" },
        .{ "script-src 'nonce-n' 'self'", "with nonce,file,load a,file,module,load m" },
        .{ "script-src 'nonce-n' 'unsafe-inline'", "with nonce,error a,error m" },
        .{ "script-src * 'unsafe-inline'", "no nonce,with nonce,parser,file,load a,file,module,load m" },
    }) |case| {
        const policy, const expected = case;
        var host: Host = .{ .files = &files };
        defer host.deinit();
        var engine = try host.openWith(
            \\<script nonce=n>add({ text: "note('no nonce')" }); add({ text: "note('with nonce')", nonce: 'n' }); add({ id: 'a', src: 'f' }); add({ id: 'm', src: 'm', type: 'module' });</script>
            \\<script>note('parser')</script>
        , policy);
        defer engine.deinit();
        errdefer std.debug.print("{s}\n", .{policy});
        try expectLog(&engine, expected);
    }
}

test "a script that inserts itself ends, and the page goes on" {
    var host: Host = .{ .has_stress = false };
    defer host.deinit();
    var engine = try host.open("<script>var depth = 0, again = () => { depth++; add({ text: 'again()' }); };</script>");
    defer engine.deinit();
    if (engine.evalJs("again()")) |_| {} else |_| {}
    try testing.expectEqualStrings("true", (try engine.evalJs("String(depth > 3 && depth < 100)")).string.bytes);
    _ = try engine.evalJs("log = []; add({ text: 'note(1)' })");
    try expectLog(&engine, "1");
}

test "a page that asks for files without end lets the host go on" {
    var host: Host = .{ .files = &.{.{ "f", "count++" }}, .has_stress = false };
    defer host.deinit();
    var engine = try host.open("<script>var count = 0, more = () => { add({ src: 'f?' + count }).addEventListener('load', more); }; more();</script>");
    defer engine.deinit();
    for (0..3) |_| {
        const before = (try engine.evalJs("count")).number;
        _ = try engine.tickTimers(16);
        const after = (try engine.evalJs("count")).number;
        try testing.expect(after > before and after < before + 1000);
        try testing.expectEqual(1, engine.openLoads());
    }
}

fn askAgain(self: *BrowserEngine, load: *loads.Load) anyerror!void {
    _ = try self.requestLoad(.{ .kind = .other, .node = load.node, .url = load.url, .tag = load.tag + 1, .rules = null, .finish = askAgain });
}

test "a request that follows from every request lets the host go on" {
    var host: Host = .{ .files = &.{.{ "f", "" }} };
    defer host.deinit();
    var engine = try host.open("");
    defer engine.deinit();
    _ = try engine.requestLoad(.{ .kind = .other, .node = engine.dom().root, .url = "https://site.example/f", .rules = null, .finish = askAgain });
    var last: usize = 0;
    for (0..3) |_| {
        _ = try engine.tickTimers(0);
        try testing.expectEqual(1, engine.openLoads());
        const tag = engine.state.loads.items.items[0].tag;
        try testing.expect(tag > last and tag < last + 1000);
        last = tag;
    }
}

test "a file that comes after its page has gone does not run in the next one" {
    var host: Host = .{ .files = &.{.{ "late", "note('late')" }} };
    defer host.deinit();
    var engine = try host.open("<script>add({ src: 'late', id: 'a' }); import('./late').then(() => note('imported'));</script>");
    defer engine.deinit();
    try testing.expectEqual(2, host.waiting.items.len);
    try engine.navigateHtml(page_url, start ++ "<script>add({ src: 'late', id: 'b' })</script>");
    try testing.expectEqual(3, host.waiting.items.len);
    try host.bring(&engine, 0);
    try host.bring(&engine, 1);
    try expectLog(&engine, "");
    try host.bring(&engine, 2);
    try expectLog(&engine, "late,load b");
}

test "a file whose script script has dropped still runs" {
    var host: Host = .{ .files = &.{.{ "late", "note('ran ' + document.currentScript)" }} };
    defer host.deinit();
    var engine = try host.open("<script>add({ src: 'late', id: 'a' }).remove()</script>");
    defer engine.deinit();
    _ = try engine.evalJs("for (let i = 0; i < 9; i++) ({ i }); 1");
    try host.bring(&engine, 0);
    try expectLog(&engine, "ran [object HTMLScriptElement],load a");
}

test "the properties of script elements" {
    try expectPage(
        \\<script id=p src="x y" async></script><script>
        \\const p = document.querySelector('#p'), s = document.createElement('script'), show = (...all) => note(all.join(' '));
        \\show(p.src, p.async, p.getAttribute('src')); p.async = false; show(p.async, p.hasAttribute('async'));
        \\show(s.async, s.hasAttribute('async'), s.src === '', s.defer, s.noModule, s.crossOrigin, s.nonce === '');
        \\s.async = false; show(s.async); s.async = true; show(s.async, s.getAttribute('async') === '');
        \\s.defer = s.noModule = 1; s.crossOrigin = 'x'; s.htmlFor = 'w'; s.event = 'e'; s.charset = 'c'; s.integrity = 'i'; s.referrerPolicy = 'ORIGIN'; s.nonce = 'n'; s.type = 'T';
        \\show(s.crossOrigin, s.referrerPolicy, s.type, s.nonce, s.outerHTML);
        \\s.crossOrigin = null; s.referrerPolicy = 'x'; show(s.hasAttribute('crossorigin'), s.referrerPolicy === '');
        \\s.append('a', document.createElement('b'), 'c'); show(s.text); s.text = 'd'; show(s.childNodes.length, s.textContent);
        \\show(HTMLScriptElement.supports('module'), HTMLScriptElement.supports('importmap'), 'src' in HTMLScriptElement.prototype);
        \\try { HTMLScriptElement.prototype.text; } catch (e) { show(e.name); }
        \\</script>
    , "https://site.example/dir/x%20y true x y,false false,true false true false false  true,false,true true," ++
        "anonymous origin T n <script async=\"\" nomodule=\"\" defer=\"\" crossorigin=\"x\" for=\"w\" event=\"e\" charset=\"c\" integrity=\"i\" referrerpolicy=\"ORIGIN\" type=\"T\"></script>," ++
        "false true,ac,1 d,true false true,TypeError");
}

test "without a loader the text of an element stands for its file" {
    var host: Host = .{ .with_loader = false };
    defer host.deinit();
    var engine = try host.open("<script src=a>note('host ' + document.currentScript.src)</script><script src=b onerror=\"note('none')\"></script>");
    defer engine.deinit();
    try expectLog(&engine, "host https://site.example/dir/a,none");
}

test "scripts that nothing leads to any more still run and hear of it" {
    var host: Host = .{ .files = &.{ .{ "late", "note('late ' + document.currentScript)" }, .{ "f", "note('file ' + document.currentScript)" } } };
    defer host.deinit();
    var engine = try host.open(
        \\<script id=a defer src=f></script><script id=b type=module>note('module')</script><script id=c async src=late></script>
        \\<script>
        \\for (const s of document.querySelectorAll('[id]')) { s.onload = (e) => note('load ' + e.target.id); s.remove(); }
        \\var churn = () => { for (let i = 0; i < 30; i++) document.createElement('p').id = i; };
        \\churn();
        \\</script>
    );
    defer engine.deinit();
    try expectLog(&engine, "file [object HTMLScriptElement],load a,module");
    _ = try engine.evalJs("add({ id: 'd', src: 'late' }).remove(); churn();");
    _ = try engine.tickTimers(0);
    _ = try engine.evalJs("churn()");
    try host.bring(&engine, 0);
    try host.bring(&engine, 1);
    try expectLog(&engine, "late [object HTMLScriptElement],load c,late [object HTMLScriptElement],load d");
}
