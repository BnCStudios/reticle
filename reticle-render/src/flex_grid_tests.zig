//! Sizes that flex and grid layout take from heights, ratios, tables and alignment, in a viewport of
//! 320 x 240. The expected boxes follow from the specifications.

const std = @import("std");
const render = @import("render");

const Expected = struct { []const u8, [4]f32 };

/// Compares border boxes by element id.
pub fn expectBoxes(body: []const u8, expected: []const Expected) !void {
    const html = try std.mem.concat(std.testing.allocator, u8, &.{ "<body style='margin:0'>", body });
    defer std.testing.allocator.free(html);
    var page = try render.buildPage(std.testing.allocator, html, .{ .viewport_width = 320, .viewport_height = 240 });
    defer page.deinit();
    var differs = false;
    for (expected) |want| {
        const id = page.findLayoutNodeById(want[0]) orelse return error.TestUnexpectedResult;
        const b = page.tree.nodes.items[id].geom.border;
        const got: [4]f32 = .{ b.x, b.y, b.w, b.h };
        if (std.mem.eql(f32, &want[1], &got)) continue;
        std.debug.print("#{s}: expected {any}, found {any}\n", .{ want[0], want[1], got });
        differs = true;
    }
    try std.testing.expect(!differs);
}

test "a percentage flex-basis in a column refers to the height that the line gives it" {
    try expectBoxes(
        \\<div style="display:flex;height:100px"><div style="display:flex;flex-direction:column"><div id="a" style="flex:0 0 50%;width:20px"></div><div id="b" style="flex:0 0 25%"></div></div></div>
        \\<div style="display:flex;flex-direction:column;height:80px"><div style="flex:1;display:flex"><div style="width:30px"><div id="c" style="height:50%"></div></div></div></div>
        \\<div style="display:flex"><div style="display:flex;flex-direction:column"><div id="d" style="flex:0 0 50%;min-height:0;width:20px"><div style="height:40px"></div></div></div></div>
        \\<div style="display:flex"><div style="display:flex;flex-direction:column"><div style="width:30px"><div style="height:40px"></div><div id="e" style="height:50%"></div></div></div></div>
    , &.{
        .{ "a", .{ 0, 0, 20, 50 } },   .{ "b", .{ 0, 50, 20, 25 } },  .{ "c", .{ 0, 100, 30, 40 } },
        .{ "d", .{ 0, 180, 20, 20 } }, .{ "e", .{ 0, 260, 30, 20 } },
    });
}

test "the height of a box with a ratio decides how wide a line around it is" {
    try expectBoxes(
        \\<div style="display:flex"><div id="a"><div id="b" style="aspect-ratio:2;height:40px"></div></div></div>
        \\<div style="display:flex;align-items:flex-start"><div id="c" style="aspect-ratio:1;min-height:50px;padding:5px"></div><div id="d" style="aspect-ratio:1;max-height:20px"><div style="width:60px;height:5px"></div></div><div id="e" style="aspect-ratio:1;box-sizing:border-box;min-height:50px;padding:5px"></div></div>
    , &.{
        .{ "a", .{ 0, 0, 80, 40 } },   .{ "b", .{ 0, 0, 80, 40 } },   .{ "c", .{ 0, 40, 60, 60 } },
        .{ "d", .{ 60, 40, 20, 20 } }, .{ "e", .{ 80, 40, 50, 50 } },
    });
}

test "safe alignment keeps the start of what does not fit in sight" {
    try expectBoxes(
        \\<div style="display:flex;width:50px;height:20px;justify-content:safe center;align-items:safe center"><div id="a" style="flex:none;width:80px;height:30px"></div></div>
        \\<div style="display:flex;width:50px;height:20px;justify-content:unsafe center;align-items:center"><div id="b" style="flex:none;width:80px;height:30px"></div></div>
        \\<div style="display:flex;width:50px;height:20px;align-items:center;flex-direction:row-reverse;justify-content:safe flex-start"><div id="c" style="flex:none;width:80px;height:30px;align-self:safe end"></div></div>
        \\<div style="display:flex;flex-wrap:wrap-reverse;width:50px;height:20px;align-content:safe center"><div id="d" style="width:50px;height:30px"></div></div>
        \\<div style="display:flex;width:50px;height:20px;justify-content:safe center;align-items:safe center"><div id="e" style="flex:none;width:10px;height:10px"></div></div>
    , &.{
        .{ "a", .{ 0, 0, 80, 30 } },  .{ "b", .{ -15, 15, 80, 30 } }, .{ "c", .{ 0, 40, 80, 30 } },
        .{ "d", .{ 0, 60, 50, 30 } }, .{ "e", .{ 20, 85, 10, 10 } },
    });
}

