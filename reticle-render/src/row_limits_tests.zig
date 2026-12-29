//! Rows whose items can not all give way. The boxes are those of Chrome.

const expectBoxes = @import("flex_grid_tests.zig").expectBoxes;

test "the narrowest row that wraps does not look at what its items start from" {
    try expectBoxes(
        \\<div style="width:300px"><div id="a" style="width:min-content;font-size:0;line-height:0"><div style="display:flex;flex-wrap:wrap"><div id="b" style="flex:0 0 50px"><div style="display:inline-block;width:13px;height:10px"></div><div style="display:inline-block;width:13px;height:10px"></div></div><div style="flex:0 0 7px;height:10px"></div></div></div></div>
        \\<div style="width:300px"><div id="c" style="width:min-content;font-size:0;line-height:0"><div style="display:flex;flex-wrap:wrap"><div id="d" style="flex:0 1 50px"><div style="display:inline-block;width:13px;height:10px"></div><div style="display:inline-block;width:13px;height:10px"></div></div><div style="flex:0 0 7px;height:10px"></div></div></div></div>
        \\<div style="width:300px"><div id="e" style="width:min-content;font-size:0;line-height:0"><div style="display:flex;flex-wrap:wrap"><div id="f" style="flex:1 0 50px"><div style="display:inline-block;width:13px;height:10px"></div><div style="display:inline-block;width:13px;height:10px"></div></div><div style="flex:0 0 7px;height:10px"></div></div></div></div>
        \\<div style="width:300px"><div id="g" style="width:min-content;font-size:0;line-height:0"><div style="display:flex;flex-wrap:wrap"><div id="h" style="flex:1 1 50px"><div style="display:inline-block;width:13px;height:10px"></div><div style="display:inline-block;width:13px;height:10px"></div></div><div style="flex:0 0 7px;height:10px"></div></div></div></div>
        \\<div style="width:300px"><div id="i" style="width:min-content;font-size:0;line-height:0"><div style="display:flex;flex-wrap:wrap"><div id="j" style="flex:0 0 50px;min-width:20px"><div style="display:inline-block;width:13px;height:10px"></div><div style="display:inline-block;width:13px;height:10px"></div></div><div style="flex:0 0 7px;height:10px"></div></div></div></div>
        \\<div style="width:300px"><div id="k" style="width:min-content;font-size:0;line-height:0"><div style="display:flex;flex-wrap:wrap"><div id="l" style="flex:0 0 50px;max-width:40px"><div style="display:inline-block;width:13px;height:10px"></div><div style="display:inline-block;width:13px;height:10px"></div></div><div style="flex:0 0 7px;height:10px"></div></div></div></div>
        \\<div style="width:300px"><div id="m" style="width:min-content;font-size:0;line-height:0"><div style="display:flex;flex-wrap:wrap"><div id="n" style="flex:0 0 50px;width:33px"><div style="display:inline-block;width:13px;height:10px"></div><div style="display:inline-block;width:13px;height:10px"></div></div><div style="flex:0 0 7px;height:10px"></div></div></div></div>
        \\<div style="width:300px"><div id="o" style="width:min-content;font-size:0;line-height:0"><div style="display:flex;flex-wrap:wrap"><div id="p" style="flex:0 1 5px"><div style="display:inline-block;width:13px;height:10px"></div><div style="display:inline-block;width:13px;height:10px"></div></div><div style="flex:0 0 7px;height:10px"></div></div></div></div>
        \\<div style="width:300px"><div id="q" style="width:min-content;font-size:0;line-height:0"><div style="display:flex;flex-wrap:wrap"><div id="r" style="flex:none"><div style="display:inline-block;width:13px;height:10px"></div><div style="display:inline-block;width:13px;height:10px"></div></div><div style="flex:0 0 7px;height:10px"></div></div></div></div>
        \\<div style="width:300px"><div id="s" style="width:min-content;font-size:0;line-height:0"><div style="display:flex;flex-wrap:wrap"><div id="t" style="flex:0 0 9px"><div style="display:inline-block;width:13px;height:10px"></div><div style="display:inline-block;width:13px;height:10px"></div></div><div style="flex:0 0 7px;height:10px"></div></div></div></div>
        \\<div style="width:300px"><div id="u" style="width:min-content;font-size:0;line-height:0"><div style="display:flex;flex-wrap:wrap"><div id="v" style="flex:0 0 50px;padding:0 2px;margin:0 3px"><div style="display:inline-block;width:13px;height:10px"></div><div style="display:inline-block;width:13px;height:10px"></div></div><div style="flex:0 0 7px;height:10px"></div></div></div></div>
        \\<div style="width:300px"><div id="w" style="width:min-content;font-size:0;line-height:0"><div style="display:flex;flex-wrap:wrap"><div id="x" style="flex:0 0 50px;overflow:hidden"><div style="display:inline-block;width:13px;height:10px"></div><div style="display:inline-block;width:13px;height:10px"></div></div><div style="flex:0 0 7px;height:10px"></div></div></div></div>
    , &.{
        .{ "a", .{ 0, 0, 13, 20 } },
        .{ "b", .{ 0, 0, 50, 10 } },
        .{ "c", .{ 0, 20, 13, 30 } },
        .{ "d", .{ 0, 20, 13, 20 } },
        .{ "e", .{ 0, 50, 13, 20 } },
        .{ "f", .{ 0, 50, 50, 10 } },
        .{ "g", .{ 0, 70, 13, 30 } },
        .{ "h", .{ 0, 70, 13, 20 } },
        .{ "i", .{ 0, 100, 20, 20 } },
        .{ "j", .{ 0, 100, 50, 10 } },
        .{ "k", .{ 0, 120, 13, 20 } },
        .{ "l", .{ 0, 120, 40, 10 } },
        .{ "m", .{ 0, 140, 33, 20 } },
        .{ "n", .{ 0, 140, 50, 10 } },
        .{ "o", .{ 0, 160, 13, 30 } },
        .{ "p", .{ 0, 160, 13, 20 } },
        .{ "q", .{ 0, 190, 13, 20 } },
        .{ "r", .{ 0, 190, 26, 10 } },
        .{ "s", .{ 0, 210, 13, 30 } },
        .{ "t", .{ 0, 210, 13, 20 } },
        .{ "u", .{ 0, 240, 23, 20 } },
        .{ "v", .{ 3, 240, 54, 10 } },
        .{ "w", .{ 0, 260, 13, 20 } },
        .{ "x", .{ 0, 260, 50, 10 } },
    });
}

