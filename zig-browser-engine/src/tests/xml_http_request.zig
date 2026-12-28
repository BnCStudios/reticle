//! `XMLHttpRequest`: what Chrome says without a network, and what goes to the host and comes from it.

const std = @import("std");
const engine_mod = @import("engine");
const input_support_mod = @import("input_support.zig");
const recorded_mod = @import("recorded.zig");
const Network = @import("hosted_fetch.zig").Network;

const BrowserEngine = engine_mod.BrowserEngine;
const H = engine_mod.FetchHeader;
const expectJs = input_support_mod.expectJs;
const testing = std.testing;

/// Makes requests that write down in `out` what happens to them.
pub const helpers =
    \\const ask = (method, url, body, change) => {
    \\  const x = new XMLHttpRequest();
    \\  for (const t of ['loadstart', 'progress', 'abort', 'error', 'load', 'timeout', 'loadend']) {
    \\    x['on' + t] = (e) => { out += t + e.loaded + '/' + e.total + ' ' };
    \\    if (body) x.upload['on' + t] = (e) => { out += 'up-' + t + e.loaded + '/' + e.total + ' ' };
    \\  }
    \\  x.onreadystatechange = () => { out += x.readyState + ' ' };
    \\  x.open(method, url);
    \\  if (change) change(x);
    \\  x.send(body);
    \\  return x;
    \\};
;

pub fn open(network: *Network) !BrowserEngine {
    var engine = try network.open(testing.allocator);
    errdefer engine.deinit();
    _ = try engine.evalJs(helpers);
    return engine;
}

pub fn run(engine: *BrowserEngine, script: []const u8) !void {
    _ = try engine.evalJs("out = ''");
    _ = try engine.evalJs(script);
}

test "requests without a network answer as in Chrome" {
    var limits: engine_mod.EngineLimits = .{};
    limits.js.heap.stress = true;
    var engine = try recorded_mod.open(limits, recorded_mod.page);
    defer engine.deinit();
    try testing.expectEqual(0, try recorded_mod.replay(&engine, @embedFile("xml_http_request.txt"), 1));
}

test "a request tells what it sends and gets" {
    var network: Network = .{};
    defer network.deinit();
    var engine = try open(&network);
    defer engine.deinit();
    _ = try engine.setCookieHeader("https://site.example/", "k=v; Path=/", true);

    try run(&engine, "var x = ask('post', '../a?b#c', 'aä', (x) => { x.setRequestHeader('X-One', '1'); x.setRequestHeader('x-one', ' 2 '); x.setRequestHeader('Cookie', 'no') })");
    try network.expectLast("POST https://site.example/a?b|x-one=1, 2|content-type=text/plain;charset=UTF-8|accept=*/*|origin=https://site.example|cookie=k=v|aä");
    try expectJs(&engine, "out + x.status", "1 loadstart0/0 up-loadstart0/3 0");
    try network.answer(&engine, .{ .status = 404, .status_text = "Gone", .body = "{\"a\":1}", .headers = &[_]H{
        .{ .name = "Content-Length", .value = "7" }, .{ .name = "X-B", .value = " 1" }, .{ .name = "a", .value = "\xe4" }, .{ .name = "x-b", .value = "2" }, .{ .name = "Set-Cookie", .value = "n=w" },
    } });
    try expectJs(&engine, "out", "1 loadstart0/0 up-loadstart0/3 up-progress3/3 up-load3/3 up-loadend3/3 2 3 progress7/7 4 load7/7 loadend7/7 ");
    try expectJs(&engine, "[x.status, x.statusText, x.responseURL, x.responseText, x.getResponseHeader('X-b')].join('|')", "404|Gone|https://site.example/a?b|{\"a\":1}|1, 2");
    try expectJs(&engine, "JSON.stringify(x.getAllResponseHeaders())", "\"a: ä\\r\\ncontent-length: 7\\r\\nx-b: 1, 2\\r\\n\"");

    // Nothing listens to the upload, and nothing comes.
    try run(&engine, "ask('GET', '/b', undefined, (x) => { x.setRequestHeader('Accept', 'a/b') })");
    try network.expectLast("GET https://site.example/b|accept=a/b|cookie=k=v; n=w");
    try network.answer(&engine, .{ .status = 200 });
    try expectJs(&engine, "out", "1 loadstart0/0 2 progress0/0 4 load0/0 loadend0/0 ");
    try run(&engine, "ask('GET', '/b')");
    try network.answer(&engine, null);
    try expectJs(&engine, "out", "1 loadstart0/0 4 error0/0 loadend0/0 ");
}

