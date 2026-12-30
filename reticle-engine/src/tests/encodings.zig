//! What the encoding of a document counts for: its forms, its addresses, and the files that it loads.

const std = @import("std");
const engine_mod = @import("engine");

const BrowserEngine = engine_mod.BrowserEngine;
const loads = engine_mod.loads;
const testing = std.testing;
const allocator = testing.allocator;

const Host = struct {
    asked: std.ArrayList(u8) = .empty,
    header: [1]engine_mod.FetchHeader = undefined,

    /// By the path: the type and the bytes.
    const files = [_]struct { []const u8, []const u8, []const u8 }{
        .{ "/plain", "text/html", "<p id=t>\xb1" },
        .{ "/meta", "text/html", "<meta charset=euc-kr><p id=t>\xb0\xa1" },
        .{ "/header", "text/html;charset=koi8-r", "<meta charset=euc-kr><p id=t>\xc1" },
        .{ "/text", "text/plain", "\xb1<" },
        .{ "/json", "application/json", "\"\xc3\xa4\"" },
        .{ "/xml", "application/xhtml+xml", "<?xml version='1.0' encoding='big5'?><p xmlns='http://www.w3.org/1999/xhtml' id='t'>\xa4\x40</p>" },
        .{ "/script", "text/javascript", "file = '\xb1'" },
        .{ "/module", "text/javascript", "window.file = '\xc3\xa4'" },
        .{ "/sheet", "text/css", "#a::before { content: '\xb1' }" },
    };

    fn load(ctx: ?*anyopaque, request: loads.Request) anyerror!loads.Reply {
        const self: *Host = @ptrCast(@alignCast(ctx.?));
        const rest = request.url[std.mem.indexOfPos(u8, request.url, 8, "/").?..];
        try self.asked.print(allocator, "{s}{s}\n", .{ rest, request.body });
        for (files) |file| if (std.mem.eql(u8, file[0], rest[0 .. std.mem.indexOfScalar(u8, rest, '?') orelse rest.len])) {
            self.header = .{.{ .name = "content-type", .value = file[1] }};
            return .{ .answer = .{ .headers = &self.header, .body = file[2] } };
        };
        return .{ .answer = .{ .body = "" } };
    }

    /// Notes what `XMLHttpRequest` asks for, which gets no answer.
    fn start(ctx: ?*anyopaque, request: engine_mod.FetchRequest) anyerror!void {
        const self: *Host = @ptrCast(@alignCast(ctx.?));
        try self.asked.print(allocator, "{s}\n", .{request.url[std.mem.indexOfPos(u8, request.url, 8, "/").?..]});
    }

    /// Opens a page in Shift_JIS, runs `script` in it and compares its `out` after a while.
    fn expect(script: []const u8, expected: []const u8, asked: []const u8) !void {
        errdefer std.debug.print("{s}\n", .{script});
        for ([_]bool{ false, true }) |stress| {
            var self: Host = .{};
            defer self.asked.deinit(allocator);
            var limits: engine_mod.EngineLimits = .{};
            limits.js.heap.stress = stress;
            var engine: BrowserEngine = try .init(allocator, .{ .limits = limits, .loader = .{ .ctx = &self, .load = load }, .fetcher = .{ .ctx = &self, .start = start } });
            defer engine.deinit();
            const html = try std.mem.concat(allocator, u8, &.{ "<!doctype html><body><script>var out = ''; ", script, "</script>" });
            defer allocator.free(html);
            try engine.navigateHtmlWithHeaders("https://a.example/dir/page", html, .{ .encoding = .shift_jis });
            for (0..4) |_| _ = try engine.tickTimers(50);
            try testing.expectEqualStrings(expected, (try engine.evalJs("String(out)")).string.bytes);
            try testing.expectEqualStrings(asked, std.mem.trimEnd(u8, self.asked.items, "\n"));
        }
    }
};

test "a document says its encoding, and one without a window has UTF-8" {
    try Host.expect("out = [document.characterSet, document.charset, document.inputEncoding, new Document().characterSet, document.implementation.createHTMLDocument().characterSet]", "Shift_JIS,Shift_JIS,Shift_JIS,UTF-8,UTF-8", "");
}

