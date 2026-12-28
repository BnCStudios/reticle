//! `document.open`, `write` and `close`, while the page loads and afterwards.

const std = @import("std");
const engine_mod = @import("engine");
const input_support_mod = @import("input_support.zig");

const BrowserEngine = engine_mod.BrowserEngine;
const expectJs = input_support_mod.expectJs;
const loads = engine_mod.loads;
const recorded = @import("recorded.zig");
const testing = std.testing;

const answers = @embedFile("document_writing.txt");

const page_url = "https://site.example/dir/page";

const Host = struct {
    files: []const [2][]const u8 = &.{},

    fn load(ctx: ?*anyopaque, request: loads.Request) anyerror!loads.Reply {
        const self: *const Host = @ptrCast(@alignCast(ctx.?));
        const name = request.url[std.mem.lastIndexOfScalar(u8, request.url, '/').? + 1 ..];
        for (self.files) |file| if (std.mem.eql(u8, file[0], name)) {
            const is_sheet = std.mem.endsWith(u8, name, ".css");
            return .{ .answer = .{ .body = file[1], .headers = if (is_sheet) &.{.{ .name = "content-type", .value = "text/css" }} else &.{.{ .name = "content-type", .value = "text/javascript" }} } };
        };
        return .failed;
    }

    fn open(self: *Host, html: []const u8, policy: ?[]const u8) !BrowserEngine {
        var limits: engine_mod.EngineLimits = .{};
        limits.js.heap.stress = true;
        var engine = try BrowserEngine.init(testing.allocator, .{ .limits = limits, .loader = .{ .ctx = self, .load = load } });
        errdefer engine.deinit();
        const text = try std.mem.concat(testing.allocator, u8, &.{ "<!doctype html>", html });
        defer testing.allocator.free(text);
        try engine.navigateHtmlWithHeaders(page_url, text, .{ .content_security_policy = policy });
        return engine;
    }
};

/// The expressions make a frame and use its document and window.
const page = "<!doctype html><script>" ++ recorded.helpers ++ "</script><body>";
/// Gives them those of the page itself.
const without_frame = "<script>document.createElement = (make => (name) => name === 'iframe' ? { contentDocument: document, contentWindow: window, toString: () => '' } : make.call(document, name))(document.createElement)</script>";

test "documents take markup as in Chrome" {
    for ([_][]const u8{ page, page ++ without_frame }) |html| for (0..std.mem.count(u8, answers, "\n> ") + 1) |i| {
        var engine = try recorded.open(.{ .js = .{ .heap = .{ .stress = true } } }, html);
        defer engine.deinit();
        try testing.expectEqual(0, try recorded.replayOne(&engine, answers, i));
    };
}

test "the documents of frames take markup as in Chrome" {
    const recordings = @embedFile("frame_writing.txt");
    for (0..std.mem.count(u8, recordings, "\n> ") + 1) |i| {
        var engine = try recorded.open(.{ .js = .{ .heap = .{ .stress = true } } }, page);
        defer engine.deinit();
        try testing.expectEqual(0, try recorded.replayOne(&engine, recordings, i));
    }
}

test "frames load what is written into them, and that alone" {
    var host: Host = .{ .files = &.{.{ "other", "other" }} };
    // What Chrome logs of each is in the same place below.
    var engine = try host.open(
        \\<body><script>var log = [];
        \\const add = (change, loaded) => { const frame = document.createElement('iframe'); change(frame); frame.onload = () => log.push(loaded(frame)); document.body.append(frame); return frame };
        \\const text = (frame) => 'load ' + frame.contentDocument.body.textContent;
        \\const write = (frame) => { const doc = frame.contentDocument; doc.open(); doc.write('mine'); doc.close(); return doc };
        \\add((frame) => frame.srcdoc = '<b>1</b><script>document.write("2<i>"); parent.note = [document.URL, document.body.innerHTML.length]<\/script>3<p id=x>4</p><script>document.write(document.getElementById("x") !== null)<\/script>', (frame) => [note, frame.contentDocument.body.innerHTML.replace(/<script[^]*?<\/script>/g, '|')].join());
        \\var kept = ['src', 'srcdoc'].map((name) => { const frame = add((made) => made[name] = 'other', text), doc = write(frame); return () => frame.contentDocument === doc });
        \\</script>
    , null);
    defer engine.deinit();
    try settle(&engine);
    try expectJs(&engine, "log.join('; ')", "load mine; load mine; about:srcdoc,117,<b>1</b>|2<i>3<p id=\"x\">4</p>|true</i>");
    try expectJs(&engine, "kept.map((is) => is()).join()", "true,true");
    try expectJs(&engine, "document.readyState", "complete");
}

