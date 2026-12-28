const std = @import("std");
const web_tests = @import("web_tests");
const Fixture = @import("fixture.zig").Fixture;

const testing = std.testing;
const plan = web_tests.plan;
const reference = web_tests.reference;
const respond = web_tests.respond;
const results = web_tests.results;
const urls = web_tests.urls;

fn classify(arena: std.mem.Allocator, fixture: *const Fixture, path: []const u8) ![]const plan.Test {
    const files = fixture.files();
    return switch (try plan.classify(arena, files, path, (try files.read(arena, path)).?)) {
        .support => &.{},
        .tests => |tests| tests,
    };
}

fn get(arena: std.mem.Allocator, fixture: *const Fixture, target: []const u8) !respond.Response {
    var serial: u64 = 0;
    return respond.respond(arena, fixture.files(), &serial, .{ .target = target });
}

test "a file can hold an answer as it goes over the wire" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const fixture: Fixture = .{ .entries = &.{
        .{ "a.asis", "HTTP/1.1 280 HELLO THERE\nFoo: 1\t \nfoo:\x0b\nno header\nbar:\n" },
        .{ "b.asis", "HTTP/1.1 299 Odd\r\nfoo: 1:2\r\n\r\na\r\n\r\nb: c" },
        .{ "c.asis", "HTTP/1.1 999999 Odd\n\n" },
        .{ "d.asis", "" },
    } };
    const a = try get(arena, &fixture, "/a.asis");
    try testing.expectEqual(280, a.status);
    try testing.expectEqualStrings("HELLO THERE", a.reason);
    try testing.expectEqual(3, a.headers.len);
    for (a.headers, [_][2][]const u8{ .{ "Foo", "1" }, .{ "foo", "\x0b" }, .{ "bar", "" } }) |header, expected| {
        try testing.expectEqualStrings(expected[0], header.name);
        try testing.expectEqualStrings(expected[1], header.value);
    }
    try testing.expectEqualStrings("", a.body);
    const b = try get(arena, &fixture, "/b.asis");
    try testing.expectEqualStrings("1:2", b.header("foo").?);
    try testing.expectEqualStrings("a\r\n\r\nb: c", b.body);
    for ([_][]const u8{ "/c.asis", "/d.asis" }) |target| try testing.expectEqual(500, (try get(arena, &fixture, target)).status);
}

test "the checkout is refused unless it is whole, unmodified and the pinned commit" {
    const verify = web_tests.checkout.verify;
    const pin = web_tests.checkout.pinned_commit;
    try verify(pin ++ "\n", "", "H dom/a.html\x00H url/b.html\x00");
    try testing.expectError(error.WrongCommit, verify("0000000000000000000000000000000000000000", "", ""));
    try testing.expectError(error.ModifiedCheckout, verify(pin, " M dom/a.html", ""));
    try testing.expectError(error.MissingFile, verify(pin, "", "H dom/a.html\x00S url/b.html\x00"));
    try testing.expectEqualStrings("css/css-grid", web_tests.checkout.areaOf("css/css-grid/a.html").?);
    try testing.expect(web_tests.checkout.areaOf("domain/a.html") == null);
}