test "bodies say what they are" {
    var network: Network = .{};
    defer network.deinit();
    var engine = try open(&network);
    defer engine.deinit();
    for ([_][2][]const u8{
        .{ "new URLSearchParams({ a: 'b c' })", "content-type=application/x-www-form-urlencoded;charset=UTF-8|accept=*/*|origin=https://site.example|a=b+c" },
        .{ "new Uint8Array([65, 66, 67]).subarray(1)", "accept=*/*|origin=https://site.example|BC" },
        .{ "new DOMParser().parseFromString('<p>1', 'text/html')", "content-type=text/html;charset=UTF-8|accept=*/*|origin=https://site.example|<html><head></head><body><p>1</p></body></html>" },
        .{ "{ toString: () => 7 }", "content-type=text/plain;charset=UTF-8|accept=*/*|origin=https://site.example|7" },
        .{ "'a', (x) => x.setRequestHeader('Content-Type', 'a/b; charset=latin1;c=d')", "content-type=a/b;charset=UTF-8;c=d|accept=*/*|origin=https://site.example|a" },
        .{ "'a', (x) => x.setRequestHeader('Content-Type', 'a/b;  charset=utf-8')", "content-type=a/b;  charset=utf-8|accept=*/*|origin=https://site.example|a" },
        .{ "null", "accept=*/*|origin=https://site.example" },
    }) |case| {
        const script = try std.mem.concat(testing.allocator, u8, &.{ "ask('PUT', '/a', ", case[0], ")" });
        defer testing.allocator.free(script);
        _ = try engine.evalJs(script);
        const expected = try std.mem.concat(testing.allocator, u8, &.{ "PUT https://site.example/a|", case[1] });
        defer testing.allocator.free(expected);
        try network.expectLast(expected);
    }
}

test "an answer becomes what the page asked for" {
    var network: Network = .{};
    defer network.deinit();
    var engine = try open(&network);
    defer engine.deinit();
    const Case = struct { []const u8, []const u8, []const u8, []const u8, []const u8 };
    for ([_]Case{
        .{ "json", "", "\xef\xbb\xbf{\"a\":[1]}", "'' + x.response.a[0] + (x.response === x.response)", "1true" },
        .{ "json", "", "{", "x.response", "null" },
        .{ "arraybuffer", "", "\xff\x00a", "new Uint8Array(x.response).join() + (x.response === x.response)", "255,0,97true" },
        .{ "document", "text/html", "<title>\xc3\xa4</title><script>out += 'ran'</script>", "[x.response.title, x.responseXML === x.response, x.response.URL, x.response.defaultView, out.includes('ran')].join()", "ä,true,https://site.example/a,,false" },
        .{ "document", "text/html", "<meta charset=windows-1252><p>\xe4", "x.response.body.textContent", "ä" },
        .{ "document", "text/html;charset=utf-8", "<meta charset=windows-1252><p>\xc3\xa4", "x.response.body.textContent", "ä" },
        .{ "document", "text/plain", "<p>1", "x.response", "null" },
        .{ "", "text/plain;charset=ISO-8859-1", "\xe4", "x.response + x.responseXML", "änull" },
        .{ "text", "", "\xe4", "x.response", "\u{fffd}" },
    }) |case| {
        const script = try std.fmt.allocPrint(testing.allocator, "var x = ask('GET', '/a', null, (x) => {{ x.responseType = '{s}' }})", .{case[0]});
        defer testing.allocator.free(script);
        _ = try engine.evalJs(script);
        try expectJs(&engine, "x.response || 'none'", "none");
        try network.answer(&engine, .{ .status = 200, .headers = &[_]H{.{ .name = "Content-Type", .value = case[1] }}, .body = case[2] });
        errdefer std.debug.print("{s} {s}\n", .{ case[0], case[2] });
        const read = try std.mem.concat(testing.allocator, u8, &.{ "String(", case[3], ")" });
        defer testing.allocator.free(read);
        try expectJs(&engine, read, case[4]);
    }
}

