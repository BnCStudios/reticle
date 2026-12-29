//! From authored styles to boxes. The expected boxes are those of Chrome in a 320 x 240 viewport.

const std = @import("std");
const render = @import("render");
const layout_mod = @import("layout");
const css = @import("css");
const font = @import("font");

const testing = std.testing;

const Expected = struct { []const u8, [4]f32 };

fn load(html: []const u8) !render.PageContext {
    return render.buildPage(testing.allocator, html, .{ .viewport_width = 320, .viewport_height = 240 });
}

/// Compares border boxes by element id.
fn expectBoxes(html: []const u8, expected: []const Expected) !void {
    var page = try load(html);
    defer page.deinit();
    for (expected) |e| {
        const id = page.findLayoutNodeById(e[0]) orelse {
            std.debug.print("#{s} has no box\n", .{e[0]});
            return error.TestUnexpectedResult;
        };
        const b = page.tree.nodes.items[id].geom.border;
        testing.expectEqual(e[1], [4]f32{ b.x, b.y, b.w, b.h }) catch |err| {
            std.debug.print("border box of #{s}\n", .{e[0]});
            return err;
        };
    }
}

test "the body has a margin, and paragraphs keep theirs between blocks" {
    try expectBoxes("<div id=a style='height:50px'></div><p id=p style='height:30px'></p>", &.{
        .{ "a", .{ 8, 8, 304, 50 } }, .{ "p", .{ 8, 74, 304, 30 } },
    });
}

test "percentages of margins, paddings and heights use the containing block" {
    try expectBoxes(
        \\<body style="margin:0"><div id="a" style="width:50%;height:160px"><div id="b" style="width:25%;height:50%;margin-left:10%"></div>
        \\<div id="c" style="width:75%;height:25%;padding-left:5%"></div></div>
    , &.{ .{ "a", .{ 0, 0, 160, 160 } }, .{ "b", .{ 16, 0, 40, 80 } }, .{ "c", .{ 0, 80, 128, 40 } } });
}

test "calc, min and max resolve with their percentages" {
    try expectBoxes(
        \\<body style="margin:0"><div style="height:100px"><div id="a" style="width:calc(100% - 80px);height:calc(10% + 5px)"></div>
        \\<div id="b" style="width:min(50%, 90px);height:max(10%, 20px);margin-left:clamp(4px, 5%, 9px)"></div></div>
    , &.{ .{ "a", .{ 0, 0, 240, 15 } }, .{ "b", .{ 9, 15, 90, 20 } } });
}

test "auto margins centre a block" {
    try expectBoxes("<body style=\"margin:0\"><div id=a style='width:100px;height:9px;margin:0 auto'></div><div id=b style='width:100px;height:9px;margin-left:auto'></div>", &.{
        .{ "a", .{ 110, 0, 100, 9 } }, .{ "b", .{ 220, 9, 100, 9 } },
    });
}

test "a border without a colour has the text colour, and one without a style takes no space" {
    var page = try load("<body style=\"margin:0;color:#0a141e\"><div id=a style='height:4px;border-top:8px solid'></div><div id=b style='height:4px;border-width:8px'></div>");
    defer page.deinit();
    const a = page.findLayoutNodeById("a").?;
    const b = page.findLayoutNodeById("b").?;
    try testing.expectEqual(12, page.tree.nodes.items[a].geom.border.h);
    try testing.expectEqual(layout_mod.Color{ .r = 10, .g = 20, .b = 30, .a = 255 }, page.tree.nodes.items[a].style.border_color);
    try testing.expectEqual(4, page.tree.nodes.items[b].geom.border.h);
}

test "grid items take the named lines, and the cursor does not go back" {
    try expectBoxes(
        \\<body style="margin:0"><div style="display:grid;width:300px;grid-template-columns:1fr 2fr 60px;gap:10px 15px">
        \\<div id="a" style="height:40px"></div><div id="b"></div><div id="c" style="grid-column:3;height:20px"></div>
        \\<div id="d" style="grid-column:2 / 4;height:50px"></div><div id="e" style="grid-column:-2 / -1;grid-row:1"></div>
        \\<div id="f" style="height:5px"></div></div>
    , &.{
        .{ "a", .{ 0, 0, 70, 40 } },    .{ "b", .{ 85, 0, 140, 40 } }, .{ "c", .{ 240, 50, 60, 20 } },
        .{ "d", .{ 85, 80, 215, 50 } }, .{ "e", .{ 240, 0, 60, 40 } }, .{ "f", .{ 0, 140, 70, 5 } },
    });
}

