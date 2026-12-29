//! `element.style`: the answers of Chrome, and what follows from a style that script changes.

const std = @import("std");
const dom_runtime_mod = @import("dom_runtime");
const engine_mod = @import("engine");
const input_support_mod = @import("tests/input_support.zig");
const recorded_mod = @import("tests/recorded.zig");

const BrowserEngine = engine_mod.BrowserEngine;
const testing = std.testing;
const expectJs = input_support_mod.expectJs;
const open = recorded_mod.open;
const page = recorded_mod.page;
const recorded = @embedFile("tests/style_api.txt");

test "the style of an element answers scripts as in Chrome" {
    var engine = try open(.{}, page);
    defer engine.deinit();
    try testing.expectEqual(0, try recorded_mod.replay(&engine, recorded, 1));
}

test "nothing that scripts get from a style is freed too early" {
    var engine = try open(.{ .js = .{ .heap = .{ .stress = true } } }, page);
    defer engine.deinit();
    try testing.expectEqual(0, try recorded_mod.replay(&engine, recorded, 9));
    try expectJs(&engine,
        \\var s = document.body.style; s.cssText = '--a: 1; margin: 1px 2px; color: red'; document.body.style.mark = 'kept';
        \\var junk = []; for (var i = 0; i < 50; i++) junk.push('x' + i);
        \\s.setProperty('--b', 'two'); [Array.from(s).join(), s.getPropertyValue('--b'), document.body.style.mark, s.cssText].join('|')
    , "--a,margin-top,margin-right,margin-bottom,margin-left,color,--b|two|kept|--a: 1; margin: 1px 2px; color: red; --b: two;");
}

test "a changed style moves and paints the element" {
    var engine = try open(.{}, "<!doctype html><html><body style='margin:0'><div id=box style='width:40px;height:20px;background:#00f'></div><svg width=4 height=4><rect id=r width=4 height=4 /></svg></body></html>");
    defer engine.deinit();
    const box = input_support_mod.nodeById(&engine, "box");
    const Seen = struct {
        fn at(e: *BrowserEngine, node: dom_runtime_mod.NodeId) ![3]f32 {
            const shown = try e.ensureLayout();
            const n = shown.tree.nodes.items[engine_mod.devtools.findLayoutNodeForDom(shown, node).?];
            return .{ n.geom.border.w, n.geom.border.h, @floatFromInt(n.style.background_color.r) };
        }
    };
    try testing.expectEqual([3]f32{ 40, 20, 0 }, try Seen.at(&engine, box));
    _ = try engine.evalJs("var s = document.getElementById('box').style; s.width = '70px'; s.backgroundColor = 'red'; document.getElementById('r').style.fill = '#0f0'");
    try testing.expectEqual([3]f32{ 70, 20, 255 }, try Seen.at(&engine, box));
    const image = (try engine.ensureLayout()).images.items[0];
    try testing.expectEqualSlices(u8, &.{ 0, 255, 0, 255 }, image.pixels[0..4]);
    // Half of a shorthand whose value is not known yet still counts, though no text says so.
    _ = try engine.evalJs("s.cssText = '--h: 9px; border: var(--h) solid'; s.removeProperty('border-left-width'); s.width = '10px'; s.height = '10px'");
    try testing.expectEqual(22, (try Seen.at(&engine, box))[0]);
    try expectJs(&engine, "getComputedStyle(document.getElementById('box')).borderLeftWidth", "3px");
}

test "what script writes to a style is one change of the attribute" {
    var engine = try open(.{}, page);
    defer engine.deinit();
    _ = try engine.evalJs("var s = document.body.style");
    for ([_]struct { []const u8, u64 }{
        .{ "s.color = 'red'", 1 },
        .{ "s.color = 'red'", 0 },
        .{ "s.color = 'no color'", 0 },
        .{ "s.removeProperty('top')", 0 },
        .{ "s.top = ''", 0 },
        .{ "s.margin = '1px'", 1 },
        .{ "s.cssText = s.cssText", 1 },
        .{ "s.color + s.cssText + s.length + s.margin + s[0]", 0 },
        .{ "s.color = ''", 1 },
        .{ "document.body.style = 'top: 1px'", 1 },
    }) |case| {
        errdefer std.debug.print("{s}\n", .{case[0]});
        const before = engine.dom().attribute_changes;
        _ = try engine.evalJs(case[0]);
        try testing.expectEqual(case[1], engine.dom().attribute_changes - before);
    }
}

