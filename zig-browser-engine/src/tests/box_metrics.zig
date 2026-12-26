//! Sizes and positions of elements and scrolling, against what Chrome says about the same pages.

const std = @import("std");
const engine_mod = @import("engine");

const BrowserEngine = engine_mod.BrowserEngine;
const testing = std.testing;

const helpers = @embedFile("box_metrics.js");

fn load(engine: *BrowserEngine, html: []const u8) !void {
    try engine.navigateHtml("https://site.example/a", html);
    _ = try engine.evalJs(helpers ++ "\n0");
}

/// Runs each line that starts with `> ` and compares its value with the next line.
fn expectSame(html: []const u8, answers: []const u8) !void {
    var engine = try BrowserEngine.init(testing.allocator, .{});
    defer engine.deinit();
    try load(&engine, html);
    var lines = std.mem.splitScalar(u8, answers, '\n');
    var failed = false;
    while (lines.next()) |line| {
        if (!std.mem.startsWith(u8, line, "> ")) continue;
        const expected = lines.next().?;
        const code = try std.json.Stringify.valueAlloc(testing.allocator, line[2..], .{});
        defer testing.allocator.free(code);
        const script = try std.fmt.allocPrint(testing.allocator, "run({s})", .{code});
        defer testing.allocator.free(script);
        const got = (try engine.evalJs(script)).string.bytes;
        if (std.mem.eql(u8, got, expected)) continue;
        std.debug.print("{s}\n  Chrome {s}\n  engine {s}\n", .{ line[2..], expected, got });
        failed = true;
    }
    try testing.expect(!failed);
}

test "sizes, positions and scrolling of elements" {
    try expectSame(@embedFile("box_metrics.html"), @embedFile("box_metrics.txt"));
}

test "the body stands for the viewport in quirks mode" {
    try expectSame(@embedFile("box_metrics_quirks.html"), @embedFile("box_metrics_quirks.txt"));
}

fn expectText(engine: *BrowserEngine, expected: []const u8, source: []const u8) !void {
    errdefer std.debug.print("{s}\n", .{source});
    try testing.expectEqualStrings(expected, (try engine.evalJs(source)).string.bytes);
}

test "a layout is only done after a change" {
    var engine = try BrowserEngine.init(testing.allocator, .{});
    defer engine.deinit();
    try load(&engine, "<!doctype html><div id=a style='width:10px;height:5px;overflow:hidden'><p>x</p></div>");
    const start = engine.layoutRebuildCount();
    try expectText(&engine, "10000", "var n = 0; for (let i = 0; i < 250; i++) n += a.offsetWidth + a.getBoundingClientRect().width + a.clientWidth + a.getClientRects()[0].width; String(n)");
    try testing.expectEqual(start + 1, engine.layoutRebuildCount());
    // Scrolling and what stays as it was change nothing.
    try expectText(&engine, "10", "a.scrollTop = 3; a.scrollTo(0, 1); scrollTo(0, 5); document.elementFromPoint(1, 1); String(a.offsetWidth + scrollX)");
    try testing.expectEqual(start + 1, engine.layoutRebuildCount());
    try expectText(&engine, "5", "for (let i = 1; i <= 5; i++) { a.setAttribute('style', 'width:' + i + 'px'); n = a.offsetWidth; } String(n)");
    try testing.expectEqual(start + 6, engine.layoutRebuildCount());
    // Nothing of an element that is not in the document needs one.
    try expectText(&engine, "0", "a.title = 'x'; const b = document.createElement('p'); String(b.offsetWidth + b.getBoundingClientRect().x + b.scrollTop)");
    try testing.expectEqual(start + 6, engine.layoutRebuildCount());
}

test "layouts that a script asks for end with its budget" {
    var engine = try BrowserEngine.init(testing.allocator, .{ .limits = .{ .js = .{ .max_instructions = 100_000 } } });
    defer engine.deinit();
    try load(&engine, "<!doctype html><div id=a></div><script>for (let i = 0; i < 400; i++) document.getElementById('a').appendChild(document.createElement('i'));</script>");
    const start = engine.layoutRebuildCount();
    try testing.expectError(error.InstructionLimitExceeded, engine.evalJs("for (let i = 0; ; i++) { a.setAttribute('style', 'width:' + i + 'px'); a.offsetWidth; }"));
    try testing.expect(engine.layoutRebuildCount() - start < 20);
    try expectText(&engine, "7", "a.setAttribute('style', 'width:7px'); String(a.offsetWidth)");
}

test "a page whose script lays out for ever still loads" {
    var engine = try BrowserEngine.init(testing.allocator, .{ .limits = .{ .js = .{ .max_instructions = 500_000 } } });
    defer engine.deinit();
    const loop = "const a = document.getElementById('a'); for (let i = 0; ; i++) { a.setAttribute('style', 'width:' + i % 90 + 'px'); a.scrollTop = a.offsetWidth; a.getClientRects(); }";
    try engine.navigateHtml("https://site.example/a", "<!doctype html><div id=a></div><script>" ++ loop ++ "</script><p id=after>x</p>");
    try expectText(&engine, "x", "document.getElementById('after').textContent");
}

test "an element stays where script scrolled it" {
    var engine = try BrowserEngine.init(testing.allocator, .{});
    defer engine.deinit();
    const html = "<!doctype html><div id=a style='width:50px;height:50px;overflow:auto'><p id=p style='height:400px;margin:0'></p></div>";
    try load(&engine, html);
    const before = try engine.documentRevision();
    try expectText(&engine, "30 -22", "a.scrollTop = 30; String(a.scrollTop) + ' ' + p.getBoundingClientRect().y");
    try testing.expect(before != try engine.documentRevision());
    try expectText(&engine, "30", "p.title = 'x'; String(a.scrollTop)");
    // No further than its content allows.
    try expectText(&engine, "10", "p.setAttribute('style', 'height:60px;margin:0'); String(a.scrollTop)");
    try expectText(&engine, "0", "a.remove(); document.body.offsetWidth; document.body.append(a); String(a.scrollTop)");
    try load(&engine, html);
    try expectText(&engine, "0", "String(a.scrollTop)");
}

test "rectangles survive a collection while they are made" {
    var engine = try BrowserEngine.init(testing.allocator, .{ .limits = .{ .js = .{ .heap = .{ .stress = true } } } });
    defer engine.deinit();
    try load(&engine, "<!doctype html><div style='width:10px;line-height:0'><span id=a></span></div><script>for (let i = 0; i < 30; i++) { const b = document.createElement('b'); b.setAttribute('style', 'display:inline-block;width:10px;height:1px'); document.getElementById('a').appendChild(b); }</script>");
    try expectText(&engine, "30 300", "let list, sum = 0; for (let i = 0; i < 3; i++) list = a.getClientRects(); for (const q of list) sum += q.width; list.length + ' ' + sum");
}
