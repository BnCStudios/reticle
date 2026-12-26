//! Style sheets as scripts see them: the answers of Chrome, and what follows from changed rules.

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
const recorded = @embedFile("tests/sheet_api.txt");

const boxes = "<!doctype html><html><head><style id=s>#box{width:40px;height:20px;background:#00f}</style><link id=l></head><body style='margin:0'><div id=box></div></body></html>";

fn widthOf(engine: *BrowserEngine, id: []const u8) !f32 {
    const shown = try engine.ensureLayout();
    const node = input_support_mod.nodeById(engine, id);
    return shown.tree.nodes.items[engine_mod.devtools.findLayoutNodeForDom(shown, node).?].geom.border.w;
}

test "style sheets answer scripts as in Chrome" {
    var engine = try open(.{}, page);
    defer engine.deinit();
    try testing.expectEqual(0, try recorded_mod.replay(&engine, recorded, 1));
}

test "nothing that scripts get from a style sheet is freed too early" {
    var engine = try open(.{ .js = .{ .heap = .{ .stress = true } } }, page);
    defer engine.deinit();
    // The first expressions define what the others use.
    const start = std.mem.indexOf(u8, recorded, "\n> let").?;
    try testing.expectEqual(0, try recorded_mod.replay(&engine, recorded[0..start], 1));
    try testing.expectEqual(0, try recorded_mod.replay(&engine, recorded[start..], 5));
    try expectJs(&engine,
        \\var e = document.createElement('style'); e.textContent = '@media all { p { top: 1px } } b { left: 2px }'; document.head.append(e);
        \\e.sheet.mark = 'sheet'; e.sheet.cssRules[0].mark = 'rule'; e.sheet.cssRules[0].cssRules[0].style.mark = 'style'; e = null;
        \\var a = new CSSStyleSheet({ media: 'print' }); a.mark = 'adopted'; a.replaceSync('i { top: 3px }'); document.adoptedStyleSheets = [a]; a = null;
        \\var junk = []; for (var i = 0; i < 50; i++) junk.push('x' + i);
        \\var s = document.styleSheets[0], r = s.cssRules[0]; a = document.adoptedStyleSheets[0];
        \\var alone = s.cssRules[1]; s.deleteRule(1);
        \\[s.mark, r.mark, r.cssRules[0].style.mark, a.mark, a.media.mediaText, a.cssRules[0].cssText, alone.cssText, r.media[0]].join('|')
    , "sheet|rule|style|adopted|print|i { top: 3px; }|b { left: 2px; }|all");
}

test "a changed rule moves the elements that it selects" {
    var engine = try open(.{}, boxes);
    defer engine.deinit();
    _ = try engine.evalJs("function add(title, px) { var e = document.createElement('style'); e.setAttribute('title', title); e.textContent = '#box { width: ' + px + 'px }'; document.head.append(e); } var sheet = document.styleSheets[0], own = new CSSStyleSheet(); own.replaceSync('#box { width: 11px }')");
    for ([_]struct { []const u8, f32 }{
        .{ "", 40 },
        .{ "sheet.cssRules[0].style.width = '70px'", 70 },
        .{ "sheet.insertRule('@media (min-width: 1px) { div { width: 50px !important } }')", 50 },
        .{ "sheet.cssRules[0].media.mediaText = 'print'", 70 },
        .{ "sheet.cssRules[0].media.mediaText = 'all'; sheet.cssRules[0].cssRules[0].style.width = '30px'", 70 },
        .{ "sheet.cssRules[1].selectorText = '#other'", 30 },
        .{ "sheet.cssRules[0].cssRules[0].style.width = '31px'", 31 },
        .{ "sheet.cssRules[0].cssRules[0].style.width = '30px'", 30 },
        .{ "sheet.disabled = true", 320 },
        .{ "sheet.disabled = false", 30 },
        .{ "sheet.media.mediaText = 'print'", 320 },
        .{ "sheet.media.mediaText = ''", 30 },
        .{ "sheet.deleteRule(0)", 320 },
        .{ "sheet.replaceSync ? document.adoptedStyleSheets = [own] : 0", 11 },
        .{ "own.cssRules[0].style.width = '12px'", 12 },
        .{ "own.replaceSync('#box { width: 13px }')", 13 },
        .{ "own.media.mediaText = '(max-width: 1px)'", 320 },
        .{ "own.media.mediaText = '(max-width: 1000px)'", 13 },
        .{ "own.disabled = true", 320 },
        .{ "own.disabled = false; document.adoptedStyleSheets.length = 0", 320 },
        .{ "document.getElementById('s').textContent = '#box { width: 5px }'", 5 },
        .{ "document.getElementById('s').type = 'text/plain'", 320 },
        // Only the sheets of the first title apply.
        .{ "add('A', 6)", 6 },
        .{ "add('B', 7)", 6 },
        .{ "add('A', 8)", 8 },
        .{ "add('', 9)", 9 },
    }) |case| {
        errdefer std.debug.print("{s}\n", .{case[0]});
        _ = try engine.evalJs(case[0]);
        try testing.expectEqual(case[1], try widthOf(&engine, "box"));
        // The same without layout.
        const text = try std.fmt.allocPrint(testing.allocator, "{d}px", .{case[1]});
        defer testing.allocator.free(text);
        try expectJs(&engine, "getComputedStyle(document.getElementById('box')).width", text);
    }
}