test "the query of an address is in the encoding of its document" {
    const link = "const a = document.createElement('a'); a.href = ";
    try Host.expect(link ++ "'/\u{3042}?\u{3042}\\t\u{2603}#\u{3042}'; out = a.href", "https://a.example/%E3%81%82?%82%A0%26%239731%3B#%E3%81%82", "");
    try Host.expect(link ++ "'?a=b%41'; out = a.search", "?a=b%41", "");
    // Not so where no server is asked, nor for what script makes itself.
    try Host.expect(link ++ "'foo:bar?\u{3042}'; out = a.href", "foo:bar?%E3%81%82", "");
    try Host.expect("out = new URL('?a=\u{3042}', location).search", "?a=%E3%81%82", "");
    try Host.expect("const a = document.implementation.createHTMLDocument().createElement('a'); a.href = 'http://b/?\u{3042}'; out = a.search", "?%E3%81%82", "");
    try Host.expect("const x = new XMLHttpRequest(); x.open('GET', '/x?\u{3042}'); x.send()", "", "/x?%82%A0");
    try Host.expect("const i = document.createElement('iframe'); i.src = '/x?\u{3042}'; document.body.append(i)", "", "/x?%82%A0");
}

test "a form is sent in the encoding of its document unless it says another" {
    const form = "const send = (attributes, value) => { const i = document.createElement('iframe'); i.name = 'f'; document.body.append(i); const f = document.createElement('form'); f.action = '/x'; f.target = 'f'; Object.assign(f, attributes); f.innerHTML = '<input name=a><input type=hidden name=_charset_>'; f.firstChild.value = value; document.body.append(f); f.submit() };";
    try Host.expect(form ++ "send({}, '\u{3042}\u{2603}\u{ff71}')", "", "/x?a=%82%A0%26%239731%3B%B1&_charset_=Shift_JIS");
    try Host.expect(form ++ "send({acceptCharset: 'nothing euc-kr'}, '\u{ac00}')", "", "/x?a=%B0%A1&_charset_=EUC-KR");
    try Host.expect(form ++ "send({method: 'post'}, '\u{3042}')", "", "/xa=%82%A0&_charset_=Shift_JIS");
}

test "the document of a frame is read as its server, its start or the document around it says" {
    const show = "const i = document.createElement('iframe'); i.onload = () => { const d = i.contentDocument; out = d.characterSet + ' ' + d.documentElement.textContent }; ";
    for ([_][3][]const u8{
        .{ "i.src = '/plain'", "Shift_JIS \u{ff71}", "/plain" },
        .{ "i.src = '/meta'", "EUC-KR \u{ac00}", "/meta" },
        .{ "i.src = '/header'", "KOI8-R \u{430}", "/header" },
        .{ "i.src = '/text'", "Shift_JIS \u{ff71}<", "/text" },
        .{ "i.src = '/json'", "UTF-8 \"\u{e4}\"", "/json" },
        .{ "i.src = '/xml'", "Big5 \u{4e00}", "/xml" },
        .{ "i.srcdoc = '\u{3042}'", "UTF-8 \u{3042}", "" },
    }) |case| {
        const script = try std.mem.concat(allocator, u8, &.{ show, case[0], "; document.body.append(i)" });
        defer allocator.free(script);
        try Host.expect(script, case[1], case[2]);
    }
    // Another origin does not get the encoding of this one.
    try Host.expect("const i = document.createElement('iframe'); i.sandbox = 'allow-scripts'; i.src = 'data:text/html,<script>parent.postMessage(document.characterSet, \"*\")<\\/script>'; onmessage = e => { out = e.data }; document.body.append(i)", "windows-1252", "");
}

test "scripts and sheets are read as they say, else as their document" {
    const add = "const add = (name, attributes, after) => { const e = document.createElement(name); Object.assign(e, attributes); e.onload = after; document.head.append(e) };";
    try Host.expect(add ++ "add('script', {src: '/script'}, () => { out = file })", "\u{ff71}", "/script");
    try Host.expect(add ++ "add('script', {src: '/script', charset: 'koi8-r'}, () => { out = file })", "\u{2560}", "/script");
    try Host.expect(add ++ "add('script', {src: '/module', type: 'module'}, () => { out = file })", "\u{e4}", "/module");
    try Host.expect(add ++ "add('link', {rel: 'stylesheet', href: '/sheet'}, () => { out = document.styleSheets[0].cssRules[0].style.content })", "\"\u{ff71}\"", "/sheet");
}