test "safe alignment in a grid" {
    try expectBoxes(
        \\<div style="display:grid;grid-template:20px/50px;justify-items:safe center;align-items:safe end"><div id="a" style="width:80px;height:30px"></div></div>
        \\<div style="display:grid;grid-template:20px/50px;justify-items:center;align-items:safe end"><div id="b" style="width:80px;height:30px;align-self:end"></div></div>
        \\<div style="display:grid;grid-template:30px/80px;width:50px;height:20px;justify-content:safe center;align-content:safe end"><div id="c"></div></div>
        \\<div style="display:grid;grid-template:30px/80px;width:50px;height:20px;justify-content:center;align-content:end"><div id="d"></div></div>
    , &.{
        .{ "a", .{ 0, 0, 80, 30 } },    .{ "b", .{ -15, 10, 80, 30 } }, .{ "c", .{ 0, 40, 80, 30 } },
        .{ "d", .{ -15, 50, 80, 30 } },
    });
}

test "cells without a row are as wide as their content" {
    try expectBoxes(
        \\<div style="display:flex;width:300px"><div id="a" style="display:table"><div style="display:table-cell"><div style="width:30px;height:10px"></div></div><div style="display:table-cell"><div style="width:40px;height:10px"></div></div></div></div>
        \\<div style="display:flex;width:300px"><div id="b" style="display:table;flex:1 1 0;width:10px"><div style="display:table-cell"><div style="width:30px;height:10px"></div></div></div></div>
        \\<div style="display:flex;width:20px"><div id="c" style="display:table;min-width:0"><div style="display:table-cell"><div style="width:30px;height:10px"></div></div></div></div>
    , &.{
        .{ "a", .{ 0, 0, 70, 10 } }, .{ "b", .{ 0, 10, 300, 10 } }, .{ "c", .{ 0, 20, 30, 10 } },
    });
}

test "a table fills its grid area" {
    try expectBoxes(
        \\<div style="display:grid;grid-template:40px/100px;justify-items:stretch"><div id="a" style="display:table"><div style="display:table-cell"><div style="width:30px;height:10px"></div></div></div></div>
        \\<div style="display:grid;grid-template:40px/100px;justify-items:start"><div id="b" style="display:table"><div style="display:table-cell"><div style="width:30px;height:10px"></div></div></div></div>
        \\<div id="c" style="display:table"><div style="display:table-cell"><div style="width:30px;height:10px"></div></div></div>
    , &.{
        .{ "a", .{ 0, 0, 100, 40 } }, .{ "b", .{ 0, 40, 30, 40 } }, .{ "c", .{ 0, 80, 30, 10 } },
    });
}

test "a flex or grid container with a ratio is a definite height for its items" {
    try expectBoxes(
        \\<div id="a" style="display:grid;width:100px;aspect-ratio:2"><div id="b" style="width:50%;height:50%"></div></div>
        \\<div id="c" style="display:flex;width:100px;aspect-ratio:2;align-items:flex-end"><div id="d" style="width:10px;height:10px"></div></div>
        \\<div id="e" style="display:flex;width:100px;aspect-ratio:2"><div id="f" style="width:10px;height:70px"></div></div>
    , &.{
        .{ "a", .{ 0, 0, 100, 50 } }, .{ "b", .{ 0, 0, 50, 25 } },    .{ "c", .{ 0, 50, 100, 50 } },
        .{ "d", .{ 0, 90, 10, 10 } }, .{ "e", .{ 0, 100, 100, 70 } }, .{ "f", .{ 0, 100, 10, 70 } },
    });
}

test "fit-content() with a percentage" {
    try expectBoxes(
        \\<div style="display:grid;width:200px;grid-template-columns:fit-content(20%) fit-content(50%) 10px;justify-content:start"><div id="a" style="height:10px"><span style="display:inline-block;width:30px;height:5px"></span><span style="display:inline-block;width:30px;height:5px"></span></div><div id="b"><div style="width:30px;height:5px"></div></div><div id="c"></div></div>
        \\<div style="display:grid;grid-template-rows:fit-content(50%);align-content:stretch"><div id="d"><div style="height:30px"></div></div></div>
        \\<div style="display:grid;min-height:100px;grid-template-rows:fit-content(20%)"><div id="e"><div style="height:30px"></div></div></div>
        \\<div style="display:grid;grid-template-rows:fit-content(20px) fit-content(20px)"><div id="f" style="min-height:0"><div style="height:30px"></div></div><div id="g" style="min-height:25px;padding:1px"><div style="height:30px"></div></div></div>
    , &.{
        .{ "a", .{ 0, 0, 40, 10 } },    .{ "b", .{ 40, 0, 30, 10 } },  .{ "c", .{ 70, 0, 10, 10 } },
        .{ "d", .{ 0, 10, 320, 30 } },  .{ "e", .{ 0, 40, 320, 30 } }, .{ "f", .{ 0, 140, 320, 20 } },
        .{ "g", .{ 0, 160, 320, 27 } },
    });
}