test "a sheet with a method `then` can decide what its promise gives" {
    var engine = try open(.{}, page);
    defer engine.deinit();
    _ = try engine.evalJs("var got = '', s = new CSSStyleSheet(); s.then = done => { delete s.then; done('mine ' + s.cssRules.length) }; s.replace('a {} b {}').then(v => { got = v })");
    try expectJs(&engine, "got", "mine 2");
}

test "a rule applies as script left it though no text can say so" {
    var engine = try open(.{}, boxes);
    defer engine.deinit();
    // Half of a shorthand whose value is not known yet.
    _ = try engine.evalJs("var r = document.styleSheets[0].cssRules[0]; r.style.cssText = '--h: 9px; width: 10px; border: var(--h) solid'; r.style.removeProperty('border-left-width')");
    try testing.expectEqual(22, try widthOf(&engine, "box"));
}

test "a loaded file is the sheet of its link" {
    var engine = try open(.{}, boxes);
    defer engine.deinit();
    const link = input_support_mod.nodeById(&engine, "l");
    try expectJs(&engine, "var l = document.getElementById('l'); [l.sheet, document.styleSheets.length].join()", ",1");
    try engine.dom().setLinkedSheet(link, .{ .text = "#box { width: 60px }", .address = "https://example.test/a.css" });
    try testing.expectEqual(60, try widthOf(&engine, "box"));
    try expectJs(&engine, "var s = l.sheet; [s.href, s.ownerNode === l, document.styleSheets[1] === s, s.cssRules[0].cssText].join()", "https://example.test/a.css,true,true,#box { width: 60px; }");
    _ = try engine.evalJs("s.cssRules[0].style.width = '61px'");
    try testing.expectEqual(61, try widthOf(&engine, "box"));
    _ = try engine.evalJs("l.media = 'print'");
    try testing.expectEqual(40, try widthOf(&engine, "box"));

    try engine.dom().setLinkedSheet(link, .{ .text = "#box { height: 7px }", .address = "https://other.test/b.css", .is_readable = false });
    try expectJs(&engine, "l.media = ''; [l.sheet === s, s.ownerNode, l.sheet.href].join()", "false,,https://other.test/b.css");
    for ([_][]const u8{ "l.sheet.cssRules", "l.sheet.rules", "l.sheet.insertRule('a{}')", "l.sheet.deleteRule(0)" }) |code| {
        const guarded = try std.fmt.allocPrint(testing.allocator, "try {{ {s}; 'no error' }} catch (e) {{ e.name + ' ' + e.message.endsWith('Cannot access rules') }}", .{code});
        defer testing.allocator.free(guarded);
        try expectJs(&engine, guarded, "SecurityError true");
    }
    try expectJs(&engine, "getComputedStyle(document.getElementById('box')).height", "7px");
    try engine.dom().setLinkedSheet(link, null);
    try expectJs(&engine, "[l.sheet, document.styleSheets.length].join()", ",1");
}

test "a style that the policy of the page blocks has no sheet" {
    var engine = try open(.{}, "<!doctype html><html><head><meta http-equiv=Content-Security-Policy content=\"style-src 'nonce-n'\">" ++
        "<style id=a>#box{width:40px}</style><style id=b nonce=n>#box{height:9px}</style><style id=c nonce=n></style><style id=d></style></head><body><div id=box></div></body></html>");
    defer engine.deinit();
    try expectJs(&engine, "['a', 'b', 'c', 'd'].map(i => document.getElementById(i).sheet !== null).join()", "false,true,true,false");
    try expectJs(&engine, "document.styleSheets[1].insertRule('#box { width: 8px }'); getComputedStyle(document.getElementById('box')).width + document.styleSheets.length", "8px2");
    // No text of an empty style was blocked.
    try testing.expectEqual(1, engine.cspViolations().len);
}