test "the widest row that wraps does" {
    try expectBoxes(
        \\<div style="width:300px"><div style="float:left;font-size:0;line-height:0" id="a"><div style="display:flex;flex-wrap:wrap"><div style="flex:0 0 50px"><div style="display:inline-block;width:13px;height:10px"></div><div style="display:inline-block;width:13px;height:10px"></div></div><div style="flex:0 0 7px;height:10px"></div></div></div></div><div style="clear:both"></div>
        \\<div style="width:300px"><div style="float:left;font-size:0;line-height:0" id="b"><div style="display:flex;flex-wrap:wrap"><div style="flex:0 1 50px"><div style="display:inline-block;width:13px;height:10px"></div><div style="display:inline-block;width:13px;height:10px"></div></div><div style="flex:0 0 7px;height:10px"></div></div></div></div><div style="clear:both"></div>
        \\<div style="width:300px"><div style="float:left;font-size:0;line-height:0" id="c"><div style="display:flex;flex-wrap:wrap"><div style="flex:1 0 50px"><div style="display:inline-block;width:13px;height:10px"></div><div style="display:inline-block;width:13px;height:10px"></div></div><div style="flex:0 0 7px;height:10px"></div></div></div></div><div style="clear:both"></div>
        \\<div style="width:300px"><div style="float:left;font-size:0;line-height:0" id="d"><div style="display:flex;flex-wrap:wrap"><div style="flex:1 1 50px"><div style="display:inline-block;width:13px;height:10px"></div><div style="display:inline-block;width:13px;height:10px"></div></div><div style="flex:0 0 7px;height:10px"></div></div></div></div><div style="clear:both"></div>
        \\<div style="width:300px"><div style="float:left;font-size:0;line-height:0" id="e"><div style="display:flex;flex-wrap:wrap"><div style="flex:0 0 50px;min-width:20px"><div style="display:inline-block;width:13px;height:10px"></div><div style="display:inline-block;width:13px;height:10px"></div></div><div style="flex:0 0 7px;height:10px"></div></div></div></div><div style="clear:both"></div>
        \\<div style="width:300px"><div style="float:left;font-size:0;line-height:0" id="f"><div style="display:flex;flex-wrap:wrap"><div style="flex:0 0 50px;max-width:40px"><div style="display:inline-block;width:13px;height:10px"></div><div style="display:inline-block;width:13px;height:10px"></div></div><div style="flex:0 0 7px;height:10px"></div></div></div></div><div style="clear:both"></div>
        \\<div style="width:300px"><div style="float:left;font-size:0;line-height:0" id="g"><div style="display:flex;flex-wrap:wrap"><div style="flex:0 0 50px;width:33px"><div style="display:inline-block;width:13px;height:10px"></div><div style="display:inline-block;width:13px;height:10px"></div></div><div style="flex:0 0 7px;height:10px"></div></div></div></div><div style="clear:both"></div>
        \\<div style="width:300px"><div style="float:left;font-size:0;line-height:0" id="h"><div style="display:flex;flex-wrap:wrap"><div style="flex:0 1 5px"><div style="display:inline-block;width:13px;height:10px"></div><div style="display:inline-block;width:13px;height:10px"></div></div><div style="flex:0 0 7px;height:10px"></div></div></div></div><div style="clear:both"></div>
        \\<div style="width:300px"><div style="float:left;font-size:0;line-height:0" id="i"><div style="display:flex;flex-wrap:wrap"><div style="flex:none"><div style="display:inline-block;width:13px;height:10px"></div><div style="display:inline-block;width:13px;height:10px"></div></div><div style="flex:0 0 7px;height:10px"></div></div></div></div><div style="clear:both"></div>
        \\<div style="width:300px"><div style="float:left;font-size:0;line-height:0" id="j"><div style="display:flex;flex-wrap:wrap"><div style="flex:0 0 9px"><div style="display:inline-block;width:13px;height:10px"></div><div style="display:inline-block;width:13px;height:10px"></div></div><div style="flex:0 0 7px;height:10px"></div></div></div></div><div style="clear:both"></div>
        \\<div style="width:300px"><div style="float:left;font-size:0;line-height:0" id="k"><div style="display:flex;flex-wrap:wrap"><div style="flex:0 0 50px;padding:0 2px;margin:0 3px"><div style="display:inline-block;width:13px;height:10px"></div><div style="display:inline-block;width:13px;height:10px"></div></div><div style="flex:0 0 7px;height:10px"></div></div></div></div><div style="clear:both"></div>
        \\<div style="width:300px"><div style="float:left;font-size:0;line-height:0" id="l"><div style="display:flex;flex-wrap:wrap"><div style="flex:0 0 50px;overflow:hidden"><div style="display:inline-block;width:13px;height:10px"></div><div style="display:inline-block;width:13px;height:10px"></div></div><div style="flex:0 0 7px;height:10px"></div></div></div></div><div style="clear:both"></div>
    , &.{
        .{ "a", .{ 0, 0, 57, 10 } },
        .{ "b", .{ 0, 10, 33, 20 } },
        .{ "c", .{ 0, 30, 57, 10 } },
        .{ "d", .{ 0, 40, 33, 20 } },
        .{ "e", .{ 0, 60, 57, 10 } },
        .{ "f", .{ 0, 70, 47, 10 } },
        .{ "g", .{ 0, 80, 57, 10 } },
        .{ "h", .{ 0, 90, 20, 20 } },
        .{ "i", .{ 0, 110, 33, 10 } },
        .{ "j", .{ 0, 120, 20, 20 } },
        .{ "k", .{ 0, 140, 67, 10 } },
        .{ "l", .{ 0, 150, 57, 10 } },
    });
}

