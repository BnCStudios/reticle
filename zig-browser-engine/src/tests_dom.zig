//! The interfaces of the document: what scripts read and change of its tree, and the errors.

const std = @import("std");
const engine_mod = @import("engine");
const input_support_mod = @import("tests/input_support.zig");

const BrowserEngine = engine_mod.BrowserEngine;
const testing = std.testing;
const expectJs = input_support_mod.expectJs;
const page_url = input_support_mod.page_url;

/// Expressions, each followed by what Chrome for Testing 158 made of it on a page with `helpers`.
const recorded = @embedFile("tests/dom_api.txt");
const helpers = @embedFile("tests/dom_api.js");
const page = "<!doctype html><html><head><title>t</title></head><body></body><script>" ++ helpers ++ "</script></html>";

fn open(limits: engine_mod.EngineLimits, html: []const u8) !BrowserEngine {
    var engine = try BrowserEngine.init(testing.allocator, .{ .viewport_width = 320, .viewport_height = 240, .limits = limits });
    errdefer engine.deinit();
    try engine.navigateHtml(page_url, html);
    return engine;
}

/// Runs the recorded expressions and returns how many gave something else than Chrome.
fn replay(engine: *BrowserEngine, every: usize) !usize {
    // The page evaluates them, which a page without a policy may not.
    engine.state.js.setCodePolicy(.always);
    var wrong: usize = 0;
    var count: usize = 0;
    var lines = std.mem.splitScalar(u8, recorded, '\n');
    while (lines.next()) |line| {
        if (!std.mem.startsWith(u8, line, "> ")) continue;
        const expected = lines.next().?;
        count += 1;
        if (count % every != 0) continue;
        const call = try std.fmt.allocPrint(testing.allocator, "run({f})", .{std.json.fmt(line[2..], .{})});
        defer testing.allocator.free(call);
        const val = try engine.evalJs(call);
        const actual = if (val == .string) val.string.bytes else "no text";
        if (std.mem.eql(u8, expected, actual)) continue;
        std.debug.print("{s}\n  Chrome {s}\n  engine {s}\n", .{ line, expected, actual });
        wrong += 1;
    }
    return wrong;
}

test "the document answers scripts as in Chrome" {
    var engine = try open(.{}, page);
    defer engine.deinit();
    try testing.expectEqual(0, try replay(&engine, 1));
}

test "nothing that scripts get from the document is freed too early" {
    var engine = try open(.{ .js = .{ .heap = .{ .stress = true } } }, page);
    defer engine.deinit();
    try testing.expectEqual(0, try replay(&engine, 7));
}

const long_page = "<!doctype html><html><body><ul id=list></ul><script>" ++ helpers ++
    \\var list = el('list');
    \\for (var i = 0; i < 1500; i++) list.appendChild(document.createElement('li')).setAttribute('class', i % 3 ? 'a' : 'b');
++ "</script></body></html>";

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