test "percentages of rows and gaps refer to the height that the rows made" {
    try expectBoxes(
        \\<div id="g" style="display:grid;width:100px;grid-template-rows:50% 25%"><div id="a" style="height:40px"></div><div id="b" style="height:20px"></div></div>
        \\<div id="h" style="display:grid;width:100px;row-gap:10%"><div id="c" style="height:40px"></div><div id="d" style="height:60px"></div></div>
        \\<div id="i" style="display:grid;width:100px;grid-auto-rows:minmax(10px,50%)"><div id="e"></div><div id="f" style="height:20px"></div></div>
    , &.{
        .{ "g", .{ 0, 0, 100, 60 } },   .{ "a", .{ 0, 0, 100, 40 } },   .{ "b", .{ 0, 30, 100, 20 } },
        .{ "h", .{ 0, 60, 100, 100 } }, .{ "c", .{ 0, 60, 100, 40 } },  .{ "d", .{ 0, 110, 100, 60 } },
        .{ "i", .{ 0, 160, 100, 30 } }, .{ "e", .{ 0, 160, 100, 15 } }, .{ "f", .{ 0, 175, 100, 20 } },
    });
}

test "a baseline outside of a box makes its line no larger" {
    try expectBoxes(
        \\<div id="a" style="display:flex;width:100px;align-items:baseline"><div id="b" style="height:50px;width:20px"><div style="margin-top:80px">a</div></div></div>
        \\<div id="c" style="display:grid;width:100px;align-items:baseline"><div id="d" style="height:50px;width:20px"><div style="margin-top:80px">a</div></div></div>
    , &.{
        .{ "a", .{ 0, 0, 100, 50 } },
        .{ "b", .{ 0, 0, 20, 50 } },
        .{ "c", .{ 0, 50, 100, 50 } },
        .{ "d", .{ 0, 50, 20, 50 } },
    });
}

test "of two spans the first one counts" {
    try expectBoxes(
        \\<div style="display:grid;width:100px;grid-template-columns:10px 20px 30px;grid-auto-rows:5px"><div id="a" style="grid-column:span 2/span 3;grid-row:span 3/span 1"></div></div>
    , &.{.{ "a", .{ 0, 0, 30, 15 } }});
}

test "a clipped box keeps the size of its content where a scrolling one gives it up" {
    try expectBoxes(
        \\<div style="display:flex;width:50px"><div id="a" style="overflow:clip"><div style="width:80px;height:5px"></div></div></div>
        \\<div style="display:flex;width:50px"><div id="b" style="overflow:hidden"><div style="width:80px;height:5px"></div></div></div>
        \\<div style="display:flex;width:50px"><div id="c" style="overflow-x:clip;overflow-y:hidden"><div style="width:80px;height:5px"></div></div></div>
        \\<div style="display:grid;width:50px"><div id="d" style="overflow:clip"><div style="width:80px;height:5px"></div></div></div>
        \\<div style="display:flex;flex-direction:column;height:10px"><div id="e" style="overflow:clip"><div style="height:30px"></div></div></div>
        \\<div style="display:grid;grid-template-rows:fit-content(0px);width:50px"><div id="f" style="overflow:clip"><div style="height:30px"></div></div></div>
        \\<div style="display:grid;grid-template-rows:fit-content(0px);width:50px"><div id="h" style="overflow:hidden"><div style="height:30px"></div></div></div>
    , &.{
        .{ "a", .{ 0, 0, 80, 5 } },  .{ "b", .{ 0, 5, 50, 5 } },    .{ "c", .{ 0, 10, 80, 5 } },
        .{ "d", .{ 0, 15, 80, 5 } }, .{ "e", .{ 0, 20, 320, 30 } }, .{ "f", .{ 0, 30, 50, 30 } },
        .{ "h", .{ 0, 60, 50, 0 } },
    });
}