test "a frame whose document stays open keeps the window waiting" {
    var host: Host = .{};
    var engine = try host.open("<body><iframe></iframe><script>var log = [], open = frames[0].document; onload = () => log.push('load'); open.open(); open.write('x')</script>", null);
    defer engine.deinit();
    try settle(&engine);
    try expectJs(&engine, "log.push(document.readyState, open.readyState); open.close(); log.join()", "interactive,loading,load");
    try expectJs(&engine, "document.readyState", "complete");
    // A client hears of the page, which loads nothing now.
    try expectJs(&engine, "open.open(); open.readyState + document.readyState", "loadingcomplete");
    try testing.expect(engine.state.devtools.lifecycle.reached.get(.load) != null);
}

fn settle(engine: *BrowserEngine) !void {
    for (0..8) |_| _ = try engine.tickTimers(1);
}

const inside = "document.body.innerHTML.replace(/<script[^]*?<\\/script>/g, '|')";

test "a script writes behind itself, also within a tag, and hides what the parser has not reached" {
    var host: Host = .{};
    var engine = try host.open(
        \\<title>t</title><body class=page>1<script>
        \\var log = [document.getElementById('late')], first = document.querySelector('script');
        \\document.write('2<b>'); log.push(document.getElementById('late'), document.body.lastChild.localName, document.body.childNodes.length);
        \\document.write('3<script>log.push(document.currentScript !== first); document.write("4")<\/script>5<i ', 'title=x ');
        \\log.push(document.body.textContent.slice(-3));
        \\</script>id=in>6</i></b><p id=late>7<script>log.push(document.getElementById('late') !== null)</script>
    , null);
    defer engine.deinit();
    try expectJs(&engine, inside, "1|2<b>3|45<i title=\"x\" id=\"in\">6</i></b><p id=\"late\">7|</p>");
    try expectJs(&engine, "log[0] = log[0] !== null; log.join()", "true,,b,4,true,)45,true");
    try expectJs(&engine, "[document.readyState, document.body.className, document.title, document.scripts.length].join()", "complete,page,t,3");
}

test "what scripts did to the page before one writes stays" {
    var host: Host = .{};
    var engine = try host.open(
        \\<head><script>document.title = 'set'; var own = document.createElement('i'); document.head.append(own)</script></head>
        \\<body onclick="hits++"><p id=a>a</p><script>var hits = 0, a = document.getElementById('a'); a.textContent = 'b'; a.after(own); document.getElementById('c').append(a)</script>
        \\<script>document.write('<u>w</u>'); document.body.click()</script><div id=c>c</div>
    , null);
    defer engine.deinit();
    try expectJs(&engine, "[document.title, hits, a.textContent, a.parentNode === document.body, own.parentNode.localName, own.nextSibling === a, document.querySelectorAll('#c').length, document.querySelector('u').nextElementSibling.id].join()", "set,1,b,true,body,true,1,c");
}

test "a script with a file that is written runs when the one that writes it is done" {
    var host: Host = .{ .files = &.{ .{ "a.js", "log.push('a'); document.write('<b>a</b><script src=b.js><\\/script>c'); log.push('a end')" }, .{ "b.js", "log.push('b' + document.body.textContent.slice(-1)); document.write('b')" }, .{ "s.css", "p { color: rgb(1, 2, 3) }" } } };
    var engine = try host.open(
        \\<body><script>var log = [];</script><script>
        \\document.write('<link rel=stylesheet href=s.css><script src=a.js><\/script><p>p</p>'); log.push('first', document.querySelector('p'));
        \\document.write('more'); log.push(document.body.lastChild.localName);
        \\</script>end<script>log.push(getComputedStyle(document.querySelector('p')).color)</script>
    , null);
    defer engine.deinit();
    try expectJs(&engine, "log.join()", "first,,script,a,a end,ba,rgb(1, 2, 3)");
    try expectJs(&engine, inside, "||<link rel=\"stylesheet\" href=\"s.css\">|<b>a</b>|bc<p>p</p>moreend|");
}

test "a script that the parser waits for runs, also when it was taken out and nobody has it" {
    var host: Host = .{ .files = &.{.{ "a.js", "log.push('a', document.currentScript.isConnected, document.currentScript.parentNode.id)" }} };
    var engine = try host.open(
        \\<body><script>var log = [];
        \\document.write('<div id=d><script src=a.js><\/script>x</div>y'); document.getElementById('d').remove();
        \\for (let i = 0; i < 100; i++) document.createElement('i');
        \\</script>z
    , null);
    defer engine.deinit();
    try expectJs(&engine, "log.join()", "a,false,d");
    try expectJs(&engine, "document.body.textContent.trim().slice(-2)", "yz");
}