test "an image that can not shrink does not give way to its row" {
    try expectBoxes(
        \\<div style="width:300px"><div id="a" style="width:min-content"><div style="display:flex"><canvas width=90 height=10 style="max-width:100%;flex-shrink:0"></canvas></div></div></div>
        \\<div style="width:300px"><div id="b" style="width:min-content"><div style="display:flex"><canvas width=90 height=10 style="max-width:100%"></canvas></div></div></div>
        \\<div style="width:300px"><div id="c" style="width:min-content"><div style="display:flex"><canvas width=90 height=10 style="width:100%;flex-shrink:0"></canvas></div></div></div>
        \\<div style="width:300px"><div id="d" style="width:min-content"><div style="display:flex"><canvas width=90 height=10 style="flex:0 0 60px;max-width:100%"></canvas></div></div></div>
        \\<div style="width:300px"><div id="e" style="width:min-content"><div style="display:flex"><canvas width=90 height=10 style="flex:0 1 60px;max-width:100%"></canvas></div></div></div>
        \\<div style="width:300px"><div id="f" style="width:min-content"><div style="display:flex"><canvas width=90 height=10 style="flex:1 0 60px;max-width:100%"></canvas></div></div></div>
        \\<div style="width:300px"><div id="g" style="width:min-content"><div style="display:flex"><canvas width=90 height=10 style="flex:0 0 auto;max-width:100%;width:70px"></canvas></div></div></div>
        \\<div style="width:300px"><div id="h" style="width:min-content"><div style="display:flex"><canvas width=90 height=10 style="flex:0 1 auto;max-width:100%;width:70px"></canvas></div></div></div>
        \\<div style="width:300px"><div id="i" style="width:min-content"><div style="display:flex"><canvas width=90 height=10 style="flex:0 0 60px;width:50%"></canvas></div></div></div>
        \\<div style="width:300px"><div id="j" style="width:min-content"><div style="display:flex"><canvas width=90 height=10 style="max-width:calc(100% - 5px);flex-shrink:0"></canvas></div></div></div>
        \\<div style="width:300px"><div id="k" style="width:min-content"><div style="display:flex"><canvas width=90 height=10 style="flex:1 0 auto;max-width:100%"></canvas></div></div></div>
        \\<div style="width:300px"><div id="l" style="width:min-content"><div style="display:flex"><canvas width=90 height=10 style="max-width:100%;flex-shrink:0;min-width:20px"></canvas></div></div></div>
    , &.{
        .{ "a", .{ 0, 0, 0, 0 } },
        .{ "b", .{ 0, 0, 0, 0 } },
        .{ "c", .{ 0, 0, 0, 0 } },
        .{ "d", .{ 0, 0, 90, 10 } },
        .{ "e", .{ 0, 10, 0, 0 } },
        .{ "f", .{ 0, 10, 90, 10 } },
        .{ "g", .{ 0, 20, 70, 7.765625 } },
        .{ "h", .{ 0, 27.765625, 0, 0 } },
        .{ "i", .{ 0, 27.765625, 90, 6.65625 } },
        .{ "j", .{ 0, 34.421875, 0, 0 } },
        .{ "k", .{ 0, 34.421875, 0, 0 } },
        .{ "l", .{ 0, 34.421875, 20, 2.21875 } },
    });
}

