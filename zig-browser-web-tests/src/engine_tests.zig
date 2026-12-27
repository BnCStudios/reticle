//! Small pages in the real engine, with a stand-in for testharness.js.

const std = @import("std");
const web_tests = @import("web_tests");
const page = @import("page.zig");
const fixture_mod = @import("fixture.zig");

const testing = std.testing;
const Test = web_tests.plan.Test;
const Outcome = web_tests.results.Outcome;

/// The three functions that `harness_report.js` and these pages use.
const harness: fixture_mod.Entry = .{
    "resources/testharness.js",
    \\var complete, rows = [];
    \\function setup() {}
    \\function add_completion_callback(f) { complete = f; }
    \\function check(name, ok) { rows.push({ name: name, status: ok ? 0 : 1, message: ok ? null : "wrong" }); }
    \\function finish() { complete(rows, { status: 0, message: null }); }
};
const start = "<!doctype html><script src=/resources/testharness.js></script><script src=/resources/testharnessreport.js></script>";

const entries = [_]fixture_mod.Entry{
    harness,
    .{ "dom/pass.html", start ++ "<link rel=stylesheet href=support/s.css><p id=p>x</p><script src='support/lib.js'></script><script>check('style', getComputedStyle(document.getElementById('p')).color === 'rgb(1, 2, 3)'); check('script', lib === 7); finish()</script>" },
    .{ "dom/support/s.css", "p { color: rgb(1, 2, 3) }" },
    .{ "dom/support/lib.js", "var lib = 7;" },
    .{ "dom/one-fails.html", start ++ "<script>check('a', true); check('b', false); finish()</script>" },
    .{ "dom/later.html", start ++ "<script>setTimeout(function() { check('a', true); finish(); }, 9000)</script>" },
    .{ "dom/never.html", start ++ "<script>setInterval(function() {}, 100)</script>" },
    .{ "dom/throws.html", start ++ "<script>check('a', true); finish()</script><script>null.x</script>" },
    .{ "dom/stops.html", start ++ "<script>null.x; finish()</script>" },
    .{ "dom/loops.html", start ++ "<script>while (true) {}</script>" },
    .{ "dom/fetches.html", start ++ "<script>fetch('support/lib.js').then(function(r) { return r.text(); }).then(function(t) { check('body', t === 'var lib = 7;'); return fetch('/none'); }).then(function(r) { check('missing', r.status === 404); finish(); })</script>" },
    .{ "dom/fetches-header.html", start ++ "<script>fetch('support/lib.js?pipe=header(X-Kept,a%20value)').then(function(r) { check('header is ' + r.headers.get('x-kept'), true); finish(); })</script>" },
    .{ "dom/names.html", start ++ "<script>check('a name without escapes', true); check('one with \\n and \u{e9}', false); finish()</script><script>missingFunction()</script>" },
    .{ "css/red.html", "<!doctype html><style>body { background: red }</style>" },
    .{ "css/red-too.html", "<!doctype html><html class=reftest-wait><body><script>document.documentElement.addEventListener('TestRendered', function() { document.body.setAttribute('style', 'background: red'); document.documentElement.className = ''; })</script>" },
    .{ "css/box.html", "<!doctype html><div style='width:50px;height:50px;background:red'></div>" },
    .{ "css/script.html", "<!doctype html><script>nothing.here</script>" },
    .{ "css/waits.html", "<!doctype html><html class=reftest-wait>" },
    .{ "dom/waits-crash.html", "<!doctype html><html class='a test-wait'>" },
    .{ "dom/later-crash.html", "<!doctype html><html class=test-wait><script>setTimeout(function() { document.documentElement.className = ''; }, 500)</script>" },
    .{ "dom/x.xhtml", "<html xmlns='http://www.w3.org/1999/xhtml'><head>" ++ start["<!doctype html>".len..] ++ "</head><body><script>check('a', true); check('b', true); finish()</script></body></html>" },
    .{ "css/two.html", "<!doctype html><style>div { height: 20px; width: 20px; background: green } div + div { width: 40px; background: blue }</style><div></div><div></div>" },
    .{ "css/two.xht", "<!DOCTYPE html PUBLIC '-//W3C//DTD XHTML 1.0 Strict//EN' 'x'><html xmlns='http://www.w3.org/1999/xhtml'><head><title/><style type='text/css'><![CDATA[ div { height: 20px; width: 20px; background: green } div + div { width: 40px; background: blue } ]]></style></head><body><div/><div/></body></html>" },
    .{ "css/broken.xht", "<html xmlns='http://www.w3.org/1999/xhtml'><body style='background: red'><p></body></html>" },
    .{ "css/x.xht", "<html xmlns='http://www.w3.org/1999/xhtml'><body style='background: red'></body></html>" },
};