test "files are kinds of tests by upstream's rules" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const harness = "<script src=/resources/testharness.js></script><script src='/resources/testharnessreport.js'></script>";
    const fixture: Fixture = .{ .entries = &.{
        .{ "dom/a.html", "<meta name=timeout content=long><meta name=variant content='?1'><meta name=variant content='?2'>" ++ harness },
        .{ "dom/driven.html", harness ++ "<script src='/resources/testdriver.js'></script>" },
        .{ "dom/python.html", harness ++ "<script>fetch('resources/echo.py?x')</script>" },
        .{ "dom/by-library.html", harness ++ "<script src='resources/lib.js'></script>" },
        .{ "dom/resources/lib.js", "var u = 'inspect-headers.py';" },
        .{ "dom/resources/errors.js", "setup({ allow_uncaught_exception: true });" },
        .{ "dom/errors.html", harness ++ "<script src='resources/errors.js?x'></script>" },
        .{ "dom/errors.window.js", "// META: script=resources/errors.js\n" },
        .{ "dom/s.https.html", harness },
        .{ "dom/a-manual.html", harness },
        .{ "dom/b-crash.html", "<p>" },
        .{ "dom/commented.html", "<!-- <script src=/resources/testharness.js></script> --><p>" },
        .{ "css/CSS2/m.html", "<link rel=match href='m-ref.html'><link rel=mismatch href=/css/n.html><meta name=fuzzy content='m-ref.html:0-2;0-30'>" },
        .{ "css/CSS2/m-ref.html", "<link rel=match href='deep.html'>" },
        .{ "css/CSS2/deep.html", "<link rel=match href='m-ref.html'>" },
    } };
    const a = try classify(arena, &fixture, "dom/a.html");
    try testing.expectEqual(2, a.len);
    try testing.expectEqualStrings("/dom/a.html?2", a[1].url);
    try testing.expect(a[1].long and a[1].unsupported == null and a[1].kind == .testharness);
    for ([_][2][]const u8{
        .{ "dom/driven.html", plan.Reason.testdriver },
        .{ "dom/python.html", plan.Reason.handler },
        .{ "dom/by-library.html", plan.Reason.handler },
        .{ "dom/s.https.html", plan.Reason.tls },
        .{ "dom/a-manual.html", plan.Reason.person },
    }) |case| try testing.expectEqualStrings(case[1], (try classify(arena, &fixture, case[0]))[0].unsupported.?);
    try testing.expect(!a[0].allows_uncaught);
    for ([_][]const u8{ "dom/errors.html", "dom/errors.window.js" }) |path| try testing.expect((try classify(arena, &fixture, path))[0].allows_uncaught);
    try testing.expectEqual(plan.Kind.crashtest, (try classify(arena, &fixture, "dom/b-crash.html"))[0].kind);
    try testing.expectEqual(0, (try classify(arena, &fixture, "dom/commented.html")).len);
    try testing.expect(plan.isSupport("dom/resources/lib.js") and !plan.isSupport("dom/a.any.js"));

    const m = (try classify(arena, &fixture, "css/CSS2/m.html"))[0];
    try testing.expectEqual(plan.Kind.reftest, m.kind);
    try testing.expectEqualStrings("/css/CSS2/m-ref.html", m.references[0].url);
    try testing.expectEqual(30, m.references[0].fuzzy.pixels.max);
    try testing.expectEqual(0, m.references[1].fuzzy.pixels.max);
    try testing.expectEqual(reference.Relation.mismatch, m.references[1].relation);
    // The references form a circle, which ends.
    try testing.expectEqualStrings("/css/CSS2/deep.html", m.references[0].references[0].url);
}

test "a script becomes one test per global and variant, with the page around it" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const fixture: Fixture = .{ .entries = &.{
        .{ "url/x.any.js", "// META: title=A \"b\"\n// META: global=window,worker\n// META: script=help.js\n// META: variant=?v\ntest(function() {}, 'x');\n// META: timeout=long\n" },
        .{ "url/help.js", "" },
        .{ "url/y.window.js", "" },
    } };
    const x = try classify(arena, &fixture, "url/x.any.js");
    try testing.expectEqual(4, x.len);
    try testing.expectEqualStrings("/url/x.any.html?v", x[0].url);
    try testing.expectEqualStrings("/url/x.any.worker.html?v", x[1].url);
    try testing.expectEqualStrings(plan.Reason.tls, x[3].unsupported.?);
    // A line after the first script line is no META line.
    try testing.expect(!x[0].long);
    try testing.expectEqualStrings("/url/y.window.html", (try classify(arena, &fixture, "url/y.window.js"))[0].url);

    const page = try get(arena, &fixture, "/url/x.any.html?v");
    try testing.expectEqualStrings("text/html", page.header("content-type").?);
    for ([_][]const u8{ "<script src=\"help.js\"></script>", "<script src=\"/url/x.any.js\"></script>", "self.GLOBAL = {", "/resources/testharnessreport.js" }) |part| {
        try testing.expect(std.mem.indexOf(u8, page.body, part) != null);
    }
    const worker = try get(arena, &fixture, "/url/x.any.worker.js");
    try testing.expect(std.mem.indexOf(u8, worker.body, "self.META_TITLE = \"A \\\"b\\\"\";\n") != null);
    try testing.expect(std.mem.indexOf(u8, worker.body, "self.GLOBAL = {\n") != null);
    try testing.expect(std.mem.endsWith(u8, worker.body, "importScripts(\"help.js\")\nimportScripts(\"/url/x.any.js\");\ndone();\n"));
    try testing.expectEqual(404, (try get(arena, &fixture, "/url/z.any.html")).status);
}