test "the same for one whose size comes from its attributes" {
    try expectBoxes(
        \\<div style="width:300px"><div id="a" style="width:min-content"><div style="display:flex"><img width=90 height=10 src="data:image/svg+xml,%3Csvg xmlns=%27http://www.w3.org/2000/svg%27 width=%2790%27 height=%2710%27/%3E" style="max-width:100%;flex-shrink:0"></div></div></div>
        \\<div style="width:300px"><div id="b" style="width:min-content"><div style="display:flex"><img width=90 height=10 src="data:image/svg+xml,%3Csvg xmlns=%27http://www.w3.org/2000/svg%27 width=%2790%27 height=%2710%27/%3E" style="max-width:100%"></div></div></div>
        \\<div style="width:300px"><div id="c" style="width:min-content"><div style="display:flex"><img width=90 height=10 src="data:image/svg+xml,%3Csvg xmlns=%27http://www.w3.org/2000/svg%27 width=%2790%27 height=%2710%27/%3E" style="width:100%;flex-shrink:0"></div></div></div>
        \\<div style="width:300px"><div id="d" style="width:min-content"><div style="display:flex"><img width=90 height=10 src="data:image/svg+xml,%3Csvg xmlns=%27http://www.w3.org/2000/svg%27 width=%2790%27 height=%2710%27/%3E" style="flex:0 0 60px;max-width:100%"></div></div></div>
        \\<div style="width:300px"><div id="e" style="width:min-content"><div style="display:flex"><img width=90 height=10 src="data:image/svg+xml,%3Csvg xmlns=%27http://www.w3.org/2000/svg%27 width=%2790%27 height=%2710%27/%3E" style="flex:0 1 60px;max-width:100%"></div></div></div>
        \\<div style="width:300px"><div id="f" style="width:min-content"><div style="display:flex"><img width=90 height=10 src="data:image/svg+xml,%3Csvg xmlns=%27http://www.w3.org/2000/svg%27 width=%2790%27 height=%2710%27/%3E" style="flex:1 0 60px;max-width:100%"></div></div></div>
        \\<div style="width:300px"><div id="g" style="width:min-content"><div style="display:flex"><img width=90 height=10 src="data:image/svg+xml,%3Csvg xmlns=%27http://www.w3.org/2000/svg%27 width=%2790%27 height=%2710%27/%3E" style="flex:0 0 auto;max-width:100%;width:70px"></div></div></div>
        \\<div style="width:300px"><div id="h" style="width:min-content"><div style="display:flex"><img width=90 height=10 src="data:image/svg+xml,%3Csvg xmlns=%27http://www.w3.org/2000/svg%27 width=%2790%27 height=%2710%27/%3E" style="flex:0 1 auto;max-width:100%;width:70px"></div></div></div>
        \\<div style="width:300px"><div id="i" style="width:min-content"><div style="display:flex"><img width=90 height=10 src="data:image/svg+xml,%3Csvg xmlns=%27http://www.w3.org/2000/svg%27 width=%2790%27 height=%2710%27/%3E" style="flex:0 0 60px;width:50%"></div></div></div>
        \\<div style="width:300px"><div id="j" style="width:min-content"><div style="display:flex"><img width=90 height=10 src="data:image/svg+xml,%3Csvg xmlns=%27http://www.w3.org/2000/svg%27 width=%2790%27 height=%2710%27/%3E" style="max-width:calc(100% - 5px);flex-shrink:0"></div></div></div>
        \\<div style="width:300px"><div id="k" style="width:min-content"><div style="display:flex"><img width=90 height=10 src="data:image/svg+xml,%3Csvg xmlns=%27http://www.w3.org/2000/svg%27 width=%2790%27 height=%2710%27/%3E" style="flex:1 0 auto;max-width:100%"></div></div></div>
        \\<div style="width:300px"><div id="l" style="width:min-content"><div style="display:flex"><img width=90 height=10 src="data:image/svg+xml,%3Csvg xmlns=%27http://www.w3.org/2000/svg%27 width=%2790%27 height=%2710%27/%3E" style="max-width:100%;flex-shrink:0;min-width:20px"></div></div></div>
    , &.{
        .{ "a", .{ 0, 0, 90, 10 } },
        .{ "b", .{ 0, 10, 0, 10 } },
        .{ "c", .{ 0, 20, 0, 10 } },
        .{ "d", .{ 0, 30, 90, 10 } },
        .{ "e", .{ 0, 40, 0, 10 } },
        .{ "f", .{ 0, 50, 90, 10 } },
        .{ "g", .{ 0, 60, 70, 10 } },
        .{ "h", .{ 0, 70, 0, 10 } },
        .{ "i", .{ 0, 80, 90, 10 } },
        .{ "j", .{ 0, 90, 90, 10 } },
        .{ "k", .{ 0, 100, 90, 10 } },
        .{ "l", .{ 0, 110, 90, 10 } },
    });
}

