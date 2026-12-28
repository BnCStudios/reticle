//! Boxes with `aspect-ratio`, and what their heights mean for the widths of the boxes around them.

const expectBoxes = @import("flex_grid_tests.zig").expectBoxes;

test "limits of the height act on the width through the ratio" {
    try expectBoxes(
        \\<div id="a" style="aspect-ratio:3;max-height:20px"></div>
        \\<div id="b" style="aspect-ratio:6;min-height:60px"></div>
        \\<div id="c" style="float:left;aspect-ratio:2;min-height:10px"></div>
        \\<div id="d" style="clear:left;display:grid;aspect-ratio:3;max-height:20px"><div id="e" style="height:70px"></div></div>
        \\<div id="f" style="box-sizing:border-box;padding:2px 10px;aspect-ratio:2;max-height:20px"></div>
    , &.{
        .{ "a", .{ 0, 0, 60, 20 } },
        .{ "b", .{ 0, 20, 360, 60 } },
        .{ "c", .{ 0, 80, 20, 10 } },
        .{ "d", .{ 0, 90, 60, 20 } },
        .{ "e", .{ 0, 90, 60, 70 } },
        .{ "f", .{ 0, 110, 40, 20 } },
    });
}

test "a box with a ratio is as large as its content unless that is told not to decide" {
    try expectBoxes(
        \\<div id="a" style="float:left;aspect-ratio:2;height:20px"><div style="width:75px;height:5px"></div></div>
        \\<div id="b" style="float:left;clear:left;aspect-ratio:2;height:20px;min-width:0"><div style="width:75px;height:5px"></div></div>
        \\<div id="c" style="float:left;clear:left;aspect-ratio:2;height:20px;overflow:hidden"><div style="width:75px;height:5px"></div></div>
        \\<div id="d" style="clear:left;aspect-ratio:2;height:20px"><div style="width:75px;height:5px"></div></div>
        \\<div id="e" style="width:40px;aspect-ratio:2"><div style="height:30px"></div></div>
        \\<div id="f" style="width:40px;aspect-ratio:2;min-height:0"><div style="height:30px"></div></div>
        \\<div id="g" style="width:max-content;aspect-ratio:2;height:20px"><div style="width:30px"></div></div>
    , &.{
        .{ "a", .{ 0, 0, 75, 20 } },
        .{ "b", .{ 0, 20, 40, 20 } },
        .{ "c", .{ 0, 40, 40, 20 } },
        .{ "d", .{ 0, 60, 75, 20 } },
        .{ "e", .{ 0, 80, 40, 30 } },
        .{ "f", .{ 0, 110, 40, 20 } },
        .{ "g", .{ 0, 130, 40, 20 } },
    });
}

test "a grid with a ratio shares out the height that it gives" {
    try expectBoxes(
        \\<div id="a" style="display:grid;width:240px;aspect-ratio:6;min-height:0"><div id="b" style="height:70px"></div></div>
        \\<div id="c" style="display:grid;width:240px;aspect-ratio:6;grid-template-rows:minmax(0,1fr) minmax(0,1fr)"><div id="d" style="height:35px"></div><div id="e" style="height:9px"></div></div>
        \\<div id="f" style="display:grid;width:240px;aspect-ratio:6"><div id="g" style="height:50px"></div></div>
        \\<div id="h" style="display:grid;width:120px;aspect-ratio:3;grid-template-rows:25% auto;align-items:end"><div id="i" style="height:4px"></div><div id="j" style="height:5px"></div></div>
    , &.{
        .{ "a", .{ 0, 0, 240, 40 } },
        .{ "b", .{ 0, 0, 240, 70 } },
        .{ "c", .{ 0, 40, 240, 40 } },
        .{ "d", .{ 0, 40, 240, 35 } },
        .{ "e", .{ 0, 60, 240, 9 } },
        .{ "f", .{ 0, 80, 240, 50 } },
        .{ "g", .{ 0, 80, 240, 50 } },
        .{ "h", .{ 0, 130, 120, 40 } },
        .{ "i", .{ 0, 136, 120, 4 } },
        .{ "j", .{ 0, 165, 120, 5 } },
    });
}