test "answers have upstream's headers, templates and pipes" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const fixture: Fixture = .{ .entries = &.{
        .{ "a/t.sub.html", "{{host}}:{{ports[http][1]}} {{domains[www]}} {{GET[q]}} {{location[server]}}" },
        .{ "a/plain.txt", "0123456789{{host}}" },
        .{ "a/plain.txt.headers", "X-One: 1\nContent-Type: text/x\n" },
        .{ "a/__dir__.headers", "X-Dir: d\n" },
        .{ "a/h.py", "print()" },
        .{ "tools/secret", "s" },
    } };
    const page = try get(arena, &fixture, "/a/t.sub.html?q=%3Cb%3E");
    try testing.expectEqualStrings("web-platform.test:8001 www.web-platform.test &lt;b&gt; http://web-platform.test:8000", page.body);
    try testing.expectEqual(500, (try get(arena, &fixture, "/a/t.sub.html")).status);
    const text = try get(arena, &fixture, "/a/plain.txt");
    try testing.expectEqualStrings("text/x", text.header("Content-Type").?);
    try testing.expectEqualStrings("1", text.header("x-one").?);
    try testing.expectEqualStrings("d", text.header("x-dir").?);
    try testing.expectEqualStrings("0123456789{{host}}", text.body);
    const piped = try get(arena, &fixture, "/a/plain.txt?pipe=slice(2,5)|status(404)|header(X-One,a\\,b)|trickle(d1:3:d0.5)");
    try testing.expectEqualStrings("234", piped.body);
    try testing.expectEqual(404, piped.status);
    try testing.expectEqualStrings("a,b", piped.header("x-one").?);
    try testing.expectEqual(1500, piped.delay_ms);
    const slashes = try get(arena, &fixture, "/a/plain.txt?pipe=header(X-One,a\\\\)|header(X-Two\\\\,\\)b)");
    try testing.expectEqualStrings("a\\", slashes.header("x-one").?);
    try testing.expectEqualStrings(")b", slashes.header("x-two\\").?);
    try testing.expect((try get(arena, &fixture, "/a/h.py")).missing != null);
    try testing.expect((try get(arena, &fixture, "/a/plain.txt?pipe=gzip")).missing != null);
    for ([_][]const u8{ "/tools/secret", "/a/../tools/secret", "/a/%2e%2e/tools/secret", "/a/none" }) |target| {
        try testing.expectEqual(404, (try get(arena, &fixture, target)).status);
    }
}

test "references resolve as in a document" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    for ([_][3][]const u8{
        .{ "/a/b/c.html?q", "../d.html#x", "/a/d.html#x" },
        .{ "/a/b/c.html?q", "?r", "/a/b/c.html?r" },
        .{ "/a/b/c.html?q", "#f", "/a/b/c.html?q#f" },
        .{ "/a/b", "/x/./y/", "/x/y/" },
        .{ "/a/b", "../../../z", "/z" },
        .{ "/a/b", urls.origin ++ "/k", "/k" },
        .{ "/a/b", "about:blank", "about:blank" },
        .{ "/a/b", "data:text/plain,../x", "data:text/plain,../x" },
    }) |case| {
        const reference_text = try arena.dupe(u8, case[1]);
        const resolved = try urls.resolve(arena, case[0], reference_text);
        // The page with the reference may go away.
        @memset(reference_text, '-');
        try testing.expectEqualStrings(case[2], resolved);
    }
}