fn run(arena: std.mem.Allocator, t: Test) !web_tests.results.Record {
    const fixture: fixture_mod.Fixture = .{ .entries = &entries };
    var host: page.Host = .{ .gpa = testing.allocator, .arena = arena, .files = fixture.files() };
    return host.run(t);
}

test "a script test gives its subtests, and passes only if the page stays without errors" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const cases = [_]struct { []const u8, Outcome, usize }{
        .{ "/dom/pass.html", .pass, 2 },
        .{ "/dom/one-fails.html", .fail, 2 },
        .{ "/dom/later.html", .pass, 1 },
        .{ "/dom/never.html", .timeout, 0 },
        .{ "/dom/throws.html", .fail, 1 },
        .{ "/dom/loops.html", .fail, 0 },
        .{ "/dom/fetches.html", .pass, 2 },
        .{ "/dom/none.html", .fail, 0 },
    };
    for (cases) |case| {
        errdefer std.debug.print("in {s}\n", .{case[0]});
        const record = try run(arena, .{ .url = case[0], .kind = .testharness });
        errdefer std.debug.print("{any}\n", .{record});
        try testing.expectEqual(case[1], record.outcome);
        try testing.expectEqual(case[2], record.subtests.len);
    }
    const throws = try run(arena, .{ .url = "/dom/throws.html", .kind = .testharness });
    try testing.expect(std.mem.startsWith(u8, throws.reason, "uncaught: TypeError: "));
    const allowed = try run(arena, .{ .url = "/dom/throws.html", .kind = .testharness, .allows_uncaught = true });
    try testing.expectEqual(Outcome.pass, allowed.outcome);
    const silent = try run(arena, .{ .url = "/dom/stops.html", .kind = .testharness, .allows_uncaught = true });
    try testing.expect(silent.outcome == .timeout and std.mem.startsWith(u8, silent.reason, "uncaught: "));
    try testing.expectEqualStrings("uncaught: InstructionLimitExceeded", (try run(arena, .{ .url = "/dom/loops.html", .kind = .testharness })).reason);
}

test "names, messages and causes outlive the page they come from" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const record = try run(arena, .{ .url = "/dom/names.html", .kind = .testharness });
    try testing.expectEqual(2, record.subtests.len);
    try testing.expectEqualStrings("a name without escapes", record.subtests[0].name);
    try testing.expectEqualStrings("one with \n and \u{e9}", record.subtests[1].name);
    try testing.expectEqualStrings("wrong", record.subtests[1].message);
    try testing.expectEqualStrings("uncaught: ReferenceError: missingFunction is not defined", record.reason);
    const fetched = try run(arena, .{ .url = "/dom/fetches-header.html", .kind = .testharness });
    try testing.expectEqualStrings("header is a value", fetched.subtests[0].name);
    const picture = try run(arena, .{ .url = "/css/script.html", .kind = .crashtest });
    try testing.expectEqual(Outcome.pass, picture.outcome);
    try testing.expectEqualStrings("ReferenceError: nothing is not defined", picture.uncaught.?);
}