test "scripts that the parser does not wait for write nothing" {
    var host: Host = .{ .files = &.{.{ "w.js", "log.push(document.readyState); document.write('w'); document.close()" }} };
    var engine = try host.open("<body>x<script>var log = []</script><script defer src=w.js></script><script async src=w.js></script><script type=module src=w.js></script><script type=module>log.push('m'); document.write('w')</script>", null);
    defer engine.deinit();
    try settle(&engine);
    try expectJs(&engine, "log.length + document.body.textContent.slice(0, 1) + document.body.textContent.includes('w\\n')", "4xfalse");
    try expectJs(&engine, "document.body.childNodes.length", "6");
}

test "a page whose content is set after loading loads again" {
    var host: Host = .{ .files = &.{.{ "a.js", "log.push('a.js ' + document.body.lastChild.localName)" }} };
    var engine = try host.open("<body><p id=old onclick='log.push(1)'>old</p><script>var log = []; onload = () => log.push('old load'); addEventListener('load', () => log.push('old listener')); document.onclick = () => log.push('old click')</script>", null);
    defer engine.deinit();
    try expectJs(&engine, "log.splice(0).join()", "old load,old listener");
    _ = try engine.evalJs(
        \\var doc = document, old = document.getElementById('old'), body = document.body; old.addEventListener('click', () => log.push('old node'));
        \\log.push(document.open() === doc, document.readyState, document.childNodes.length, onload, document.onclick, body.parentNode.localName);
        \\for (const type of ['readystatechange', 'DOMContentLoaded']) document.addEventListener(type, () => log.push(type + ' ' + document.readyState));
        \\addEventListener('load', () => log.push('load ' + document.readyState));
        \\document.write('<!doctype html><title>new</title><body onpageshow="log.push(\'pageshow\')"><p>new</p><script src=a.js><\/script><b>');
        \\log.push('written'); document.write('b'); document.close(); log.push('closed'); old.click()
    );
    try settle(&engine);
    try expectJs(&engine, "log.splice(0).join()", "true,loading,0,,,html,written,closed,a.js script,readystatechange interactive,DOMContentLoaded interactive,readystatechange complete,load complete,pageshow");
    try expectJs(&engine, "[doc === document, document.title, document.body.innerHTML, document.compatMode].join()", "true,new,<p>new</p><script src=\"a.js\"></script><b>b</b>,CSS1Compat");
    _ = try engine.evalJs("document.write('again')");
    try expectJs(&engine, "document.documentElement.outerHTML + document.readyState", "<html><head></head><body>again</body></html>loading");
    try expectJs(&engine, "document.close(); document.readyState", "complete");
}

test "open and close within the scripts of the parser" {
    var host: Host = .{};
    var engine = try host.open("<body>1<script>var log = [document.open() === document]; document.write('2'); document.close(); log.push(document.readyState); document.write('3')</script>4", null);
    defer engine.deinit();
    try expectJs(&engine, inside ++ " + log.join()", "1|234true,loading");
    _ = try engine.evalJs("document.write('a<script>document.open(); document.write(1); document.close(); document.write(2); log.push(document.readyState)<\\/script>b')");
    try expectJs(&engine, inside ++ " + document.readyState + log.slice(2).join()", "a|12bcompleteloading");
}

test "a document that is opened while it loads does not end its old loading" {
    var host: Host = .{};
    var engine = try host.open("<body><script>var log = []; const state = () => log.push(document.readyState); addEventListener('load', () => log.push('old')); document.addEventListener('DOMContentLoaded', () => { document.open(); document.onreadystatechange = state; onload = () => log.push('load'); document.write('new') })</script>", null);
    defer engine.deinit();
    try settle(&engine);
    try expectJs(&engine, "document.body.textContent + document.readyState + log.join()", "newloading");
    try expectJs(&engine, "document.close(); log.join()", "interactive,complete,load");
}

test "policies hold for what is written, also those that are written" {
    var host: Host = .{ .files = &.{.{ "a.js", "log.push('file')" }} };
    const written = "<script>log.push('no')<\\/script><script nonce=n>log.push('yes')<\\/script><script src=a.js><\\/script>";
    var engine = try host.open("<body><script nonce=n>var log = []; document.write(`" ++ written ++ "<p onclick=log.push(1)>`); document.querySelector('p')?.click()</script>", "script-src 'nonce-n'");
    defer engine.deinit();
    try expectJs(&engine, "log.join()", "yes");
    var other = try host.open("<head><script nonce=n>var log = []; document.write(`<meta http-equiv=content-security-policy content=\"script-src 'nonce-n'\">" ++ written ++ "`)</script><script>log.push('late')</script><meta http-equiv=content-security-policy content=\"script-src 'none'\"><script nonce=n>log.push('later')</script>", null);
    defer other.deinit();
    try expectJs(&other, "log.join()", "yes");
    // One that a script hides in a comment does not hold.
    var hidden = try host.open("<head><script>var log = []; document.write('<!--')</script><meta http-equiv=content-security-policy content=\"script-src 'none'\">--><script>log.push(document.querySelector('meta'))</script>", null);
    defer hidden.deinit();
    try expectJs(&hidden, "log.join() + log.length", "1");
}