test "an XHTML page becomes HTML that means the same" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const start = "<html xmlns='http://www.w3.org/1999/xhtml'>";
    const cases = [_][2][]const u8{
        .{ "<style><![CDATA[a > b { x: '&amp;' }]]></style>", "<style>a > b { x: '&amp;' }</style>" },
        .{ "<style>a &gt; b {}<!-- c {} --> d {}</style>", "<style>a > b {} d {}</style>" },
        .{ "<script><![CDATA[f('</b>')]]></script>", "<script>f('</b>')</script>" },
        .{ "<div a='>' /><script src='x'/>t", "<div a='>' ></div><script src='x'></script>t" },
        .{ "<br/><img src=\"a/\"></img><hr />", "<br><img src=\"a/\"><hr >" },
        .{ "<p >a&nbsp;<![CDATA[<b> & c]]></p\n>", "<p >a&nbsp;&lt;b&gt; &amp; c</p>" },
        .{ "<pre>\na</pre>", "<pre>\n\na</pre>" },
        .{ "<?php a?><!-- <b> -->", "" },
    };
    for (cases) |case| {
        errdefer std.debug.print("in {s}\n", .{case[0]});
        const page = try std.mem.concat(arena, u8, &.{ "\u{feff}<?xml version='1.0'?>\n<!DOCTYPE html PUBLIC '-//W3C//DTD XHTML 1.0 Strict//EN' 'x'>\n", start, case[0], "</html>\n<!-- end -->" });
        try testing.expectEqualStrings(try std.mem.concat(arena, u8, &.{ "<!doctype html>", start, case[1], "</html>" }), try web_tests.xhtml.toHtml(arena, page));
    }
    for ([_][]const u8{ "", "text", "<a>", "<a><b></a></b>", "<a/><b/>", "<a></a></a>", "<a>x", "<a b='", "<a b='<'/>", "<a/>x", "<a/><!DOCTYPE a>", "<a><![CDATA[x</a>", "<![CDATA[x]]><a/>", "<a><!-- </a>", "<style><b/></style>", "<script>f('</b>')</script>", "<>", "</a>", "< a/>" }) |bad| {
        errdefer std.debug.print("in {s}\n", .{bad});
        try testing.expectError(error.NotWellFormed, web_tests.xhtml.toHtml(arena, bad));
    }
    for ([_][]const u8{ "<?xml-stylesheet href='a.css'?><a/>", "<!DOCTYPE a [<!ENTITY b 'c'>]><a/>", "<h:a/>", "<style>&nbsp;</style>", "<script><![CDATA['</SCRIPT>']]></script>" }) |other| {
        errdefer std.debug.print("in {s}\n", .{other});
        try testing.expectError(error.UnsupportedXml, web_tests.xhtml.toHtml(arena, other));
    }
}

test "fuzzy values are read in both forms and bound both ends" {
    const named = try reference.parseFuzzy("totalPixels=10-20; maxDifference=3");
    try testing.expectEqual(reference.Fuzzy{ .channel = .{ .min = 3, .max = 3 }, .pixels = .{ .min = 10, .max = 20 } }, named);
    try testing.expectEqual(reference.Fuzzy{ .channel = .{ .max = 2 }, .pixels = .{ .max = 9 } }, try reference.parseFuzzy("0-2;0-9"));
    for ([_][]const u8{ "1", "1;2;3", "totalPixels=1;totalPixels=2", "x=1;2", "a-b;1" }) |bad| {
        try testing.expectError(error.MalformedFuzzy, reference.parseFuzzy(bad));
    }
    const within = reference.Difference.within;
    try testing.expect(within(.{ .channel = 3, .pixels = 20 }, named));
    try testing.expect(!within(.{ .channel = 4, .pixels = 20 }, named));
    try testing.expect(!within(.{ .channel = 3, .pixels = 21 }, named));
    try testing.expect(!within(.{ .channel = 3, .pixels = 9 }, named));
    try testing.expect(within(.{}, .{ .pixels = .{ .min = 0, .max = 5 }, .channel = .{ .min = 1, .max = 5 } }));
    try testing.expect(!within(.{}, named));
}

const Shots = struct {
    pub fn take(_: Shots, url: []const u8) ![]const u8 {
        return if (std.mem.eql(u8, url, "/white")) &@as([8]u8, @splat(255)) else if (std.mem.eql(u8, url, "/grey")) &.{ 255, 255, 255, 255, 250, 255, 255, 255 } else &@as([8]u8, @splat(0));
    }
};