test "an item of a grid gets one size from the area and the other from its ratio" {
    try expectBoxes(
        \\<div style="display:grid;width:90px"><div id="a" style="aspect-ratio:3"></div></div>
        \\<div style="display:grid;grid-template:30px/90px"><div id="b" style="aspect-ratio:1;align-self:stretch"></div></div>
        \\<div style="display:grid;grid-template:30px/90px"><div id="c" style="aspect-ratio:1;place-self:stretch"></div></div>
        \\<div style="display:grid;grid-template:30px/90px"><div id="d" style="aspect-ratio:2;height:10px"></div></div>
        \\<div style="display:grid;grid-template:30px/90px"><div id="e" style="aspect-ratio:2;height:10px;justify-self:stretch"></div></div>
        \\<div style="display:grid;grid-template:30px/90px;justify-items:end"><div id="f" style="aspect-ratio:2;height:50%"></div></div>
    , &.{
        .{ "a", .{ 0, 0, 90, 30 } },
        .{ "b", .{ 0, 30, 30, 30 } },
        .{ "c", .{ 0, 60, 90, 30 } },
        .{ "d", .{ 0, 90, 20, 10 } },
        .{ "e", .{ 0, 120, 90, 10 } },
        .{ "f", .{ 60, 150, 30, 15 } },
    });
}

test "a container that shrinks to its content knows the heights in it" {
    try expectBoxes(
        \\<div id="a" style="float:left;display:flex;height:30px"><div id="b" style="aspect-ratio:2"></div><div id="c" style="aspect-ratio:1;height:50%"></div></div>
        \\<div id="d" style="float:left;clear:left;height:30px"><div id="e" style="aspect-ratio:2;height:100%"></div></div>
        \\<div id="f" style="float:left;clear:left;display:grid;grid-template-rows:30px"><div id="g" style="aspect-ratio:2;align-self:stretch"></div></div>
        \\<div id="h" style="float:left;clear:left;display:flex;height:30px"><div style="display:flex"><div id="i" style="aspect-ratio:3"></div></div></div>
        \\<div id="j" style="float:left;clear:left;display:flex;height:30px;align-items:center"><div id="k" style="aspect-ratio:2"><div style="width:8px;height:3px"></div></div></div>
        \\<div id="l" style="float:left;clear:left;display:flex;height:30px"><canvas id="m" width="10" height="5"></canvas></div>
    , &.{
        .{ "a", .{ 0, 0, 75, 30 } },
        .{ "b", .{ 0, 0, 60, 30 } },
        .{ "c", .{ 60, 0, 15, 15 } },
        .{ "d", .{ 0, 30, 60, 30 } },
        .{ "e", .{ 0, 30, 60, 30 } },
        .{ "f", .{ 0, 60, 60, 30 } },
        .{ "g", .{ 0, 60, 60, 30 } },
        .{ "h", .{ 0, 90, 90, 30 } },
        .{ "i", .{ 0, 90, 90, 30 } },
        .{ "j", .{ 0, 120, 8, 30 } },
        .{ "k", .{ 0, 133, 8, 4 } },
        .{ "l", .{ 0, 150, 60, 30 } },
        .{ "m", .{ 0, 150, 60, 30 } },
    });
}

test "between insets a ratio gives the size that they do not" {
    try expectBoxes(
        \\<div style="position:relative;height:40px;width:300px"><div id="a" style="position:absolute;top:0;bottom:0;aspect-ratio:3"></div></div>
        \\<div style="position:relative;height:40px;width:300px"><div id="b" style="position:absolute;inset:0;aspect-ratio:10"></div></div>
        \\<div style="position:relative;height:40px;width:300px"><div id="c" style="position:absolute;inset:0;width:50px;aspect-ratio:5"></div></div>
        \\<div style="position:relative;height:40px;width:300px"><div id="d" style="position:absolute;top:5px;bottom:5px;left:0;padding:0 4px;aspect-ratio:1"></div></div>
    , &.{
        .{ "a", .{ 0, 0, 120, 40 } },
        .{ "b", .{ 0, 40, 300, 30 } },
        .{ "c", .{ 0, 80, 50, 10 } },
        .{ "d", .{ 0, 125, 38, 30 } },
    });
}