test "a document without a window takes markup, and one of XML does not" {
    var host: Host = .{};
    var engine = try host.open("<body><script>var ran = 0</script>", null);
    defer engine.deinit();
    try expectJs(&engine, "var d = document.implementation.createHTMLDocument('t'); d.write('<p>a<script>ran++<\\/script>'); d.write('b'); d.documentElement.outerHTML + ran", "<html><head></head><body><p>a<script>ran++</script>b</p></body></html>0");
    try expectJs(&engine, "d.close(); d.write('c'); d.body.innerHTML + (d.open() === d) + d.childNodes.length", "ctrue0");
    try expectJs(&engine, "document.body.append(new DOMParser().parseFromString('<p>x', 'text/html').body.firstChild); document.body.lastChild.textContent", "x");
    try expectJs(&engine, "['open', 'write', 'writeln', 'close'].map(name => { try { document.implementation.createDocument('', 'a')[name]('x') } catch (e) { return e.name + e.message } }).join('\\n')",
        \\InvalidStateErrorFailed to execute 'open' on 'Document': Only HTML documents support open().
        \\InvalidStateErrorFailed to execute 'write' on 'Document': Only HTML documents support write().
        \\InvalidStateErrorFailed to execute 'writeln' on 'Document': Only HTML documents support write().
        \\InvalidStateErrorFailed to execute 'close' on 'Document': Only HTML documents support close().
    );
}

test "writing counts as work, and what fails leaves a page that works" {
    var engine = try BrowserEngine.init(testing.allocator, .{ .limits = .{ .dom = .{ .max_nodes = 300 }, .js = .{} } });
    defer engine.deinit();
    try engine.navigateHtml(page_url, "<!doctype html><body>x");
    try testing.expectError(error.InstructionLimitExceeded, engine.evalJs("for (;;) document.write('')"));
    try testing.expectError(error.InstructionLimitExceeded, engine.evalJs("for (;;) document.write('aaaaaaaaaaaaaaaa')"));
    // Each write copies the text for who observes it.
    try testing.expectError(error.InstructionLimitExceeded, engine.evalJs("document.open(); document.write('a'.repeat(1 << 18)); var o = new MutationObserver(() => {}); o.observe(document, { childList: true, subtree: true }); for (let i = 0; i < 3000; i++) document.write('b')"));
    _ = engine.evalJs("o.disconnect(); document.open(); for (;;) document.write('<p>')") catch {};
    try expectJs(&engine, "document.open(); document.write('<p>fine'); document.close(); document.body.innerHTML + document.readyState", "<p>fine</p>complete");
    _ = engine.evalJs("var depth = 0; document.write('<script>function again() { depth++; document.write(\"<script>again()<\\\\/script>\") } again()<\\/script>')") catch {};
    try expectJs(&engine, "document.open(); document.write('ok'); document.close(); document.body.innerHTML + (depth > 3)", "oktrue");
}

test "running out of memory while writing leaves a page that works" {
    const html = "<!doctype html><body>1<script>document.write('2<b>3<script>document.write(\"<table>4<tr><td>5\")<\\/script></table>6')</script>7<p id=p>8";
    var fail_index: usize = 0;
    while (true) : (fail_index += 1 + fail_index / 8) {
        errdefer std.debug.print("allocation {d}\n", .{fail_index});
        var failing: testing.FailingAllocator = .init(testing.allocator, .{});
        var engine = try BrowserEngine.init(failing.allocator(), .{});
        defer engine.deinit();
        try engine.navigateHtml(page_url, "<!doctype html><body>x");
        failing.fail_index = failing.alloc_index + fail_index;
        const first = engine.navigateHtml(page_url, html);
        const second = if (first) |_| engine.evalJs("document.write('<i>a<script>document.write(1)<\\/script>b'); document.close(); 0") else |err| err;
        failing.fail_index = std.math.maxInt(usize);
        const done = if (second) |_| !failing.has_induced_failure else |_| false;
        try engine.navigateHtml(page_url, html);
        try expectJs(&engine, inside, "1|2<b>3|4<table><tbody><tr><td>5</td></tr></tbody></table>67<p id=\"p\">8</p></b>");
        if (done) break;
    }
}