test "one match is enough, every mismatch has to differ, and references are judged themselves" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const white: [8]u8 = @splat(255);
    const match = reference.Relation.match;
    const mismatch = reference.Relation.mismatch;
    const cases = [_]struct { bool, []const reference.Reference }{
        .{ true, &.{ .{ .url = "/black", .relation = match }, .{ .url = "/white", .relation = match } } },
        .{ false, &.{.{ .url = "/black", .relation = match }} },
        .{ false, &.{.{ .url = "/grey", .relation = match }} },
        .{ true, &.{.{ .url = "/grey", .relation = match, .fuzzy = .{ .channel = .{ .max = 5 }, .pixels = .{ .max = 1 } } }} },
        .{ true, &.{.{ .url = "/black", .relation = mismatch }} },
        .{ false, &.{ .{ .url = "/white", .relation = match }, .{ .url = "/white", .relation = mismatch } } },
        .{ false, &.{.{ .url = "/white", .relation = match, .references = &.{.{ .url = "/black", .relation = match }} }} },
    };
    for (cases) |case| try testing.expectEqual(case[0], (try reference.judge(arena, &white, case[1], Shots{})).pass);
    try testing.expect(reference.isPlain(&white));
    try testing.expect(!reference.isPlain(try Shots.take(.{}, "/grey")));
}

test "a page's message becomes a result, also when it is malformed" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const t: plan.Test = .{ .url = "/dom/a.html", .kind = .testharness };
    const mixed = try results.fromHarness(arena, t, "{\"status\":0,\"message\":\"\",\"tests\":[[\"a\",0,\"\"],[\"b\\n\",1,\"no\"],[\"c\",3,\"\"]]}");
    try testing.expectEqual(results.Outcome.fail, mixed.outcome);
    try testing.expectEqualStrings("b\n", mixed.subtests[1].name);
    try testing.expectEqual(results.Status.notrun, mixed.subtests[2].status);
    try testing.expectEqual(results.Outcome.pass, (try results.fromHarness(arena, t, "{\"status\":0,\"message\":\"\",\"tests\":[[\"a\",0,\"\"]]}")).outcome);
    // Nothing was tested, or testharness.js itself reported an error.
    try testing.expectEqual(results.Outcome.fail, (try results.fromHarness(arena, t, "{\"status\":0,\"message\":\"\",\"tests\":[]}")).outcome);
    try testing.expectEqual(results.Outcome.fail, (try results.fromHarness(arena, t, "{\"status\":1,\"message\":\"x\",\"tests\":[[\"a\",0,\"\"]]}")).outcome);
    try testing.expectEqual(results.Outcome.timeout, (try results.fromHarness(arena, t, "{\"status\":2,\"message\":\"\",\"tests\":[]}")).outcome);
    try testing.expectEqual(results.Outcome.fail, (try results.fromHarness(arena, t, "[")).outcome);
}

test "a result does not need the message it was made from" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const t: plan.Test = .{ .url = "/dom/a.html", .kind = .testharness };
    const text = try arena.dupe(u8, "{\"status\":1,\"message\":\"whole\",\"tests\":[[\"plain\",1,\"why\"],[\"escaped\\n\",0,\"\"]]}");
    const record = try results.fromHarness(arena, t, text);
    @memset(text, '-');
    try testing.expectEqualStrings("harness error: whole", record.reason);
    try testing.expectEqualStrings("plain", record.subtests[0].name);
    try testing.expectEqualStrings("why", record.subtests[0].message);
    try testing.expectEqualStrings("escaped\n", record.subtests[1].name);
}

test "names that differ only at their end stay different tests" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const long: [results.max_text]u8 = @splat('n');
    const t: plan.Test = .{ .url = "/dom/a.html", .kind = .testharness };
    const both = try std.fmt.allocPrint(arena, "{{\"status\":0,\"message\":\"\",\"tests\":[[\"{0s} first\",0,\"\"],[\"{0s} second\",0,\"\"]]}}", .{long});
    const second = try std.fmt.allocPrint(arena, "{{\"status\":0,\"message\":\"\",\"tests\":[[\"{s} second\",0,\"\"]]}}", .{long});
    var c: web_tests.compare.Comparison = .init(arena);
    try c.add(try results.fromHarness(arena, t, second), try results.fromHarness(arena, t, both));
    try testing.expectEqual(1, c.losses.items.len);
    try testing.expectEqualStrings(long ++ " first", c.losses.items[0].subtest.?);
}

test "fontconfig gets the directory as XML text" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const text = try web_tests.fonts.configuration(arena_state.allocator(), "/a & b/<c>");
    try testing.expect(std.mem.indexOf(u8, text, "<dir>/a &amp; b/&lt;c&gt;</dir>") != null);
}