test "a grid that grows beyond its ratio aligns its rows in the final height" {
    try expectBoxes(
        \\<div id="a" style="display:grid;width:50px;aspect-ratio:2;align-content:center"><div id="b" style="height:40px"></div></div>
        \\<div id="c" style="display:grid;width:50px;aspect-ratio:2;align-content:end;min-height:0"><div id="d" style="height:40px"></div></div>
        \\<div id="e" style="display:grid;width:50px;aspect-ratio:1;align-content:center"><div id="f" style="height:10px"></div></div>
    , &.{
        .{ "a", .{ 0, 0, 50, 40 } },
        .{ "b", .{ 0, 0, 50, 40 } },
        .{ "c", .{ 0, 40, 50, 25 } },
        .{ "d", .{ 0, 25, 50, 40 } },
        .{ "e", .{ 0, 65, 50, 50 } },
        .{ "f", .{ 0, 85, 50, 10 } },
    });
}

test "columns are sized again once the heights of the rows are known" {
    try expectBoxes(
        \\<div style="display:grid;grid-template-columns:1fr 1fr;width:300px"><div id="a" style="aspect-ratio:2"></div><div id="b" style="height:90px"></div></div>
        \\<div style="display:grid;grid-template-columns:auto 1fr;width:300px"><div id="c" style="aspect-ratio:1;align-self:stretch"></div><div id="d" style="height:90px"></div></div>
        \\<div style="display:grid;grid-template-columns:auto 1fr;width:300px"><canvas width="10" height="10" id="e" style="align-self:stretch"></canvas><div id="f" style="height:90px"></div></div>
        \\<div style="display:grid;grid-template-columns:auto 1fr;width:300px"><canvas width="10" height="10" id="g"></canvas><div id="h" style="height:90px"></div></div>
        \\<div style="display:grid;grid-template-columns:auto 1fr;width:300px"><div id="i" style="display:flex"><div style="height:100%;aspect-ratio:1"></div></div><div id="j" style="height:90px"></div></div>
        \\<div style="display:grid;grid-template:30px/auto 1fr;width:300px"><div id="k" style="aspect-ratio:1"></div><div id="l"></div></div>
        \\<div style="display:grid;grid-template:30px/auto 1fr;width:300px"><div id="m" style="aspect-ratio:1;align-self:start"></div><div id="n"></div></div>
        \\<div style="display:grid;grid-template:30px/auto 1fr;width:300px"><div id="o" style="aspect-ratio:1;justify-self:start"></div><div id="p"></div></div>
        \\<div style="float:left;display:grid;height:30px" id="q"><div id="r" style="aspect-ratio:1"></div></div>
        \\<div style="float:left;clear:left;display:grid;height:50px" id="s"><div id="t" style="aspect-ratio:2;height:100%"></div></div>
        \\<div style="clear:left;display:grid;grid-template-columns:auto 1fr;width:300px"><div id="u" style="aspect-ratio:1"><div style="width:20px;height:200px"></div></div><div id="v" style="height:90px"></div></div>
    , &.{
        .{ "a", .{ 0, 0, 180, 90 } },
        .{ "b", .{ 180, 0, 120, 90 } },
        .{ "c", .{ 0, 90, 90, 90 } },
        .{ "d", .{ 90, 90, 210, 90 } },
        .{ "e", .{ 0, 180, 90, 90 } },
        .{ "f", .{ 90, 180, 210, 90 } },
        .{ "g", .{ 0, 270, 10, 10 } },
        .{ "h", .{ 10, 270, 290, 90 } },
        .{ "i", .{ 0, 360, 90, 90 } },
        .{ "j", .{ 90, 360, 210, 90 } },
        .{ "k", .{ 0, 450, 30, 30 } },
        .{ "l", .{ 30, 450, 270, 30 } },
        .{ "m", .{ 0, 480, 0, 0 } },
        .{ "n", .{ 0, 480, 300, 30 } },
        .{ "o", .{ 0, 510, 30, 30 } },
        .{ "p", .{ 30, 510, 270, 30 } },
        .{ "q", .{ 0, 540, 30, 30 } },
        .{ "r", .{ 0, 540, 30, 30 } },
        .{ "s", .{ 0, 570, 100, 50 } },
        .{ "t", .{ 0, 570, 100, 50 } },
        .{ "u", .{ 0, 620, 200, 200 } },
        .{ "v", .{ 200, 620, 100, 90 } },
    });
}