test "an answer of XML becomes a document, or nothing when it is not well-formed" {
    var network: Network = .{};
    defer network.deinit();
    var engine = try open(&network);
    defer engine.deinit();
    _ = try engine.evalJs("const told = (d) => d ? [d.constructor.name, d.contentType, d.URL, d.readyState, d.compatMode, d.defaultView, d.baseURI === d.URL, d.documentElement.textContent].join() : String(d); 1");
    const start = "XMLDocument,";
    const end = ",https://site.example/a,complete,CSS1Compat,,true,";
    // The answers of Chrome 158: Content-Type, `overrideMimeType`, the text and what comes of it.
    for ([_]struct { []const u8, []const u8, []const u8, []const u8 }{
        .{ "application/xml", "", "<a>\xc3\xa4</a>", start ++ "application/xml" ++ end ++ "ä" },
        .{ "text/xml", "", "<a>1</a>", start ++ "text/xml" ++ end ++ "1" },
        .{ "application/xhtml+xml", "", "<a>1</a>", start ++ "application/xhtml+xml" ++ end ++ "1" },
        .{ "image/svg+xml", "", "<a>1</a>", start ++ "image/svg+xml" ++ end ++ "1" },
        .{ "application/foo+xml;charset=utf-8", "", "<a>1</a>", start ++ "application/foo+xml" ++ end ++ "1" },
        .{ "", "", "<a>1</a>", start ++ "text/xml" ++ end ++ "1" },
        .{ "bogus", "", "<a>1</a>", start ++ "text/xml" ++ end ++ "1" },
        .{ "text/xsl", "", "<a>1</a>", "null" },
        .{ "text/plain", "", "<a>1</a>", "null" },
        .{ "text/plain", "text/xml", "<a>1</a>", start ++ "text/xml" ++ end ++ "1" },
        .{ "text/html", "application/xhtml+xml", "<a>1</a>", start ++ "application/xhtml+xml" ++ end ++ "1" },
        .{ "application/xml", "text/plain", "<a>1</a>", "null" },
        .{ "application/xml", "nonsense", "<a>1</a>", "null" },
        .{ "application/xml", "", "", "null" },
        .{ "application/xml", "", "<a>", "null" },
        .{ "application/xml", "", "<a>&undefined;</a>", "null" },
        .{ "application/xml", "", " <?xml version=\"1.0\"?><a/>", "null" },
        .{ "application/xml", "", "\xef\xbb\xbf<a>1</a>", start ++ "application/xml" ++ end ++ "1" },
        .{ "application/xml", "", "<a>\xff\xfe</a>", start ++ "application/xml" ++ end ++ "\u{fffd}\u{fffd}" },
        .{ "application/xml", "", "\xff\xfe<\x00a\x00>\x00\xe9\x00<\x00/\x00a\x00>\x00", start ++ "application/xml" ++ end ++ "é" },
        .{ "application/xml", "", "<?xml version=\"1.0\" encoding=\"windows-1252\"?><a>\xe4</a>", start ++ "application/xml" ++ end ++ "ä" },
        .{ "application/xml", "", "<?xml version=\"1.0\" encoding=\"nonsense\"?><a>1</a>", start ++ "application/xml" ++ end ++ "1" },
        .{ "application/xml;charset=windows-1252", "", "<?xml version=\"1.0\" encoding=\"utf-8\"?><a>\xc3\xa4</a>", start ++ "application/xml" ++ end ++ "Ã¤" },
        .{ "text/plain", "text/xml;charset=windows-1252", "<a>\xe4</a>", start ++ "text/xml" ++ end ++ "ä" },
    }) |case| for ([_][]const u8{ "", "document" }) |kind| {
        errdefer std.debug.print("'{s}' {s} {s} {s}\n", .{ kind, case[0], case[1], case[2] });
        const script = try std.fmt.allocPrint(testing.allocator, "var x = ask('GET', '/a', null, (x) => {{ x.responseType = '{s}'; if ('{s}') x.overrideMimeType('{s}') }})", .{ kind, case[1], case[1] });
        defer testing.allocator.free(script);
        _ = try engine.evalJs(script);
        const headers = [_]H{.{ .name = "Content-Type", .value = case[0] }};
        try network.answer(&engine, .{ .status = 200, .headers = if (case[0].len == 0) &.{} else &headers, .body = case[2] });
        try expectJs(&engine, "told(x.responseXML)", case[3]);
        try expectJs(&engine, "String(x.responseXML === x.responseXML && (x.responseType === '' || x.response === x.responseXML))", "true");
    };
}