test "a report is read back, and refused when a line is missing" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const header: results.Header = .{ .format = results.format_name, .browser = .zig, .wpt_commit = web_tests.checkout.pinned_commit, .filter = "", .results_sha256 = "", .elapsed_ms = 5, .jobs = 1 };
    const text = try results.writeReport(arena, header, &.{
        .{ .url = "/dom/a.html", .kind = .testharness, .outcome = .fail, .subtests = &.{.{ .name = "s", .status = .fail, .message = "m" }} },
        .{ .url = "/dom/b.html", .kind = .reftest, .outcome = .pass, .blank = true },
    });
    var reader = try results.Reader.open(arena, text);
    try testing.expectEqualStrings("m", (try reader.next(arena)).?.subtests[0].message);
    try testing.expect((try reader.next(arena)).?.blank);
    try testing.expect(try reader.next(arena) == null);
    try testing.expectError(error.Damaged, results.Reader.open(arena, text[0 .. std.mem.lastIndexOfScalar(u8, text[0 .. text.len - 1], '\n').? + 1]));
}

test "messages that differ only in values are one cause" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const ofMessage = web_tests.causes.ofMessage;
    for ([_][2][]const u8{
        .{ "TypeError: el.remove is not a function", "el.remove is not a function" },
        .{ "promise_test: Unhandled rejection with value: object \"TypeError: a is not a function\"", "a is not a function" },
        .{ "assert_throws_dom: function \"f\" threw object \"ReferenceError: DOMException is not defined\" that is not a DOMException X", "DOMException is not defined" },
        .{ "assert_equals: expected 5 but got 6", "assert_equals: another value in dom/nodes" },
        .{ "assert_equals: x expected (string) \"a\" but got (undefined) undefined", "assert_equals: got undefined in dom/nodes" },
        .{ "assert_throws_js: function \"function() { f(1) }\" did not throw", "assert_throws_js: did not throw in dom/nodes" },
        .{ "assert_true: 'gap' is a supported property expected true got false", "'gap' is not a supported property" },
        .{ "wanted 3 of \"abc\"", "wanted N of \"..\"" },
        .{ "", "no message" },
    }) |case| try testing.expectEqualStrings(case[1], try ofMessage(arena, "/dom/nodes/a.html?x/y", case[0]));
}