test "work on style sheets is counted" {
    var engine = try open(.{ .js = .{ .max_instructions = 500_000, .min_instructions = 500_000 } }, page);
    defer engine.deinit();
    // As many rounds as this take about as long as ordinary instructions that use up the budget.
    for ([_]struct { usize, []const u8 }{
        .{ 10_000, "s.insertRule('a { top: 0 }')" },
        .{ 10_000, "s.insertRule('a { top: 0 }'); s.deleteRule(0)" },
        .{ 60, "s.insertRule(big)" },
        .{ 60, "own.replaceSync(big)" },
        .{ 60, "e.textContent = big + rounds; e.sheet.cssRules.length" },
        .{ 8_000, "r.style.left = rounds + 'px'" },
        .{ 1_000, "r.style.left = rounds + 'px'; getComputedStyle(document.body).left" },
        .{ 16_000, "r.selectorText = '#a' + rounds" },
        .{ 60, "r.selectorText = list" },
        .{ 60, "s.media.mediaText = list" },
        .{ 5_000, "s.media.appendMedium('(width: ' + rounds + 'px)')" },
        .{ 16_000, "r.cssText" },
        .{ 50_000, "new CSSStyleSheet()" },
        .{ 2_000, "document.adoptedStyleSheets = [own]; own.disabled = !own.disabled; getComputedStyle(document.body).left" },
    }) |case| {
        const most, const code = case;
        errdefer std.debug.print("{s}\n", .{code});
        const endless = try std.fmt.allocPrint(testing.allocator,
            \\document.head.innerHTML = '<style>p {{ top: 0 }}</style>'; document.adoptedStyleSheets = [];
            \\var rounds = 0, big = 'b {{ ' + '--p: value; '.repeat(500) + '}}', list = 'a' + ', a'.repeat(1000);
            \\var e = document.head.firstChild, s = e.sheet, r = s.cssRules[0], own = new CSSStyleSheet(); for (;;) {{ rounds++; {s} }}
        , .{code});
        defer testing.allocator.free(endless);
        if (engine.evalJs(endless)) |_| return error.TestUnexpectedResult else |err| switch (err) {
            error.InstructionLimitExceeded => {},
            else => return err,
        }
        const rounds = (try engine.evalJs("rounds")).number;
        errdefer std.debug.print("{d} rounds\n", .{rounds});
        try testing.expect(rounds > 0 and rounds <= @as(f64, @floatFromInt(most)));
        try expectJs(&engine, "document.head.innerHTML = '<style>p { top: 0 }</style>'; document.styleSheets[0].cssRules[0].cssText", "p { top: 0px; }");
    }
}

test "an engine that ran out of memory in a style sheet goes on" {
    const Scenario = struct {
        fn run(engine: *BrowserEngine) !void {
            const val = try engine.evalJs(
                \\var s = document.styleSheets[0]; s.insertRule('body { left: 1px }', s.cssRules.length); s.cssRules[0].style.top = '2px';
                \\s.cssRules[1].media.mediaText = 'all'; s.cssRules[1].insertRule('body { right: 3px }'); s.media.appendMedium('screen');
                \\var a = new CSSStyleSheet({ media: 'all' }); a.replaceSync('body { bottom: 4px }'); document.adoptedStyleSheets = [a]; a.insertRule('i {}'); a.deleteRule(0);
                \\var c = getComputedStyle(document.body); [c.top, c.right, c.bottom, c.left, s.cssRules.length].join()
            );
            try testing.expectEqualStrings("2px,3px,4px,1px,3", val.string.bytes);
            _ = try engine.ensureLayout();
        }
    };
    var fail_index: usize = 0;
    while (true) : (fail_index += 1 + fail_index / 16) {
        errdefer std.debug.print("allocation {d}\n", .{fail_index});
        var failing: testing.FailingAllocator = .init(testing.allocator, .{});
        var engine = try BrowserEngine.init(failing.allocator(), .{});
        defer engine.deinit();
        try engine.navigateHtml(input_support_mod.page_url, "<!doctype html><html><head><style>body { position: absolute } @media print {}</style></head><body></body></html>");
        failing.fail_index = failing.alloc_index + fail_index;
        const result = Scenario.run(&engine);
        failing.fail_index = std.math.maxInt(usize);
        // A wrong answer with all the memory it wants would be the same every time.
        const done = if (result) |_| !failing.has_induced_failure else |err| if (failing.has_induced_failure) false else return err;
        try expectJs(&engine,
            \\document.adoptedStyleSheets = []; var e = document.querySelector('style'); e.textContent = 'body { position: fixed }'; e.sheet.cssRules[0].style.left = '9px';
            \\getComputedStyle(document.body).left + e.sheet.cssRules[0].cssText
        , "9pxbody { position: fixed; left: 9px; }");
        if (done) break;
    }
}
