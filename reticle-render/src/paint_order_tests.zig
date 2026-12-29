//! Which of two boxes in the same place is seen. The answers are those of the pinned Chrome.

const std = @import("std");
const render = @import("render");
const testing = std.testing;

const head =
    \\<!doctype html><style>
    \\body { margin: 0 } #t { position: relative } #t div { width: 50px; height: 50px }
    \\#a { background-color: rgb(10, 0, 0) } #b { background-color: rgb(20, 0, 0) }
    \\</style>
;

fn expectOnTop(comptime expected: u8, comptime container: []const u8, comptime body: []const u8) !void {
    errdefer std.debug.print("{s}\n", .{body});
    var page = try render.renderPage(testing.allocator, head ++ "<main id=t style='" ++ container ++ "'>" ++ body ++ "</main>", .{
        .viewport_width = 60,
        .viewport_height = 60,
    });
    defer page.deinit();
    try testing.expectEqual(expected, page.framebuffer.getPixel(10, 10).r / 10 + 'a' - 1);
}

test "items of a flex or grid container are painted one after the other, in their order" {
    const flex = "display:flex";
    try expectOnTop('a', flex, "<div id=a style='order:1;margin-right:-50px'></div><div id=b style='margin-right:-50px'></div>");
    try expectOnTop('a', "display:grid;grid-template:50px/50px", "<div id=a style='order:1;grid-area:1/1'></div><div id=b style='grid-area:1/1'></div>");
    try expectOnTop('a', flex, "<div id=a style='order:1;z-index:0;margin-right:-50px'></div><div id=b style='z-index:0;margin-right:-50px'></div>");
    // What is inside goes with its item, and `float` does nothing.
    try expectOnTop('a', flex, "<div style='order:1;width:0'><div id=a style='position:absolute;left:0'></div></div><div style='width:0'><div id=b style='position:absolute;left:0'></div></div>");
    try expectOnTop('b', flex, "<div id=a style='float:left;margin-right:-50px'></div><div id=b></div>");
    try expectOnTop('b', flex, "<div style='margin-right:-50px'><div style='height:0'><span id=a style='display:inline-block;width:50px;height:50px'></span></div></div><div id=b></div>");
}

test "the order of a box out of flow is that of the document" {
    try expectOnTop('b', "display:flex", "<div id=a style='position:absolute;order:1'></div><div id=b style='position:absolute'></div>");
    try expectOnTop('a', "display:flex", "<div id=a style='position:relative;order:1;margin-right:-50px'></div><div id=b style='position:absolute;order:2'></div>");
    try expectOnTop('b', "display:flex", "<div id=a style='position:relative;margin-right:-50px'></div><div id=b style='position:absolute;order:-1'></div>");
}

test "items cover the blocks and floats beside their container" {
    const before = "<div style='display:flex;height:0'><div id=a></div></div>";
    try expectOnTop('a', "display:flow-root", before ++ "<div id=b></div>");
    try expectOnTop('a', "display:flow-root", before ++ "<div id=b style='float:left'></div>");
    try expectOnTop('b', "display:flow-root", before ++ "<span id=b style='display:inline-block;width:50px;height:50px;vertical-align:top'></span>");
}
