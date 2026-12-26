//! What large style sheets do to a page.

const std = @import("std");
const engine_mod = @import("engine");
const input_support_mod = @import("input_support.zig");

const testing = std.testing;
const BrowserEngine = engine_mod.BrowserEngine;
const expectJs = input_support_mod.expectJs;
const page_url = input_support_mod.page_url;

/// How often the console tells of refused style sheets.
fn reports(engine: *const BrowserEngine) usize {
    var found: usize = 0;
    const ring = &engine.state.console;
    for (0..ring.len()) |i| {
        const entry = ring.get(i).?;
        if (entry.level == .err and std.mem.indexOf(u8, entry.message, "style sheets left out") != null) found += 1;
    }
    return found;
}

fn openWith(css: []const u8) !BrowserEngine {
    var html: std.ArrayList(u8) = .empty;
    defer html.deinit(testing.allocator);
    try html.print(testing.allocator, "<!doctype html><style id=big>{s}</style><style>#one {{ color: rgb(0, 0, 7) }}</style><p id=one>One</p><p id=two>Two</p>", .{css});
    var engine = try BrowserEngine.init(testing.allocator, .{ .viewport_width = 320, .viewport_height = 240 });
    errdefer engine.deinit();
    try engine.navigateHtml(page_url, html.items);
    return engine;
}

test "a style sheet of some megabytes applies to its end" {
    var css: std.ArrayList(u8) = .empty;
    defer css.deinit(testing.allocator);
    var i: usize = 0;
    while (css.items.len < 3 << 20) : (i += 1) try css.print(testing.allocator, ".utility-class-{d}:hover > .item {{ margin: 1px 2px; background: url(image-{d}.png) no-repeat }}\n", .{ i, i });
    try css.appendSlice(testing.allocator, "#two { color: rgb(0, 0, 5); width: 77px }");
    var engine = try openWith(css.items);
    defer engine.deinit();
    try expectJs(&engine, "getComputedStyle(document.getElementById('two')).color", "rgb(0, 0, 5)");
    try testing.expectEqual(77, (try engine.elementRectById("two")).?.w);
    try testing.expectEqual(0, reports(&engine));
}

test "the console tells once of a style sheet over a limit, and the others apply" {
    const large = try testing.allocator.alloc(u8, (4 << 20) + 1);
    defer testing.allocator.free(large);
    @memset(large, ' ');
    const many = "#two{color:red}";
    const rules = try testing.allocator.alloc(u8, 65_537 * many.len);
    defer testing.allocator.free(rules);
    for (0..65_537) |i| @memcpy(rules[i * many.len ..][0..many.len], many);
    for ([_][]const u8{ large, rules }) |css| {
        var engine = try openWith(css);
        defer engine.deinit();
        for (0..3) |_| {
            try expectJs(&engine, "document.getElementById('one').textContent += '.'; getComputedStyle(document.getElementById('one')).color", "rgb(0, 0, 7)");
            _ = (try engine.elementRectById("two")).?;
        }
        try expectJs(&engine, "getComputedStyle(document.getElementById('two')).color", "rgb(0, 0, 0)");
        try testing.expectEqual(1, reports(&engine));
        _ = try engine.evalJs("document.getElementById('big').textContent = '#two { color: rgb(0, 0, 3) }'");
        try expectJs(&engine, "getComputedStyle(document.getElementById('two')).color", "rgb(0, 0, 3)");
        try testing.expectEqual(1, reports(&engine));
    }
}

test "all of a hundred style sheets apply" {
    var engine = try openWith("");
    defer engine.deinit();
    _ = try engine.evalJs("for (let i = 0; i < 100; i++) { const s = document.createElement('style'); s.textContent = '#two { width: ' + (i + 1) + 'px }'; document.body.appendChild(s); }");
    try testing.expectEqual(100, (try engine.elementRectById("two")).?.w);
    try expectJs(&engine, "getComputedStyle(document.getElementById('two')).width", "100px");
}

test "the style sheets of script count for the same limits" {
    var engine = try openWith("");
    defer engine.deinit();
    _ = try engine.evalJs(
        \\var made = (rule) => { const sheet = new CSSStyleSheet(); sheet.replaceSync(rule); return sheet; };
        \\var width = () => getComputedStyle(document.getElementById('two')).width;
        \\document.adoptedStyleSheets = Array.from({ length: 100 }, (_, i) => made('#two { width: ' + (i + 1) + 'px }'));
    );
    try testing.expectEqual(100, (try engine.elementRectById("two")).?.w);
    try expectJs(&engine, "width()", "100px");
    _ = try engine.evalJs("var large = []");
    for (0..20) |_| {
        _ = try engine.evalJs("for (let i = 0; i < 4; i++) ({ i }); large.push(made('#two { width: ' + (large.length + 1) + 'px; color: rgb(0, 0, ' + (large.length + 1) + '); --x: \"' + 'x'.repeat(900000) + '\" }'))");
        engine.state.js.inner.heap.hurry();
    }
    _ = try engine.evalJs("document.adoptedStyleSheets = large; large = null");
    try expectJs(&engine, "width()", "18px");
    // Only the width needs the layout.
    try expectJs(&engine, "getComputedStyle(document.getElementById('two')).color", "rgb(0, 0, 18)");
    try testing.expectEqual(18, (try engine.elementRectById("two")).?.w);
    try testing.expectEqual(1, reports(&engine));
    _ = try engine.evalJs("document.adoptedStyleSheets = []; var sheet = document.getElementById('big').sheet; sheet.insertRule('#two { width: 6px }')");
    for (0..5) |_| {
        try expectJs(&engine, "width()", "6px");
        _ = try engine.evalJs("for (let i = 0; i < 4; i++) ({ i }); sheet.insertRule('#one { --x: \"' + 'x'.repeat(900000) + '\" }')");
        engine.state.js.inner.heap.hurry();
    }
    try testing.expect(!std.mem.eql(u8, (try engine.evalJs("width()")).string.bytes, "6px"));
    try testing.expectEqual(2, reports(&engine));
    _ = try engine.evalJs("sheet.deleteRule(0); sheet.insertRule('#two { width: 7px }', sheet.cssRules.length)");
    try expectJs(&engine, "width()", "7px");
}