test "an image in a line knows the height of the box around it" {
    try expectBoxes(
        \\<div style="height:50px;width:300px;font-size:0"><div id="a" style="width:min-content;height:100%"><canvas id="b" width="20" height="20" style="height:100%"></canvas></div></div>
        \\<div style="height:50px;width:300px;font-size:0"><div id="c" style="width:min-content;height:100%"> <canvas id="d" width="20" height="20" style="height:100%"></canvas> </div></div>
    , &.{
        .{ "a", .{ 0, 0, 50, 50 } },
        .{ "b", .{ 0, 0, 50, 50 } },
        .{ "c", .{ 0, 50, 50, 50 } },
        .{ "d", .{ 0, 50, 50, 50 } },
    });
}

test "a box around one with a ratio is as wide as the content of that" {
    try expectBoxes(
        \\<div id="a" style="float:left;clear:left"><div id="b" style="aspect-ratio:2;height:20px;"><div style="width:75px;height:5px"></div></div></div>
        \\<div id="c" style="float:left;clear:left"><div id="d" style="aspect-ratio:2;height:20px;min-width:0"><div style="width:75px;height:5px"></div></div></div>
        \\<div id="e" style="float:left;clear:left"><div id="f" style="aspect-ratio:2;height:20px;overflow:hidden"><div style="width:75px;height:5px"></div></div></div>
        \\<div id="g" style="float:left;clear:left"><div id="h" style="aspect-ratio:2;height:20px;padding:0 3px"><div style="width:75px;height:5px"></div></div></div>
        \\<div id="i" style="float:left;clear:left"><div id="j" style="aspect-ratio:2;height:20px;width:10px"><div style="width:75px;height:5px"></div></div></div>
        \\<div id="k" style="float:left;clear:left"><div id="l" style="aspect-ratio:2;height:20px;max-width:60px"><div style="width:75px;height:5px"></div></div></div>
        \\<div style="clear:both;display:grid;grid-template-columns:auto 1fr;width:200px"><div id="m" style="aspect-ratio:2;height:20px;"><div style="width:75px;height:5px"></div></div><div id="n"></div></div>
        \\<div style="display:flex;width:10px"><div id="o" style="aspect-ratio:2;height:20px;"><div style="width:75px;height:5px"></div></div><div id="p" style="aspect-ratio:2;height:20px;min-width:0"><div style="width:75px;height:5px"></div></div></div>
    , &.{
        .{ "a", .{ 0, 0, 75, 20 } },
        .{ "b", .{ 0, 0, 75, 20 } },
        .{ "c", .{ 0, 20, 40, 20 } },
        .{ "d", .{ 0, 20, 40, 20 } },
        .{ "e", .{ 0, 40, 40, 20 } },
        .{ "f", .{ 0, 40, 40, 20 } },
        .{ "g", .{ 0, 60, 81, 20 } },
        .{ "h", .{ 0, 60, 81, 20 } },
        .{ "i", .{ 0, 80, 10, 20 } },
        .{ "j", .{ 0, 80, 10, 20 } },
        .{ "k", .{ 0, 100, 60, 20 } },
        .{ "l", .{ 0, 100, 60, 20 } },
        .{ "m", .{ 0, 120, 75, 20 } },
        .{ "n", .{ 75, 120, 125, 20 } },
        .{ "o", .{ 0, 140, 75, 20 } },
        .{ "p", .{ 75, 140, 0, 20 } },
    });
}