test "the viewport takes the background and the overflow of the body" {
    var page = try load("<body style=\"margin:20px;background-color:#102030;overflow:hidden\"><div id=a style='height:10px'></div>");
    defer page.deinit();
    const blue: layout_mod.Color = .{ .r = 16, .g = 32, .b = 48, .a = 255 };
    const nodes = page.tree.nodes.items;
    try testing.expectEqual(blue, nodes[0].style.background_color);
    try testing.expectEqual(layout_mod.Overflow.hidden, nodes[0].style.overflow_y);
    for (nodes[1..]) |n| {
        try testing.expect(!n.style.background_color.isVisible());
        try testing.expectEqual(layout_mod.Overflow.visible, n.style.overflow_y);
    }
}

test "the root element keeps its background from the body" {
    var page = try load("<html style=\"background-color:#ff0000\"><body id=b style=\"background-color:#00ff00;height:10px\">");
    defer page.deinit();
    const body = page.findLayoutNodeById("b").?;
    try testing.expectEqual(layout_mod.Color{ .r = 255, .g = 0, .b = 0, .a = 255 }, page.tree.nodes.items[0].style.background_color);
    try testing.expectEqual(layout_mod.Color{ .r = 0, .g = 255, .b = 0, .a = 255 }, page.tree.nodes.items[body].style.background_color);
}

test "closed details show their summary, and contents puts the children in the place of the box" {
    var page = try load(
        \\<details><summary id="s">x</summary><div id="hidden">y</div></details><details open><div id="shown">z</div></details>
        \\<section id="gone" style="display:contents;color:#010203"><div id="child">t</div></section><div id="h" hidden>u</div>
    );
    defer page.deinit();
    for ([_][]const u8{ "s", "shown", "child" }) |id| try testing.expect(page.findLayoutNodeById(id) != null);
    for ([_][]const u8{ "hidden", "gone", "h" }) |id| try testing.expect(page.findLayoutNodeById(id) == null);
    const child = page.findLayoutNodeById("child").?;
    try testing.expectEqual(layout_mod.Color{ .r = 1, .g = 2, .b = 3, .a = 255 }, page.tree.nodes.items[child].style.color);
}

test "a point outside every box hits the root element" {
    var page = try load("<div id=a style='height:10px'></div>");
    defer page.deinit();
    try testing.expectEqualStrings("html", render.hitTestPage(&page, 2, 200).?.tag);
    try testing.expectEqualStrings("a", render.hitTestPage(&page, 20, 10).?.id.?);
}

test "a check box without a style of its own is still drawn" {
    var page = try load("<body style=\"margin:0\"><input id=a type=checkbox><input id=b type=checkbox style='background:#0a141e'>");
    defer page.deinit();
    const a = page.tree.nodes.items[page.findLayoutNodeById("a").?];
    const b = page.tree.nodes.items[page.findLayoutNodeById("b").?];
    try testing.expectEqual(13, a.geom.border.w);
    try testing.expectEqual(1, a.style.border.top);
    try testing.expectEqual(0, b.style.border.top);
}

test "a gradient of the body covers the viewport" {
    const html = "<body style='margin:20px;background:linear-gradient(to right, rgb(0,0,200), rgb(0,0,200))'><div style='height:10px'></div>";
    var page = try render.renderPage(testing.allocator, html, .{ .viewport_width = 60, .viewport_height = 80 });
    defer page.deinit();
    for ([_][2]u32{ .{ 1, 1 }, .{ 30, 25 }, .{ 58, 78 } }) |at| {
        const pixel = page.framebuffer.getPixel(at[0], at[1]);
        try testing.expectEqual([3]u8{ 0, 0, 200 }, [3]u8{ pixel.r, pixel.g, pixel.b });
    }
}

test "all that the style sheet of the browser says is valid" {
    var sheet = try css.parser.parseStylesheet(testing.allocator, render.ua_stylesheet, .{});
    defer sheet.deinit();
    // It has longhands only, so that each declaration that counts sets one property.
    for (sheet.rules) |*rule| {
        errdefer for (rule.declarations) |d| std.debug.print("{s}: {s}\n", .{ d.property, d.value });
        try testing.expectEqual(rule.declarations.len, rule.settings.len);
    }
}

test "ex and ch are measures of the chosen font" {
    const file = try font.synthetic.build(testing.allocator, .{ .x_height = 750 });
    defer testing.allocator.free(file);
    var fonts: font.Library = .init(testing.allocator, .{});
    defer fonts.deinit();
    try fonts.addBytes(file);
    var page = try render.buildPage(testing.allocator, "<div id=a style='font: 20px Shapes; width: 4ex; height: 3ch'></div>", .{ .viewport_width = 320, .viewport_height = 240, .fonts = &fonts });
    defer page.deinit();
    const b = page.tree.nodes.items[page.findLayoutNodeById("a").?].geom.border;
    try testing.expectEqual([2]f32{ 60, 30 }, [2]f32{ b.w, b.h });
}
