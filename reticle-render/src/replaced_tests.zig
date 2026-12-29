//! Boxes whose content has a size of its own: images, frames, video and canvas.

const expectBoxes = @import("flex_grid_tests.zig").expectBoxes;

test "replaced boxes have a size of their own" {
    try expectBoxes(
        \\<div style="font-size:0"><video id="a"></video></div>
        \\<video id="b" style="display:block;width:200px;height:auto"></video>
        \\<iframe id="c" style="display:block;border:0;width:100px"></iframe>
        \\<iframe id="d" style="display:block;border:0;aspect-ratio:10"></iframe>
        \\<canvas id="e" style="display:block;width:40px"></canvas>
        \\<embed style="display:block"><embed id="f" src="x" style="display:block;width:40px;height:4px">
        \\<canvas id="g" width="60" height="20" style="display:block;aspect-ratio:2"></canvas>
        \\<canvas id="h" width="60" height="20" style="display:block;aspect-ratio:auto 2"></canvas>
        \\<canvas id="i" width="60" height="20" style="display:block;max-height:10px"></canvas>
    , &.{
        .{ "a", .{ 0, 0, 300, 150 } },
        .{ "b", .{ 0, 150, 200, 150 } },
        .{ "c", .{ 0, 300, 100, 150 } },
        .{ "d", .{ 0, 450, 320, 32 } },
        .{ "e", .{ 0, 482, 40, 20 } },
        .{ "f", .{ 0, 502, 40, 4 } },
        .{ "g", .{ 0, 506, 60, 30 } },
        .{ "h", .{ 0, 536, 60, 20 } },
        .{ "i", .{ 0, 556, 30, 10 } },
    });
}

test "the size attributes of replaced elements give way to the style" {
    try expectBoxes(
        \\<iframe id="a" width="90" height="40" style="display:block;border:0"></iframe>
        \\<iframe id="b" width="50%" height="0" style="display:block;border:0"></iframe>
        \\<video id="c" width="60" height="20" style="display:block;width:30px;height:auto"></video>
        \\<img id="d" width="60" height="20" style="display:block;max-width:30px;height:auto">
        \\<img id="e" width="60" height="20" style="display:block;max-width:30px">
        \\<canvas id="f" width="60" height="20" style="display:block;height:5px"></canvas>
        \\<canvas id="g" width="x" height="-3" style="display:block;width:20px"></canvas>
    , &.{
        .{ "a", .{ 0, 0, 90, 40 } },
        .{ "b", .{ 0, 40, 160, 0 } },
        .{ "c", .{ 0, 40, 30, 10 } },
        .{ "d", .{ 0, 50, 30, 10 } },
        .{ "e", .{ 0, 60, 30, 20 } },
        .{ "f", .{ 0, 80, 15, 5 } },
        .{ "g", .{ 0, 85, 20, 10 } },
    });
}

test "an image that gives way to its container does not keep it wide" {
    try expectBoxes(
        \\<div style="display:grid;width:300px;grid-template-columns:auto 220px"><div id="a"><canvas id="b" width="500" height="50" style="display:block;max-width:100%"></canvas></div><div id="c"></div></div>
        \\<div id="d" style="float:left"><canvas id="e" width="90" height="30" style="display:block;width:50%"></canvas></div>
        \\<div id="f" style="clear:left;width:min-content"><canvas id="g" width="90" height="30" style="display:block;width:50%;min-width:10px"></canvas></div>
        \\<canvas id="h" width="90" height="30" style="display:block;width:20px;min-width:max-content"></canvas>
        \\<div style="font-size:0;width:100px"><canvas id="i" width="90" height="30" style="width:50%"></canvas></div>
    , &.{
        .{ "a", .{ 0, 0, 80, 8 } },
        .{ "b", .{ 0, 0, 80, 8 } },
        .{ "c", .{ 80, 0, 220, 8 } },
        .{ "d", .{ 0, 8, 90, 15 } },
        .{ "e", .{ 0, 8, 45, 15 } },
        .{ "f", .{ 0, 23, 10, 3.328125 } },
        .{ "g", .{ 0, 23, 10, 3.328125 } },
        .{ "h", .{ 0, 26.328125, 90, 30 } },
        .{ "i", .{ 0, 56.328125, 50, 16.65625 } },
    });
}

test "replaced boxes and tables keep their size between insets" {
    try expectBoxes(
        \\<div style="position:relative;height:40px;width:200px"><canvas id="a" width="30" height="10" style="position:absolute;inset:0"></canvas></div>
        \\<div style="position:relative;height:40px;width:200px"><div id="b" style="position:absolute;inset:0;display:table"><div style="width:20px;height:6px"></div></div></div>
        \\<div style="position:relative;height:40px;width:200px"><canvas id="c" width="30" height="10" style="position:absolute;inset:0;margin:auto"></canvas></div>
    , &.{
        .{ "a", .{ 0, 0, 30, 10 } },
        .{ "b", .{ 0, 40, 20, 6 } },
        .{ "c", .{ 85, 95, 30, 10 } },
    });
}

