//! Flex and grid containers and tables in a line, and the width and the baseline that they get there.

const expectBoxes = @import("flex_grid_tests.zig").expectBoxes;

test "flex and grid containers and tables stand in a line" {
    try expectBoxes(
        \\<div style="font-size:0"><div id="a" style="display:inline-flex"><div style="width:30px;height:10px"></div><div style="width:20px;height:4px"></div></div><div id="b" style="display:inline-grid;grid-template-columns:20px 1fr auto;column-gap:5px"><div style="width:5px;height:20px"></div><div style="width:15px;height:3px"></div><div style="width:8px;height:3px"></div></div><div id="c" style="display:inline-table;border-spacing:0"><div style="display:table-cell;padding:0"><div style="width:12px;height:6px"></div></div></div></div>
        \\<div style="font-size:0;width:100px"><div id="d" style="display:inline-flex;width:60px;height:10px"></div><div id="e" style="display:inline-grid;width:60px;height:10px"></div><div id="f" style="display:inline-flex;width:40px;height:5px;margin:1px"></div></div>
        \\<div style="font-size:0;text-align:center;width:100px"><div id="g" style="display:inline-flex"><div id="h" style="flex:1;height:10px"><div style="width:30px"></div></div></div></div>
    , &.{
        .{ "a", .{ 0, 10, 50, 10 } },
        .{ "b", .{ 50, 0, 53, 20 } },
        .{ "c", .{ 103, 14, 12, 6 } },
        .{ "d", .{ 0, 20, 60, 10 } },
        .{ "e", .{ 0, 30, 60, 10 } },
        .{ "f", .{ 1, 41, 40, 5 } },
        .{ "g", .{ 35, 47, 30, 10 } },
        .{ "h", .{ 35, 47, 30, 10 } },
    });
}

test "the first line of a container in a line stands on the baseline" {
    try expectBoxes(
        \\<div style="font-size:0"><div id="a" style="width:5px;height:30px;display:inline-block"></div><div id="b" style="display:inline-flex;flex-wrap:wrap;width:20px"><div id="c" style="width:20px;height:10px"></div><div style="width:20px;height:7px"></div></div></div>
        \\<div style="font-size:0"><div id="d" style="width:5px;height:30px;display:inline-block"></div><div id="e" style="display:inline-flex;flex-wrap:wrap-reverse;width:20px"><div id="f" style="width:20px;height:10px"></div><div style="width:20px;height:7px"></div></div></div>
        \\<div style="font-size:0"><div id="g" style="width:5px;height:30px;display:inline-block"></div><div id="h" style="display:inline-grid;grid-template-rows:12px 9px;align-items:end"><div style="width:20px;height:10px"></div><div style="width:20px;height:7px"></div></div></div>
        \\<div style="font-size:0"><div id="i" style="width:5px;height:30px;display:inline-block"></div><div id="j" style="display:inline-flex"></div><div id="k" style="display:inline-flex;flex-direction:row-reverse;align-items:flex-start"><div style="width:5px;height:4px"></div><div style="width:5px;height:8px"></div></div></div>
    , &.{
        .{ "a", .{ 0, 0, 5, 30 } },
        .{ "b", .{ 5, 20, 20, 17 } },
        .{ "c", .{ 5, 20, 20, 10 } },
        .{ "d", .{ 0, 37, 5, 30 } },
        .{ "e", .{ 5, 60, 20, 17 } },
        .{ "f", .{ 5, 67, 20, 10 } },
        .{ "g", .{ 0, 77, 5, 30 } },
        .{ "h", .{ 5, 95, 20, 21 } },
        .{ "i", .{ 0, 116, 5, 30 } },
        .{ "j", .{ 5, 146, 0, 0 } },
        .{ "k", .{ 5, 138, 10, 8 } },
    });
}