test "work on a style is counted" {
    var engine = try open(.{ .js = .{ .max_instructions = 500_000, .min_instructions = 500_000 } }, page);
    defer engine.deinit();
    // As many rounds as this take about as long as ordinary instructions that use up the budget.
    for ([_]struct { usize, []const u8 }{
        .{ 10_000, "s.left = rounds + 'px'" },
        .{ 3_000, "s.border = rounds % 9 + 'px solid red'" },
        .{ 3_000, "getComputedStyle(document.body).left; s.left = rounds + 'px'" },
        .{ 60, "s.cssText = big" },
        .{ 1_000, "s.setProperty('--n' + rounds, 'x')" },
        .{ 60, "s.setProperty('color', big)" },
        .{ 60, "s.setProperty('background-image', layers)" },
        .{ 60, "document.body.setAttribute('style', big + rounds); s.length" },
        .{ 60, "s.cssText = 'color: red; ' + big; s.getPropertyValue('color'); s.item(3)" },
        .{ 100, "CSS.supports('width', big)" },
        .{ 1_000, "CSS.escape(big)" },
    }) |case| {
        const most, const code = case;
        errdefer std.debug.print("{s}\n", .{code});
        const endless = try std.fmt.allocPrint(testing.allocator, "var rounds = 0, s = document.body.style, big = '', layers = 'none' + ',none'.repeat(2000); for (var i = 0; i < 500; i++) big += '--p' + i + ': value; '; for (;;) {{ rounds++; {s} }}", .{code});
        defer testing.allocator.free(endless);
        if (engine.evalJs(endless)) |_| return error.TestUnexpectedResult else |err| switch (err) {
            error.InstructionLimitExceeded => {},
            else => return err,
        }
        const rounds = (try engine.evalJs("rounds")).number;
        errdefer std.debug.print("{d} rounds\n", .{rounds});
        try testing.expect(rounds > 0 and rounds <= @as(f64, @floatFromInt(most)));
        try expectJs(&engine, "s.cssText = 'color: red'; s.color", "red");
    }
}

test "an engine that ran out of memory in a style goes on" {
    const Scenario = struct {
        fn run(engine: *BrowserEngine) !void {
            const val = try engine.evalJs(
                \\var s = document.body.style; s.color = 'red'; s.cssText = 'margin: var(--m, 2px); --m: 3px'; s.removeProperty('margin-top');
                \\s.setProperty('border', '1px solid', 'important'); document.body.setAttribute('style', s.cssText + 'top: 1px');
                \\var c = document.body.cloneNode(); [s.top, s.border, c.style.length, getComputedStyle(document.body).borderTopWidth].join()
            );
            try testing.expectEqualStrings("1px,1px solid,19,1px", val.string.bytes);
        }
    };
    var fail_index: usize = 0;
    while (true) : (fail_index += 1 + fail_index / 16) {
        errdefer std.debug.print("allocation {d}\n", .{fail_index});
        var failing: testing.FailingAllocator = .init(testing.allocator, .{});
        var engine = try BrowserEngine.init(failing.allocator(), .{});
        defer engine.deinit();
        try engine.navigateHtml(input_support_mod.page_url, "<!doctype html><html><body></body></html>");
        failing.fail_index = failing.alloc_index + fail_index;
        const result = Scenario.run(&engine);
        failing.fail_index = std.math.maxInt(usize);
        // A wrong answer with all the memory it wants would be the same every time.
        const done = if (result) |_| !failing.has_induced_failure else |err| if (failing.has_induced_failure) false else return err;
        try expectJs(&engine, "document.body.style.cssText = 'left: 5px'; document.body.style.left + document.body.getAttribute('style')", "5pxleft: 5px;");
        if (done) break;
    }
}