test "the document in an answer has the address with its fragment" {
    var network: Network = .{};
    defer network.deinit();
    var engine = try open(&network);
    defer engine.deinit();
    for ([_][]const u8{ "text/html", "text/xml" }) |kind| {
        _ = try engine.evalJs("var x = ask('GET', '/a#b', null, (x) => { x.responseType = 'document' })");
        try network.answer(&engine, .{ .status = 200, .headers = &[_]H{.{ .name = "Content-Type", .value = kind }}, .body = "<a>1</a>" });
        try expectJs(&engine, "[x.responseURL, x.response.URL].join()", "https://site.example/a,https://site.example/a#b");
    }
}

test "nothing in an answer of XML runs or is loaded, and script pays for it" {
    var limits: engine_mod.EngineLimits = .{};
    limits.js.max_instructions = 300_000;
    var network: Network = .{};
    defer network.deinit();
    var engine = try network.openWith(testing.allocator, limits);
    defer engine.deinit();
    _ = try engine.evalJs(helpers);
    const Answer = struct {
        fn give(net: *Network, to: *BrowserEngine, text: []const u8) !void {
            _ = try to.evalJs("out = ''; var x = ask('GET', '/a', null, (x) => { x.responseType = 'document' })");
            try net.answer(to, .{ .status = 200, .headers = &[_]H{.{ .name = "Content-Type", .value = "application/xhtml+xml" }}, .body = text });
        }
    };
    try Answer.give(&network, &engine, "<html xmlns='http://www.w3.org/1999/xhtml'><head><title>T</title><script>out += 'ran'</script></head><body id='named'><img src='x' onerror='out += 1'/></body></html>");
    try expectJs(&engine, "[x.response.title, x.response.body.id, x.response.scripts.length, typeof named, out.includes('ran')].join()", "T,named,1,undefined,false");
    try testing.expectEqual(0, engine.openFetches());

    // It pays for what entities stand for, also when nothing comes of it.
    const start = comptime "<!DOCTYPE a [<!ENTITY b '" ++ times("x", 2000) ++ "'><!ENTITY c '" ++ times("&b;", 20) ++ "'>]><a>" ++ times("&c;", 20);
    for ([_][2][]const u8{ .{ start ++ "</a>", "800000" }, .{ start ++ "</b>", "null" } }) |case| {
        try Answer.give(&network, &engine, case[0]);
        try expectJs(&engine, "var y = x; String(x.response && x.response.documentElement.firstChild.length)", case[1]);
        try expectJs(&engine, "String(x.response && x.response.documentElement.firstChild.length)", case[1]);
        try Answer.give(&network, &engine, case[0]);
        _ = try engine.evalJs("y = x; 1");
        try Answer.give(&network, &engine, case[0]);
        try testing.expectError(error.InstructionLimitExceeded, engine.evalJs("y.response, x.response"));
    }
}

fn times(comptime text: []const u8, comptime count: usize) []const u8 {
    const all: [count][text.len]u8 = @splat(text[0..text.len].*);
    return @ptrCast(&all);
}

test "a request ends when its time is over, when the page aborts it or opens it again" {
    var network: Network = .{};
    defer network.deinit();
    var engine = try open(&network);
    defer engine.deinit();
    try run(&engine, "var x = ask('GET', '/a', null, (x) => { x.timeout = 100 })");
    _ = try engine.tickTimers(99);
    try expectJs(&engine, "out", "1 loadstart0/0 ");
    _ = try engine.tickTimers(1);
    try expectJs(&engine, "out + x.status", "1 loadstart0/0 4 timeout0/0 loadend0/0 0");
    try testing.expectEqual(1, network.cancelled);
    // It counts from `send`, and can still be changed.
    try run(&engine, "x = ask('GET', '/a')");
    _ = try engine.tickTimers(50);
    _ = try engine.evalJs("x.timeout = 20");
    _ = try engine.tickTimers(0);
    try expectJs(&engine, "out", "1 loadstart0/0 4 timeout0/0 loadend0/0 ");

    try run(&engine, "x = ask('POST', '/a', 'b'); x.abort(); out += x.readyState");
    try expectJs(&engine, "out", "1 loadstart0/0 up-loadstart0/1 4 up-abort0/0 up-loadend0/0 abort0/0 loadend0/0 0");
    try testing.expectEqual(0, engine.openFetches());
    try run(&engine, "x = ask('GET', '/a'); x.open('GET', '/b')");
    try testing.expectEqual(0, engine.openFetches());
    try expectJs(&engine, "out", "1 loadstart0/0 ");

    // Listeners that open or abort it end what goes on.
    for ([_][2][]const u8{
        .{ "x.onreadystatechange = () => { out += x.readyState + ' '; if (x.readyState === 2) x.abort() }", "1 loadstart0/0 2 4 abort0/0 loadend0/0 0" },
        .{ "x.onreadystatechange = () => { out += x.readyState + ' '; if (x.readyState === 3) { x.onreadystatechange = null; x.open('GET', '/b') } }", "1 loadstart0/0 2 3 1" },
        .{ "x.onload = () => { out += 'again '; x.onload = null; x.open('GET', '/b'); x.send() }", "1 loadstart0/0 2 3 progress1/0 4 again 1 loadstart0/0 1" },
        .{ "x.onprogress = () => x.abort()", "1 loadstart0/0 2 3 4 abort0/0 loadend0/0 0" },
    }) |case| {
        try run(&engine, "x = ask('GET', '/a')");
        _ = try engine.evalJs(case[0]);
        try network.answer(&engine, .{ .status = 200, .body = "a" });
        try expectJs(&engine, "out + x.readyState", case[1]);
        _ = try engine.evalJs("x.abort()");
    }
    try run(&engine, "x = new XMLHttpRequest(); x.onloadstart = () => x.abort(); x.onloadend = () => { out += 'end' }; x.open('GET', '/never'); x.send(); out += x.readyState");
    try expectJs(&engine, "out", "end0");
    try testing.expectEqual(0, engine.openFetches());
}