test "a reference test compares pictures of finished pages" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const red: web_tests.reference.Reference = .{ .url = "/css/red.html", .relation = .match };
    const waited = try run(arena, .{ .url = "/css/red-too.html", .kind = .reftest, .references = &.{red} });
    try testing.expectEqual(Outcome.pass, waited.outcome);
    try testing.expect(waited.blank);
    const box = try run(arena, .{ .url = "/css/box.html", .kind = .reftest, .references = &.{red} });
    try testing.expectEqual(Outcome.fail, box.outcome);
    try testing.expect(box.uncaught == null);
    const itself = try run(arena, .{ .url = "/css/box.html", .kind = .reftest, .references = &.{.{ .url = "/css/box.html", .relation = .match }} });
    try testing.expect(itself.outcome == .pass and !itself.blank);
    try testing.expectEqual(Outcome.timeout, (try run(arena, .{ .url = "/css/waits.html", .kind = .reftest, .references = &.{red} })).outcome);
    const by_xml = try run(arena, .{ .url = "/css/red.html", .kind = .reftest, .references = &.{.{ .url = "/css/x.xht", .relation = .match }} });
    try testing.expect(by_xml.outcome == .pass and by_xml.as_html == null);
    const two: web_tests.reference.Reference = .{ .url = "/css/two.xht", .relation = .match };
    const styled = try run(arena, .{ .url = "/css/two.html", .kind = .reftest, .references = &.{two} });
    try testing.expect(styled.outcome == .pass and !styled.blank);
    try testing.expectEqual(Outcome.fail, (try run(arena, .{ .url = "/css/box.html", .kind = .reftest, .references = &.{two} })).outcome);
    const unreadable = try run(arena, .{ .url = "/css/red.html", .kind = .reftest, .references = &.{.{ .url = "/css/broken.xht", .relation = .match }} });
    try testing.expectEqual(Outcome.fail, unreadable.outcome);
    try testing.expectEqualStrings("page: NotWellFormed", unreadable.reason);
    const broken = try run(arena, .{ .url = "/css/script.html", .kind = .reftest, .references = &.{red} });
    try testing.expect(broken.outcome == .fail and std.mem.startsWith(u8, broken.uncaught.?, "ReferenceError: "));
    // The browser shows no XML documents, whatever HTML rules make of one.
    const xml = try run(arena, .{ .url = "/css/x.xht", .kind = .reftest, .references = &.{red} });
    try testing.expectEqual(Outcome.fail, xml.outcome);
    try testing.expectEqual(Outcome.pass, xml.as_html.?);
}

test "a crash test lasts until the page no longer waits" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    try testing.expectEqual(Outcome.timeout, (try run(arena, .{ .url = "/dom/waits-crash.html", .kind = .crashtest })).outcome);
    try testing.expectEqual(Outcome.timeout, (try run(arena, .{ .url = "/css/waits.html", .kind = .crashtest })).outcome);
    try testing.expectEqual(Outcome.pass, (try run(arena, .{ .url = "/dom/later-crash.html", .kind = .crashtest })).outcome);
}

test "what HTML rules make of an XML document counts for nothing" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const ours = try run(arena, .{ .url = "/dom/x.xhtml", .kind = .testharness });
    try testing.expectEqual(Outcome.pass, ours.as_html.?);
    var c: web_tests.compare.Comparison = .init(arena);
    try c.add(ours, .{ .url = ours.url, .kind = .testharness, .outcome = .pass, .subtests = &.{ .{ .name = "a", .status = .pass }, .{ .name = "b", .status = .pass } } });
    const area = for (c.areas) |area| {
        if (std.mem.eql(u8, area.name, "dom")) break area;
    } else unreachable;
    try testing.expectEqual(0, area.zig.subtests_passed);
    try testing.expectEqual(2, area.subtests);
    try testing.expectEqual(2, c.losses.items.len);
    try testing.expectEqualStrings("XML document", c.losses.items[0].cause);
}