test "a grid that shrinks to its content adds up its columns" {
    try expectBoxes(
        \\<div id="a" style="float:left;display:grid;grid-template-columns:10px auto minmax(5px,20px);column-gap:3px"><div style="width:4px;height:5px"></div><div style="width:17px;height:5px"></div></div>
        \\<div id="b" style="float:left;clear:left;display:grid;grid-template-columns:1fr 2fr"><div style="width:10px;height:5px"></div><div style="width:30px;height:5px"></div></div>
        \\<div id="c" style="float:left;clear:left;display:grid;grid-template-columns:repeat(2,auto);column-gap:4px"><div style="grid-column:span 2;width:50px;height:5px"></div><div style="width:10px;height:5px"></div></div>
        \\<div id="d" style="float:left;clear:left;display:grid;grid-template-columns:repeat(auto-fit,15px)"><div style="width:5px;height:5px"></div><div style="width:5px;height:5px"></div></div>
        \\<div id="e" style="float:left;clear:left;display:grid;grid-auto-flow:column"><div style="width:12px;height:5px"></div><div style="width:13px;height:5px"></div><div style="width:14px;height:5px"></div></div>
        \\<div id="f" style="width:min-content;clear:left;display:grid;grid-template-columns:auto auto;font-size:0"><div style=""><div style="display:inline-block;width:9px;height:5px"></div><div style="display:inline-block;width:9px;height:5px"></div><div style="display:inline-block;width:9px;height:5px"></div></div><div style="width:6px;height:5px"></div></div>
        \\<div id="g" style="width:max-content;display:grid;grid-template-columns:auto auto;font-size:0"><div style=""><div style="display:inline-block;width:9px;height:5px"></div><div style="display:inline-block;width:9px;height:5px"></div><div style="display:inline-block;width:9px;height:5px"></div></div><div style="width:6px;height:5px"></div></div>
        \\<div id="h" style="width:max-content;display:grid;grid-template-columns:min-content;font-size:0"><div style="width:max-content"><div style="display:inline-block;width:9px;height:5px"></div><div style="display:inline-block;width:9px;height:5px"></div><div style="display:inline-block;width:9px;height:5px"></div></div></div>
    , &.{
        .{ "a", .{ 0, 0, 53, 5 } },
        .{ "b", .{ 0, 5, 45, 5 } },
        .{ "c", .{ 0, 10, 50, 10 } },
        .{ "d", .{ 0, 20, 15, 10 } },
        .{ "e", .{ 0, 30, 39, 5 } },
        .{ "f", .{ 0, 35, 15, 15 } },
        .{ "g", .{ 0, 50, 33, 5 } },
        .{ "h", .{ 0, 55, 27, 5 } },
    });
}

test "a column of items is as wide as the widest of them" {
    try expectBoxes(
        \\<div id="a" style="float:left;display:flex;flex-direction:column;row-gap:2px"><div style="width:30px;height:5px"></div><div style="width:50px;height:5px"></div><div style="width:20px;height:5px"></div></div>
        \\<div id="b" style="float:left;display:inline-flex;flex-direction:column"><div style="width:30px;height:5px"></div><div style="min-width:35px;max-width:40px"><div style="width:70px;height:5px"></div></div></div>
        \\<div id="c" style="float:left;clear:left;display:flex"><div style="width:40px;height:10px"></div><div style="width:20px;height:10px;margin-left:-40px"></div><div style="width:20px;height:10px"></div></div>
    , &.{
        .{ "a", .{ 0, 0, 50, 19 } },
        .{ "b", .{ 50, 0, 40, 10 } },
        .{ "c", .{ 0, 19, 40, 10 } },
    });
}

test "the first line of the blocks in an item is its baseline" {
    try expectBoxes(
        \\<div style="display:flex;align-items:baseline;font-size:0"><div id="a" style="width:10px;height:20px"></div><div id="b" style="width:20px"><div style="height:3px"></div><div style="margin-top:2px"><div style="display:inline-block;width:5px;height:7px"></div></div><div style="height:9px"></div></div><div id="c" style="width:10px;height:5px"></div></div>
        \\<div style="display:grid;grid-template-columns:auto auto;justify-content:start;align-items:baseline;font-size:0"><div id="d" style="width:10px;height:20px"></div><div id="e" style="width:20px"><div style="height:3px"></div><div style="padding-top:2px"><div style="display:inline-block;width:5px;height:7px"></div></div><div style="height:9px"></div></div></div>
    , &.{
        .{ "a", .{ 0, 0, 10, 20 } },
        .{ "b", .{ 10, 8, 20, 21 } },
        .{ "c", .{ 30, 15, 10, 5 } },
        .{ "d", .{ 0, 29, 10, 20 } },
        .{ "e", .{ 10, 37, 20, 21 } },
    });
}

test "a container in a line whose items are higher than it hangs from its first line" {
    try expectBoxes(
        \\<div id="a" style="font-size:0"><div id="b" style="display:inline-grid;grid-template-rows:0;height:0"><div id="c" style="width:10px;height:30px"></div></div><div id="d" style="display:inline-block;width:5px;height:10px"></div></div>
        \\<div id="e" style="font-size:0"><div id="f" style="display:inline-flex;height:4px;align-items:flex-start"><div id="g" style="width:10px;height:20px"></div></div></div>
        \\<div id="h" style="font-size:0"><div id="i" style="display:inline-flex;overflow:hidden;height:4px;align-items:flex-start"><div style="width:10px;height:20px"></div></div></div>
        \\<div id="j" style="font-size:0"><div id="k" style="display:inline-block;height:4px"><div style="display:inline-block;width:10px;height:20px"></div></div></div>
    , &.{
        .{ "a", .{ 0, 0, 320, 30 } },  .{ "b", .{ 0, 0, 10, 0 } },    .{ "c", .{ 0, 0, 10, 30 } },  .{ "d", .{ 10, 20, 5, 10 } },
        .{ "e", .{ 0, 30, 320, 20 } }, .{ "f", .{ 0, 30, 10, 4 } },   .{ "g", .{ 0, 30, 10, 20 } }, .{ "h", .{ 0, 50, 320, 4 } },
        .{ "i", .{ 0, 50, 10, 4 } },   .{ "j", .{ 0, 54, 320, 20 } }, .{ "k", .{ 0, 54, 10, 4 } },
    });
}