test "the comparison counts subtests of both, losses and causes" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var c: web_tests.compare.Comparison = .init(arena);
    const missing = "TypeError: a.b is not a function";
    try c.add(
        .{ .url = "/dom/a.html", .kind = .testharness, .outcome = .fail, .subtests = &.{ .{ .name = "same", .status = .pass }, .{ .name = "same", .status = .fail, .message = missing }, .{ .name = "ours", .status = .pass } } },
        .{ .url = "/dom/a.html", .kind = .testharness, .outcome = .pass, .subtests = &.{ .{ .name = "same", .status = .pass }, .{ .name = "same", .status = .pass }, .{ .name = "late", .status = .pass } } },
    );
    try c.add(
        .{ .url = "/dom/b.html", .kind = .testharness, .outcome = .fail, .reason = "uncaught: " ++ missing },
        .{ .url = "/dom/b.html", .kind = .testharness, .outcome = .pass, .subtests = &.{ .{ .name = "x", .status = .pass }, .{ .name = "y", .status = .fail } } },
    );
    try c.add(.{ .url = "/dom/c.html", .kind = .reftest, .outcome = .crash, .reason = "signal ABRT" }, .{ .url = "/dom/c.html", .kind = .reftest, .outcome = .pass });
    try c.add(.{ .url = "/dom/d.html", .kind = .reftest, .outcome = .pass, .blank = true, .uncaught = missing }, .{ .url = "/dom/d.html", .kind = .reftest, .outcome = .pass });
    try c.add(.{ .url = "/dom/d2.html", .kind = .reftest, .outcome = .pass, .blank = true }, .{ .url = "/dom/d2.html", .kind = .reftest, .outcome = .pass, .blank = true });
    try c.add(.{ .url = "/dom/d3.html", .kind = .crashtest, .outcome = .pass, .uncaught = missing }, .{ .url = "/dom/d3.html", .kind = .crashtest, .outcome = .pass });
    // Chrome fails in these too, so nothing is lost.
    try c.add(.{ .url = "/dom/d4.html", .kind = .crashtest, .outcome = .fail, .reason = results.no_result ++ "exit code 1" }, .{ .url = "/dom/d4.html", .kind = .crashtest, .outcome = .fail });
    try c.add(.{ .url = "/dom/e.html", .kind = .reftest, .outcome = .fail }, .{ .url = "/dom/e.html", .kind = .reftest, .outcome = .fail });
    try c.add(.{ .url = "/dom/f.html", .kind = .manual, .outcome = .unsupported }, .{ .url = "/dom/f.html", .kind = .manual, .outcome = .unsupported });

    try c.add(.{ .url = "/dom/g.xht", .kind = .reftest, .outcome = .fail, .reason = "XML document", .as_html = .pass }, .{ .url = "/dom/g.xht", .kind = .reftest, .outcome = .fail });
    try c.add(.{ .url = "/dom/h.html", .kind = .reftest, .outcome = .timeout, .reason = "the page still asks to wait", .uncaught = missing }, .{ .url = "/dom/h.html", .kind = .reftest, .outcome = .pass });
    const area = for (c.areas) |area| {
        if (std.mem.eql(u8, area.name, "dom")) break area;
    } else unreachable;
    try testing.expectEqual(11, area.files);
    try testing.expectEqual(1, area.as_html);
    try testing.expectEqual(4 + 2 + 8, area.subtests);
    try testing.expectEqual(2 + 0 + 3, area.zig.subtests_passed);
    try testing.expectEqual(3 + 1 + 5, area.chrome.subtests_passed);
    try testing.expectEqual(1, area.only_we_blank);
    try testing.expectEqual(2, area.zig.blank);
    // A failure with an error is no doubtful pass.
    try testing.expectEqual(2, area.zig.uncaught);
    try testing.expectEqual(3, area.zig.doubtful);
    try testing.expectEqual(5, c.losses.items.len);
    try testing.expectEqualStrings("same", c.losses.items[0].subtest.?);
    try testing.expect(c.losses.items[3].subtest == null);
    try testing.expectEqual(1, c.broken.items.len);
    try testing.expectEqual(1, c.without_result.items.len);
    try testing.expectEqualStrings("/dom/d4.html", c.without_result.items[0].url);
    var summary: std.Io.Writer.Allocating = .init(arena);
    try c.write(&summary.writer, 10);
    try testing.expect(std.mem.indexOf(u8, summary.written(), "\n3 of our 3 passes say little") != null);
    try testing.expect(std.mem.indexOf(u8, summary.written(), " | 2 | 1 | 2 | 1 |\n") != null);
    const ranked = try c.causes.ranked();
    try testing.expectEqualStrings("a.b is not a function", ranked[0].text);
    try testing.expectEqual(3, ranked[0].files);
    try testing.expectEqual(3, ranked[0].lost);
    try testing.expectError(error.DifferentTests, c.add(.{ .url = "/dom/x", .kind = .reftest, .outcome = .fail }, .{ .url = "/dom/y", .kind = .reftest, .outcome = .fail }));
}

test "a copy of a result does not need the memory it was made in" {
    var kept: std.heap.ArenaAllocator = .init(testing.allocator);
    defer kept.deinit();
    var worker: std.heap.ArenaAllocator = .init(testing.allocator);
    const from = worker.allocator();
    const record: results.Record = .{
        .url = try from.dupe(u8, "/dom/a.html"),
        .kind = .testharness,
        .outcome = .fail,
        .reason = try from.dupe(u8, "why"),
        .subtests = try from.dupe(results.Subtest, &.{.{ .name = try from.dupe(u8, "name"), .status = .fail, .message = try from.dupe(u8, "message") }}),
        .uncaught = try from.dupe(u8, "error"),
    };
    var before: std.Io.Writer.Allocating = .init(kept.allocator());
    try record.write(&before.writer);
    const copy = try record.clone(kept.allocator());
    for ([_][]const u8{ record.url, record.reason, record.uncaught.?, record.subtests[0].name, record.subtests[0].message }) |text| @memset(@constCast(text), '-');
    worker.deinit();
    var after: std.Io.Writer.Allocating = .init(kept.allocator());
    try copy.write(&after.writer);
    try testing.expectEqualStrings(before.written(), after.written());
}