test "a page that clips its overflow can still be scrolled by scripts" {
    var page = try render.buildPage(std.testing.allocator, "<body style='overflow:clip'>", .{ .viewport_width = 320, .viewport_height = 240 });
    defer page.deinit();
    const root = page.tree.nodes.items[0].style;
    try std.testing.expect(root.overflow_x == .hidden and root.overflow_y == .hidden);
}

test "a vertical baseline with fractional margins and zero width" {
    var page = try render.buildPage(std.testing.allocator,
        \\<div style="display:grid;justify-items:baseline"><div id="x" style="writing-mode:vertical-rl;overflow:hidden;width:0;margin:0 .2px 0 .3px">x</div></div>
    , .{});
    defer page.deinit();
    const id = page.findLayoutNodeById("x").?;
    try std.testing.expectEqual(0, page.tree.nodes.items[id].geom.border.w);
}

test "inline margins surround the fragments without moving the wrapper twice" {
    try expectBoxes(
        \\<style>div{font-size:0;width:60px}i{display:inline-block;width:20px;height:10px}</style>
        \\<div><span style="margin:0 5px 0 10px"><i id=a></i></span><i id=b></i></div>
        \\<div><span style="margin-left:-5px"><i id=c></i></span></div>
    , &.{ .{ "a", .{ 10, 0, 20, 10 } }, .{ "b", .{ 35, 0, 20, 10 } }, .{ "c", .{ -5, 10, 20, 10 } } });
}

test "negative outer widths count before wrapping inline boxes" {
    try expectBoxes(
        \\<style>div{font-size:0;width:40px}i{display:inline-block;width:50px;height:10px}</style>
        \\<div><i></i><span style="margin-left:-30px"><i id=a style="width:30px"></i></span></div>
        \\<div><i></i><i id=b style="width:10px;margin-left:-20px"></i></div>
    , &.{ .{ "a", .{ -30, 10, 30, 10 } }, .{ "b", .{ 30, 20, 10, 10 } } });
}

test "inline padding and signed margins contribute their combined width" {
    try expectBoxes(
        \\<style>div{font-size:0;width:40px}i{display:inline-block;width:20px;height:10px}</style>
        \\<div><span style="margin:-4px;padding:4px"><i id=a></i></span><i id=b></i></div>
        \\<div><span style="padding-left:8px"><i id=c></i></span></div>
    , &.{ .{ "a", .{ 0, 0, 20, 10 } }, .{ "b", .{ 20, 0, 20, 10 } }, .{ "c", .{ 8, 10, 20, 10 } } });
}

test "collapsible spaces before an inline edge are trimmed only at line end" {
    var page = try render.buildPage(std.testing.allocator,
        \\<style>span{padding-right:8px}div{white-space:nowrap}</style>
        \\<div><span id=a>abc </span>more</div>
        \\<div><span id=b>abc </span></div>
        \\<div><span id=c>abc</span></div>
    , .{});
    defer page.deinit();
    const nodes = page.tree.nodes.items;
    const a = nodes[page.findLayoutNodeById("a").?].geom.border;
    const b = nodes[page.findLayoutNodeById("b").?].geom.border;
    const c = nodes[page.findLayoutNodeById("c").?].geom.border;
    try std.testing.expect(a.w > b.w);
    try std.testing.expectEqual(c.w, b.w);
}

test "inline edges keep their width while spaces collapse across them" {
    var page = try render.buildPage(std.testing.allocator,
        \\<style>span{margin-left:5px}b{padding-left:3px}i{display:inline-block;width:5px;height:5px}</style>
        \\<div><span><b> x<i id=a></i></b></span></div>
        \\<div><span><b>x<i id=b></i></b></span></div>
        \\<div>y <span><b> x<i id=c></i></b></span></div>
        \\<div>y <span><b>x<i id=d></i></b></span></div>
        \\<div style="white-space:pre"><span><b> x<i id=e></i></b></span></div>
    , .{});
    defer page.deinit();
    const nodes = page.tree.nodes.items;
    const a = nodes[page.findLayoutNodeById("a").?].geom.border.x;
    const b = nodes[page.findLayoutNodeById("b").?].geom.border.x;
    const c = nodes[page.findLayoutNodeById("c").?].geom.border.x;
    const d = nodes[page.findLayoutNodeById("d").?].geom.border.x;
    const e = nodes[page.findLayoutNodeById("e").?].geom.border.x;
    try std.testing.expectEqual(b, a);
    try std.testing.expectEqual(d, c);
    try std.testing.expect(e > b);
}