test "an image that can not shrink widens the column of its row" {
    try expectBoxes(
        \\<div style="display:grid;grid-template-columns:auto 200px;width:210px"><div id="a"><div style="width:100%;display:flex"><canvas width=90 height=10 style="max-width:100%;flex-shrink:0"></canvas></div></div></div>
        \\<div style="display:grid;grid-template-columns:auto 200px;width:210px"><div id="b"><div style="width:100%;display:flex"><canvas width=90 height=10 style="max-width:100%"></canvas></div></div></div>
        \\<div style="display:grid;grid-template-columns:auto 200px;width:210px"><div id="c"><div style="width:100%;display:flex"><canvas width=90 height=10 style="width:100%;flex-shrink:0"></canvas></div></div></div>
        \\<div style="display:grid;grid-template-columns:auto 200px;width:210px"><div id="d"><div style="width:100%;display:flex"><canvas width=90 height=10 style="flex:0 0 60px;max-width:100%"></canvas></div></div></div>
        \\<div style="display:grid;grid-template-columns:auto 200px;width:210px"><div id="e"><div style="width:100%;display:flex"><canvas width=90 height=10 style="flex:0 1 60px;max-width:100%"></canvas></div></div></div>
        \\<div style="display:grid;grid-template-columns:auto 200px;width:210px"><div id="f"><div style="width:100%;display:flex"><canvas width=90 height=10 style="flex:1 0 60px;max-width:100%"></canvas></div></div></div>
        \\<div style="display:grid;grid-template-columns:auto 200px;width:210px"><div id="g"><div style="width:100%;display:flex"><canvas width=90 height=10 style="flex:0 0 auto;max-width:100%;width:70px"></canvas></div></div></div>
        \\<div style="display:grid;grid-template-columns:auto 200px;width:210px"><div id="h"><div style="width:100%;display:flex"><canvas width=90 height=10 style="flex:0 1 auto;max-width:100%;width:70px"></canvas></div></div></div>
        \\<div style="display:grid;grid-template-columns:auto 200px;width:210px"><div id="i"><div style="width:100%;display:flex"><canvas width=90 height=10 style="flex:0 0 60px;width:50%"></canvas></div></div></div>
        \\<div style="display:grid;grid-template-columns:auto 200px;width:210px"><div id="j"><div style="width:100%;display:flex"><canvas width=90 height=10 style="max-width:calc(100% - 5px);flex-shrink:0"></canvas></div></div></div>
        \\<div style="display:grid;grid-template-columns:auto 200px;width:210px"><div id="k"><div style="width:100%;display:flex"><canvas width=90 height=10 style="flex:1 0 auto;max-width:100%"></canvas></div></div></div>
        \\<div style="display:grid;grid-template-columns:auto 200px;width:210px"><div id="l"><div style="width:100%;display:flex"><canvas width=90 height=10 style="max-width:100%;flex-shrink:0;min-width:20px"></canvas></div></div></div>
    , &.{
        .{ "a", .{ 0, 0, 10, 1.109375 } },
        .{ "b", .{ 0, 1.109375, 10, 1.109375 } },
        .{ "c", .{ 0, 2.21875, 10, 1.109375 } },
        .{ "d", .{ 0, 3.328125, 90, 10 } },
        .{ "e", .{ 0, 13.328125, 10, 1.109375 } },
        .{ "f", .{ 0, 14.4375, 90, 10 } },
        .{ "g", .{ 0, 24.4375, 70, 7.765625 } },
        .{ "h", .{ 0, 32.203125, 10, 1.109375 } },
        .{ "i", .{ 0, 33.3125, 90, 6.65625 } },
        .{ "j", .{ 0, 39.96875, 10, 0.546875 } },
        .{ "k", .{ 0, 40.515625, 10, 1.109375 } },
        .{ "l", .{ 0, 41.625, 20, 2.21875 } },
    });
}