test "another origin has to agree" {
    var network: Network = .{};
    defer network.deinit();
    var engine = try open(&network);
    defer engine.deinit();
    const shared = [_]H{ .{ .name = "Access-Control-Allow-Origin", .value = "https://site.example" }, .{ .name = "X-A", .value = "1" } };
    try run(&engine, "var x = ask('GET', 'https://other.test/a')");
    try network.answer(&engine, .{ .status = 200, .headers = &.{.{ .name = "X-A", .value = "1" }}, .body = "secret" });
    try expectJs(&engine, "out + [x.status, x.responseURL, x.responseText, x.getAllResponseHeaders()].join()", "1 loadstart0/0 4 error0/0 loadend0/0 0,,,");
    try run(&engine, "x = ask('GET', 'https://other.test/a')");
    try network.answer(&engine, .{ .status = 200, .headers = &shared, .body = "told" });
    try expectJs(&engine, "x.responseText + x.getResponseHeader('x-a') + x.getAllResponseHeaders()", "toldnull");
    try run(&engine, "x = ask('GET', 'https://other.test/a', null, (x) => { x.withCredentials = true })");
    try network.answer(&engine, .{ .status = 200, .headers = &shared, .body = "secret" });
    try expectJs(&engine, "x.status + x.responseText", "0");

    // Whoever listens to the upload learns more than a form could, so the server is asked first.
    try run(&engine, "x = ask('POST', 'https://other.test/a', 'b')");
    try network.expectLast("OPTIONS https://other.test/a|accept=*/*|access-control-request-method=POST|origin=https://site.example");
    try network.answer(&engine, .{ .status = 200, .headers = &shared });
    try network.expectLast("POST https://other.test/a|content-type=text/plain;charset=UTF-8|accept=*/*|origin=https://site.example|b");
}

test "the policies of the page hold for requests" {
    var network: Network = .{};
    defer network.deinit();
    var engine = try network.open(testing.allocator);
    defer engine.deinit();
    try engine.navigateHtml("https://site.example/", "<!doctype html><meta http-equiv=Content-Security-Policy content=\"connect-src 'self'\"><script>" ++ helpers ++ "var out = ''; ask('GET', 'https://other.test/a'); ask('GET', 'http://127.0.0.1/')</script>");
    try testing.expectEqual(0, network.asked.items.len);
    _ = try engine.tickTimers(0);
    try expectJs(&engine, "out", "1 loadstart0/0 1 loadstart0/0 4 error0/0 loadend0/0 4 error0/0 loadend0/0 ");
}

/// Answers what a page waits for.
const Files = struct {
    asked: [4]struct { kind: engine_mod.loads.Kind, cors: engine_mod.loads.Cors } = undefined,
    count: usize = 0,

    fn load(ctx: ?*anyopaque, request: engine_mod.loads.Request) anyerror!engine_mod.loads.Reply {
        const self: *Files = @ptrCast(@alignCast(ctx.?));
        self.asked[self.count] = .{ .kind = request.kind, .cors = request.cors };
        self.count += 1;
        if (!request.is_blocking or std.mem.endsWith(u8, request.url, "/missing")) return .failed;
        return .{ .answer = .{ .status = 203, .body = "file", .headers = &.{.{ .name = "content-length", .value = "4" }} } };
    }
};

