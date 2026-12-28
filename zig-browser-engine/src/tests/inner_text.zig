//! `innerText` and `outerText`.

const std = @import("std");
const engine_mod = @import("engine");
const recorded_mod = @import("recorded.zig");

const testing = std.testing;

test "elements show and take their rendered text as in Chrome" {
    var engine = try recorded_mod.open(.{}, recorded_mod.page);
    defer engine.deinit();
    try testing.expectEqual(0, try recorded_mod.replay(&engine, @embedFile("inner_text.txt"), 1));
}

fn open(max_instructions: u64, html: []const u8) !engine_mod.BrowserEngine {
    var engine = try engine_mod.BrowserEngine.init(testing.allocator, .{ .viewport_width = 40, .viewport_height = 40, .limits = .{ .js = .{ .max_instructions = max_instructions } } });
    errdefer engine.deinit();
    try engine.navigateHtml("https://site.example/", html);
    return engine;
}

/// How often script can do it before its budget ends.
fn rounds(engine: *engine_mod.BrowserEngine, comptime body: []const u8) !f64 {
    try testing.expectError(error.InstructionLimitExceeded, engine.evalJs("window.n = 0; for (;;) { " ++ body ++ "; n++ }"));
    return (try engine.evalJs("n")).number;
}

test "the rendered text costs what is read for it" {
    var engine = try open(400_000, "<!doctype html><body><p id=p></p><b id=b></b><div id=d></div>");
    defer engine.deinit();
    _ = try engine.evalJs("const p = document.getElementById('p'), b = document.getElementById('b'), d = document.getElementById('d'); p.textContent = 'a b '.repeat(300000)");
    try testing.expect(try rounds(&engine, "p.innerText") < 80);
    try testing.expect(try rounds(&engine, "b.innerText = '\\n'.repeat(1000)") < 400);
    _ = try engine.evalJs("d.innerHTML = '<i>a </i>'.repeat(500)");
    const all = try rounds(&engine, "d.innerText");
    try testing.expect(all < 1000);
    // For one of them, only the text beside it is looked at.
    const last = try rounds(&engine, "d.lastChild.innerText");
    errdefer std.debug.print("all {d} times, the last {d}\n", .{ all, last });
    try testing.expect(last > 20 * all);
}

test "a deep document has a text" {
    var engine = try open(5_000_000, "<!doctype html><body>");
    defer engine.deinit();
    const text = try engine.evalJs(
        \\let last = document.body, n = 0;
        \\try { for (;; n++) { const next = document.createElement(n % 2 ? 'span' : 'div'); next.append('a '); last.append(next); last = next; } } catch { }
        \\const all = document.body.innerText; [n > 200, all.replaceAll(/\s/g, '').length === n, last.innerText === 'a'].join()
    );
    try testing.expectEqualStrings("true,true,true", text.string.bytes);
}