test "an image in a row that wraps gives way to it" {
    try expectBoxes(
        \\<div style="width:300px"><div id="a" style="width:min-content"><div style="display:flex;flex-wrap:wrap"><canvas width=90 height=10 style="max-width:100%;flex-shrink:0"></canvas></div></div></div>
        \\<div style="width:300px"><div id="b" style="width:min-content"><div style="display:flex;flex-wrap:wrap"><canvas width=90 height=10 style="max-width:100%"></canvas></div></div></div>
        \\<div style="width:300px"><div id="c" style="width:min-content"><div style="display:flex;flex-wrap:wrap"><canvas width=90 height=10 style="width:100%;flex-shrink:0"></canvas></div></div></div>
        \\<div style="width:300px"><div id="d" style="width:min-content"><div style="display:flex;flex-wrap:wrap"><canvas width=90 height=10 style="flex:0 0 60px;max-width:100%"></canvas></div></div></div>
        \\<div style="width:300px"><div id="e" style="width:min-content"><div style="display:flex;flex-wrap:wrap"><canvas width=90 height=10 style="flex:0 1 60px;max-width:100%"></canvas></div></div></div>
        \\<div style="width:300px"><div id="f" style="width:min-content"><div style="display:flex;flex-wrap:wrap"><canvas width=90 height=10 style="flex:1 0 60px;max-width:100%"></canvas></div></div></div>
        \\<div style="width:300px"><div id="g" style="width:min-content"><div style="display:flex;flex-wrap:wrap"><canvas width=90 height=10 style="flex:0 0 auto;max-width:100%;width:70px"></canvas></div></div></div>
        \\<div style="width:300px"><div id="h" style="width:min-content"><div style="display:flex;flex-wrap:wrap"><canvas width=90 height=10 style="flex:0 1 auto;max-width:100%;width:70px"></canvas></div></div></div>
        \\<div style="width:300px"><div id="i" style="width:min-content"><div style="display:flex;flex-wrap:wrap"><canvas width=90 height=10 style="flex:0 0 60px;width:50%"></canvas></div></div></div>
        \\<div style="width:300px"><div id="j" style="width:min-content"><div style="display:flex;flex-wrap:wrap"><canvas width=90 height=10 style="max-width:calc(100% - 5px);flex-shrink:0"></canvas></div></div></div>
        \\<div style="width:300px"><div id="k" style="width:min-content"><div style="display:flex;flex-wrap:wrap"><canvas width=90 height=10 style="flex:1 0 auto;max-width:100%"></canvas></div></div></div>
        \\<div style="width:300px"><div id="l" style="width:min-content"><div style="display:flex;flex-wrap:wrap"><canvas width=90 height=10 style="max-width:100%;flex-shrink:0;min-width:20px"></canvas></div></div></div>
    , &.{
        .{ "a", .{ 0, 0, 0, 0 } },
        .{ "b", .{ 0, 0, 0, 0 } },
        .{ "c", .{ 0, 0, 0, 0 } },
        .{ "d", .{ 0, 0, 0, 0 } },
        .{ "e", .{ 0, 0, 0, 0 } },
        .{ "f", .{ 0, 0, 0, 0 } },
        .{ "g", .{ 0, 0, 0, 0 } },
        .{ "h", .{ 0, 0, 0, 0 } },
        .{ "i", .{ 0, 0, 0, 6.65625 } },
        .{ "j", .{ 0, 6.65625, 0, 0 } },
        .{ "k", .{ 0, 6.65625, 0, 0 } },
        .{ "l", .{ 0, 6.65625, 20, 2.21875 } },
    });
}