test "a page can wait for a file" {
    var files: Files = .{};
    var engine = try BrowserEngine.init(testing.allocator, .{ .loader = .{ .ctx = &files, .load = Files.load } });
    defer engine.deinit();
    try engine.navigateHtml("https://site.example/", "<!doctype html><meta http-equiv=Content-Security-Policy content=\"connect-src 'self'\"><script>" ++
        \\const get = (url, method = 'GET') => { let seen = ''; const x = new XMLHttpRequest();
        \\  x.onreadystatechange = () => { seen += x.readyState }; x.onprogress = x.onloadstart = () => { seen += 'no' };
        \\  x.onload = x.onloadend = (e) => { seen += e.type + e.loaded + '/' + e.total }; x.open(method, url, false);
        \\  try { x.send() } catch (e) { seen += e.name + x.readyState } return seen + x.status + x.statusText + x.responseText };
        \\var out = [get('/a'), get('/missing'), get('https://other.test/a'), get('/a', 'DELETE')].join(' ');
    ++ "</script>");
    try expectJs(&engine, "out", "14load4/4loadend4/4203Non-Authoritative Informationfile 1NetworkError40 1NetworkError40 1NetworkError40");
    try testing.expectEqual(2, files.count);
    try testing.expectEqual(.anonymous, files.asked[0].cors);
}

test "a request belongs to the window that made it" {
    var network: Network = .{};
    defer network.deinit();
    var engine = try open(&network);
    defer engine.deinit();
    try run(&engine, "var f = document.createElement('iframe'); document.body.append(f); var w = f.contentWindow, x = new w.XMLHttpRequest(); x.onload = (e) => { out += [x instanceof w.XMLHttpRequest, x instanceof XMLHttpRequest, e instanceof w.ProgressEvent, x.responseURL, x.response].join() }; x.open('GET', 'a'); x.send()");
    try network.expectLast("GET https://site.example/dir/a|accept=*/*");
    try network.answer(&engine, .{ .status = 200, .body = "b" });
    try expectJs(&engine, "out", "true,false,true,https://site.example/dir/a,b");
    // Nobody hears of it once the frame is gone.
    try run(&engine, "x.open('GET', '/c'); x.onerror = x.onabort = x.onloadend = x.onload; x.send(); f.remove()");
    try testing.expectEqual(0, engine.openFetches());
    try network.answer(&engine, .{ .status = 200, .body = "b" });
    try expectJs(&engine, "out", "");
    try expectJs(&engine, "x = [() => x.send(), () => x.open('GET', '/d')].map((go) => { try { go() } catch (e) { return e instanceof w.DOMException && e.name } }).join()", "InvalidStateError,InvalidStateError");
    try testing.expectEqual(0, engine.openFetches());
}

test "a request without memory leaves the page usable" {
    const Scenario = struct {
        fn run(engine: *BrowserEngine) !void {
            _ = try engine.evalJs("var x = new XMLHttpRequest(); x.upload.onload = x.onload = () => {}; x.open('POST', '/a'); x.setRequestHeader('a', 'b'); x.setRequestHeader('a', 'b'); x.send('c')");
            try engine.finishFetch(engine.state.fetch.next_open_id - 1, .{ .status = 200, .headers = &.{.{ .name = "content-type", .value = "text/html" }}, .body = "<p>1" });
            _ = try engine.tickTimers(0);
            _ = try engine.evalJs("x.responseText + x.getAllResponseHeaders(); x.open('GET', '/a'); x.responseType = 'document'; x.send(); x.abort()");
        }
    };
    var fail_index: usize = 0;
    while (true) : (fail_index += 1 + fail_index / 16) {
        errdefer std.debug.print("allocation {d}\n", .{fail_index});
        var network: Network = .{};
        defer network.deinit();
        var failing: testing.FailingAllocator = .init(testing.allocator, .{});
        var engine = try network.open(failing.allocator());
        defer engine.deinit();
        failing.fail_index = failing.alloc_index + fail_index;
        const result = Scenario.run(&engine);
        failing.fail_index = std.math.maxInt(usize);
        const done = if (result) |_| !failing.has_induced_failure else |_| false;
        try expectJs(&engine, "x = new XMLHttpRequest(); x.open('GET', 'data:,fine', false); x.send(); x.responseText", "fine");
        if (done) break;
    }
}