test "the size attributes follow the rules of HTML for numbers" {
    try expectBoxes(
        \\<iframe id="a" width=" 90px" height="7." style="display:block;border:0"></iframe>
        \\<iframe id="b" width="12.5%" height="-4" style="display:block;border:0"></iframe>
        \\<iframe id="c" width="2.5" height="wide" style="display:block;border:0"></iframe>
        \\<canvas id="d" width="+20.7" height="6px" style="display:block"></canvas>
        \\<canvas id="e" width="99999999999" height="6" style="display:block"></canvas>
        \\<canvas id="f" width="-1" height="0" style="display:block"></canvas>
    , &.{
        .{ "a", .{ 0, 0, 90, 7 } },
        .{ "b", .{ 0, 7, 40, 150 } },
        .{ "c", .{ 0, 157, 2.5, 150 } },
        .{ "d", .{ 0, 307, 20, 6 } },
        .{ "e", .{ 0, 313, 300, 6 } },
        .{ "f", .{ 0, 319, 300, 0 } },
    });
}

test "an SVG image has the size, the ratio or neither that it says" {
    try expectBoxes(
        \\<svg id="a" viewBox="0 0 4 1" style="display:block"></svg>
        \\<svg id="b" style="display:block"></svg>
        \\<svg id="c" viewBox="0 0 4 1" height="10" style="display:block"></svg>
        \\<svg id="d" viewBox="0 0 4 1" width="2em" height="1em" style="display:block;font-size:10px"></svg>
        \\<svg id="e" viewBox="0 0 4 1" width="50%" style="display:block"></svg>
        \\<svg id="f" width="30" height="10" style="display:block;width:60px;height:auto"></svg>
        \\<svg id="g" width="30" height="10" style="display:block;width:60px"></svg>
        \\<div id="h" style="float:left;display:flex"><svg id="i" viewBox="0 0 4 1" style="max-height:20px"></svg></div>
        \\<div style="clear:left;display:flex;width:50px"><svg id="j" viewBox="0 0 4 1" style="flex:none"></svg></div>
    , &.{
        .{ "a", .{ 0, 0, 320, 80 } },
        .{ "b", .{ 0, 80, 300, 150 } },
        .{ "c", .{ 0, 230, 40, 10 } },
        .{ "d", .{ 0, 240, 20, 10 } },
        .{ "e", .{ 0, 250, 160, 40 } },
        .{ "f", .{ 0, 290, 60, 20 } },
        .{ "g", .{ 0, 310, 60, 10 } },
        .{ "h", .{ 0, 320, 0, 0 } },
        .{ "i", .{ 0, 320, 0, 0 } },
        .{ "j", .{ 0, 320, 50, 12.5 } },
    });
}

test "an item of a flex container that is an image starts from its own size" {
    try expectBoxes(
        \\<div style="display:flex;width:200px"><canvas id="a" width="1" height="1" style="min-width:100px;flex:1 0 auto"></canvas><div id="b" style="flex:1 0 1px"></div></div>
        \\<div style="display:flex;flex-direction:column;height:60px;align-items:flex-start"><canvas id="c" width="1" height="1" style="min-height:30px;flex:1 0 auto"></canvas><div id="d" style="flex:1 0 1px;width:9px"></div></div>
        \\<div style="display:flex;width:10px"><canvas id="e" width="50" height="50" style="max-height:5px"></canvas></div>
        \\<div style="display:flex;width:10px"><canvas id="f" width="10" height="10" style="width:100px"></canvas></div>
        \\<div style="display:flex;width:10px"><canvas id="g" width="50" height="50" style="width:40px;height:20px"></canvas></div>
        \\<div style="display:flex;width:50px"><canvas id="h" width="40" height="20" style="width:100%;flex:0 0 10px"></canvas></div>
        \\<div style="display:flex;flex-direction:column;height:10px;width:50px;align-items:flex-start"><canvas id="i" width="50" height="50" style="max-width:5px"></canvas></div>
        \\<div style="display:flex;flex-direction:column;height:0;width:50px"><video id="j" style="height:200px"></video></div>
    , &.{
        .{ "a", .{ 0, 0, 100, 100 } },
        .{ "b", .{ 100, 0, 100, 100 } },
        .{ "c", .{ 0, 100, 30, 30 } },
        .{ "d", .{ 0, 130, 9, 30 } },
        .{ "e", .{ 0, 160, 5, 5 } },
        .{ "f", .{ 0, 165, 10, 10 } },
        .{ "g", .{ 0, 175, 20, 20 } },
        .{ "h", .{ 0, 195, 40, 20 } },
        .{ "i", .{ 0, 215, 5, 5 } },
        .{ "j", .{ 0, 225, 50, 150 } },
    });
}