test "TextDecoder reads every encoding, in pieces too" {
    const decode = "const d = (label, bytes, options) => new TextDecoder(label, options).decode(new Uint8Array(bytes)); const name = f => { try { return f() } catch (e) { return e.name } };";
    for ([_][2][]const u8{
        .{ "out = d('sjis', [0x82, 0xa0]) + d(' EUC-KR\\n', [0xb0, 0xa1]) + d('latin1', [0x80])", "\u{3042}\u{ac00}\u{20ac}" },
        .{ "out = [new TextDecoder('ms_kanji').encoding, new TextDecoder().encoding, new TextDecoder('utf-16').encoding]", "shift_jis,utf-8,utf-16le" },
        .{ "out = ['replacement', 'iso-2022-kr', 'x', ''].map(l => name(() => new TextDecoder(l)))", "RangeError,RangeError,RangeError,RangeError" },
        .{ "out = name(() => d('sjis', [0x82], {fatal: true})) + d('sjis', [0x82])", "TypeError\u{fffd}" },
        .{ "const t = new TextDecoder('sjis'); out = t.decode(new Uint8Array([0x61, 0x82]), {stream: true}) + '|' + t.decode(new Uint8Array([0xa0]), {stream: true}) + '|' + t.decode()", "a|\u{3042}|" },
        .{ "const t = new TextDecoder(); t.decode(new Uint8Array([0xc9]), {stream: true}); out = t.decode() + t.decode()", "\u{fffd}" },
        // One mark at the start is none, however it comes.
        .{ "const t = new TextDecoder(); out = [0xef, 0xbb, 0xbf, 0xef, 0xbb, 0xbf, 0x61].map(b => t.decode(new Uint8Array([b]), {stream: true})).join('') + t.decode(new Uint8Array([0x62])) + t.decode(new Uint8Array([0xef, 0xbb, 0xbf]))", "\u{feff}ab" },
        .{ "out = d('utf-16be', [0xfe, 0xff, 0, 0x61], {ignoreBOM: true}) + d('utf-16be', [0xfe, 0xff, 0, 0x61]) + d('utf-16le', [0xfe, 0xff])", "\u{feff}aa\u{fffe}" },
        .{ "out = [name(() => new TextDecoder('utf-8', 1)), name(() => new TextDecoder().decode(1)), new TextDecoder('utf-8', null).decode(undefined, null)]", "TypeError,TypeError," },
        .{ "const b = new Uint8Array(9).fill(42); out = '<' + new TextDecoder().decode(b, {get stream() { b.buffer.transfer(0); return false }}) + '>'", "<>" },
    }) |case| {
        const script = try std.mem.concat(allocator, u8, &.{ decode, case[0] });
        defer allocator.free(script);
        try Host.expect(script, case[1], "");
    }
}

test "the encoding stays when the user goes back to a document or loads it again" {
    var engine: BrowserEngine = try .init(allocator, .{});
    defer engine.deinit();
    try engine.navigateHtmlWithHeaders("https://a.example/1", "<p>1", .{ .encoding = .big5 });
    try engine.navigateHtmlWithHeaders("https://a.example/2", "<p>2", .{ .encoding = .koi8r });
    try testing.expect(try engine.reload());
    try testing.expectEqualStrings("KOI8-R", (try engine.evalJs("document.characterSet")).string.bytes);
    try testing.expect(try engine.back());
    try testing.expectEqualStrings("Big5", (try engine.evalJs("document.characterSet")).string.bytes);
}

test "a search finds all elements of a large document" {
    var engine: BrowserEngine = try .init(allocator, .{});
    defer engine.deinit();
    try engine.navigateHtml("https://a.example/", "<!doctype html><body><script>document.body.append(...Array.from({length: 10}, () => { const d = document.createElement('div'); d.innerHTML = '<i></i><b></b>'.repeat(500); return d }))</script>");
    try testing.expectEqualStrings("5000 5000 5000 10011", (try engine.evalJs("[document.querySelectorAll('i').length, document.querySelectorAll('i + b').length, document.getElementsByTagName('i').length, document.body.querySelectorAll('*').length].join(' ')")).string.bytes);
}
