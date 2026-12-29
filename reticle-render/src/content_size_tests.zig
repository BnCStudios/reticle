//! Boxes whose size comes from what is in them, and what follows from it. The boxes are those of Chrome.

const expectBoxes = @import("flex_grid_tests.zig").expectBoxes;

test "a row that shrinks to fit is as wide as what its items can not give up" {
    try expectBoxes(
        \\<div style="width:0"><div id="a" style="float:left;clear:left;display:flex;height:10px"><div id="b" style="flex:1 0 100px"></div></div></div><div style="clear:both"></div>
        \\<div style="width:300px"><div id="c" style="float:left;clear:left;display:flex;height:10px"><div id="d" style="flex:1 0 100px"></div></div></div><div style="clear:both"></div>
        \\<div style="width:0"><div id="e" style="float:left;clear:left;display:flex;height:10px"><div id="f" style="flex:0 1 100px;min-width:0"><div style="width:200px"></div></div></div></div><div style="clear:both"></div>
        \\<div style="width:300px"><div id="g" style="float:left;clear:left;display:flex;height:10px"><div id="h" style="flex:0 1 100px;min-width:0"><div style="width:200px"></div></div></div></div><div style="clear:both"></div>
        \\<div style="width:0"><div id="i" style="float:left;clear:left;display:flex;height:10px"><div id="j" style="flex:1 1 200px;width:50px"><div style="width:100px"></div></div><div id="k" style="flex:1 1 200px;width:50px"></div></div></div><div style="clear:both"></div>
        \\<div style="width:300px"><div id="l" style="float:left;clear:left;display:flex;height:10px"><div id="m" style="flex:1 1 200px;width:50px"><div style="width:100px"></div></div><div id="n" style="flex:1 1 200px;width:50px"></div></div></div><div style="clear:both"></div>
        \\<div style="width:0"><div id="o" style="float:left;clear:left;display:flex;height:10px"><div id="p" style="flex:none"><div style="float:left;width:60px"></div><div style="float:left;width:30px"></div></div></div></div><div style="clear:both"></div>
        \\<div style="width:300px"><div id="q" style="float:left;clear:left;display:flex;height:10px"><div id="r" style="flex:none"><div style="float:left;width:60px"></div><div style="float:left;width:30px"></div></div></div></div><div style="clear:both"></div>
        \\<div style="width:0"><div id="s" style="float:left;clear:left;display:flex;height:10px"><div id="t" style="flex:0 1 0px"><div style="float:left;width:60px"></div><div style="float:left;width:30px"></div></div></div></div><div style="clear:both"></div>
        \\<div style="width:300px"><div id="u" style="float:left;clear:left;display:flex;height:10px"><div id="v" style="flex:0 1 0px"><div style="float:left;width:60px"></div><div style="float:left;width:30px"></div></div></div></div><div style="clear:both"></div>
        \\<div style="width:0"><div id="w" style="float:left;clear:left;display:flex;height:10px"><div id="x" style="flex:0 0 0px"><div style="float:left;width:60px"></div><div style="float:left;width:30px"></div></div></div></div><div style="clear:both"></div>
        \\<div style="width:300px"><div id="y" style="float:left;clear:left;display:flex;height:10px"><div id="z" style="flex:0 0 0px"><div style="float:left;width:60px"></div><div style="float:left;width:30px"></div></div></div></div><div style="clear:both"></div>
        \\<div style="width:0"><div id="aa" style="float:left;clear:left;display:flex;height:10px"><div id="ab" style="flex:1 1 0px"><div style="float:left;width:60px"></div><div style="float:left;width:30px"></div></div></div></div><div style="clear:both"></div>
        \\<div style="width:300px"><div id="ac" style="float:left;clear:left;display:flex;height:10px"><div id="ad" style="flex:1 1 0px"><div style="float:left;width:60px"></div><div style="float:left;width:30px"></div></div></div></div><div style="clear:both"></div>
        \\<div style="width:0"><div id="ae" style="float:left;clear:left;display:flex;height:10px"><div id="af" style="flex:0 0 200px;border:10px solid;box-sizing:border-box;max-width:100px"></div></div></div><div style="clear:both"></div>
        \\<div style="width:300px"><div id="ag" style="float:left;clear:left;display:flex;height:10px"><div id="ah" style="flex:0 0 200px;border:10px solid;box-sizing:border-box;max-width:100px"></div></div></div><div style="clear:both"></div>
        \\<div style="width:0"><div id="ai" style="float:left;clear:left;display:flex;height:10px"><div id="aj" style="flex:1 0 20%;padding:0 3px"><div style="float:left;width:60px"></div><div style="float:left;width:30px"></div></div></div></div><div style="clear:both"></div>
        \\<div style="width:300px"><div id="ak" style="float:left;clear:left;display:flex;height:10px"><div id="al" style="flex:1 0 20%;padding:0 3px"><div style="float:left;width:60px"></div><div style="float:left;width:30px"></div></div></div></div><div style="clear:both"></div>
        \\<div style="width:0"><div id="am" style="float:left;clear:left;display:flex;height:10px"><div id="an" style="flex:0 1 40px;width:70px;margin:0 5px"></div></div></div><div style="clear:both"></div>
        \\<div style="width:300px"><div id="ao" style="float:left;clear:left;display:flex;height:10px"><div id="ap" style="flex:0 1 40px;width:70px;margin:0 5px"></div></div></div><div style="clear:both"></div>
        \\<div style="width:0"><div id="aq" style="float:left;clear:left;display:flex;height:10px"><div id="ar" style="flex:0 0 min-content"><div style="float:left;width:60px"></div><div style="float:left;width:30px"></div></div></div></div><div style="clear:both"></div>
        \\<div style="width:300px"><div id="as" style="float:left;clear:left;display:flex;height:10px"><div id="at" style="flex:0 0 min-content"><div style="float:left;width:60px"></div><div style="float:left;width:30px"></div></div></div></div><div style="clear:both"></div>
        \\<div style="width:0"><div id="au" style="float:left;clear:left;display:flex;height:10px"><div id="av" style="flex:1 1 max-content"><div style="float:left;width:60px"></div><div style="float:left;width:30px"></div></div></div></div><div style="clear:both"></div>
        \\<div style="width:300px"><div id="aw" style="float:left;clear:left;display:flex;height:10px"><div id="ax" style="flex:1 1 max-content"><div style="float:left;width:60px"></div><div style="float:left;width:30px"></div></div></div></div><div style="clear:both"></div>
    , &.{
        .{ "a", .{ 0, 0, 100, 10 } },
        .{ "b", .{ 0, 0, 100, 10 } },
        .{ "c", .{ 0, 10, 100, 10 } },
        .{ "d", .{ 0, 10, 100, 10 } },
        .{ "e", .{ 0, 20, 100, 10 } },
        .{ "f", .{ 0, 20, 100, 10 } },
        .{ "g", .{ 0, 30, 100, 10 } },
        .{ "h", .{ 0, 30, 100, 10 } },
        .{ "i", .{ 0, 40, 100, 10 } },
        .{ "j", .{ 0, 40, 50, 10 } },
        .{ "k", .{ 50, 40, 50, 10 } },
        .{ "l", .{ 0, 50, 100, 10 } },
        .{ "m", .{ 0, 50, 50, 10 } },
        .{ "n", .{ 50, 50, 50, 10 } },
        .{ "o", .{ 0, 60, 60, 10 } },
        .{ "p", .{ 0, 60, 90, 10 } },
        .{ "q", .{ 0, 70, 90, 10 } },
        .{ "r", .{ 0, 70, 90, 10 } },
        .{ "s", .{ 0, 80, 60, 10 } },
        .{ "t", .{ 0, 80, 60, 10 } },
        .{ "u", .{ 0, 90, 60, 10 } },
        .{ "v", .{ 0, 90, 60, 10 } },
        .{ "w", .{ 0, 100, 60, 10 } },
        .{ "x", .{ 0, 100, 60, 10 } },
        .{ "y", .{ 0, 110, 60, 10 } },
        .{ "z", .{ 0, 110, 60, 10 } },
        .{ "aa", .{ 0, 120, 60, 10 } },
        .{ "ab", .{ 0, 120, 60, 10 } },
        .{ "ac", .{ 0, 130, 90, 10 } },
        .{ "ad", .{ 0, 130, 90, 10 } },
        .{ "ae", .{ 0, 140, 100, 10 } },
        .{ "af", .{ 0, 140, 100, 20 } },
        .{ "ag", .{ 0, 150, 100, 10 } },
        .{ "ah", .{ 0, 150, 100, 20 } },
        .{ "ai", .{ 0, 160, 66, 10 } },
        .{ "aj", .{ 0, 160, 66, 10 } },
        .{ "ak", .{ 0, 170, 96, 10 } },
        .{ "al", .{ 0, 170, 96, 10 } },
        .{ "am", .{ 0, 180, 50, 10 } },
        .{ "an", .{ 5, 180, 40, 10 } },
        .{ "ao", .{ 0, 190, 50, 10 } },
        .{ "ap", .{ 5, 190, 40, 10 } },
        .{ "aq", .{ 0, 200, 60, 10 } },
        .{ "ar", .{ 0, 200, 60, 10 } },
        .{ "as", .{ 0, 210, 90, 10 } },
        .{ "at", .{ 0, 210, 60, 10 } },
        .{ "au", .{ 0, 220, 60, 10 } },
        .{ "av", .{ 0, 220, 60, 10 } },
        .{ "aw", .{ 0, 230, 90, 10 } },
        .{ "ax", .{ 0, 230, 90, 10 } },
    });
}

test "a column that wraps is as wide as its lines" {
    try expectBoxes(
        \\<div id="a" style="display:flex;flex-flow:column wrap;height:100px;width:max-content"><div id="b" style="width:50px;flex:0 0 100px;min-height:0"></div><div id="c" style="width:50px;flex:0 0 100px;min-height:0"></div></div>
        \\<div id="d" style="display:flex;flex-flow:column wrap;max-height:100px;width:max-content;padding-left:5px;border-left:9px solid;border-right:6px solid"><div id="e" style="width:40px;flex:0 0 100px;min-height:0"></div><div id="f" style="width:40px;flex:0 0 100px;min-height:0"></div></div>
        \\<div id="g" style="display:flex;flex-flow:column wrap;width:max-content;height:100px"><div id="h" style="width:50px;height:90px"></div><div id="i" style="width:50px;height:100px;order:2"></div><div id="j" style="width:50px;height:10px;order:1"></div></div>
        \\<div id="k" style="display:flex;flex-flow:column wrap;width:max-content;height:100px;flex-wrap:wrap-reverse"><div id="l" style="width:30px;height:100px"></div><div id="m" style="width:70px;height:100px"></div></div>
        \\<div id="n" style="display:flex;flex-flow:column wrap;width:max-content;height:100px;align-content:space-around"><div id="o" style="width:30px;height:100px"></div><div id="p" style="width:70px;height:100px"></div></div>
        \\<div id="q" style="display:flex;flex-flow:column wrap;width:min-content;height:100px"><div id="r" style="width:30px;height:100px"></div><div id="s" style="width:70px;height:100px"></div></div>
        \\<div id="t" style="display:flex;flex-flow:column wrap;width:max-content;height:100px;gap:3px 80px"><div id="u" style="width:10px;height:50px"></div><div id="v" style="width:10px;height:50px"></div></div>
        \\<div id="w" style="display:flex;flex-flow:column wrap;width:max-content;height:100px"><div id="x" style="flex:0 0 100px;min-height:0"><div style="width:75px"></div></div><div id="y" style="flex:0 0 100px;min-height:0;max-width:25px"><div style="width:50px"></div></div></div>
        \\<div id="z" style="display:flex;flex-flow:column wrap;width:max-content"><div id="aa" style="width:10px;height:50px"></div><div id="ab" style="width:10px;height:50px"></div></div>
    , &.{
        .{ "a", .{ 0, 0, 100, 100 } },
        .{ "b", .{ 0, 0, 50, 100 } },
        .{ "c", .{ 50, 0, 50, 100 } },
        .{ "d", .{ 0, 100, 100, 100 } },
        .{ "e", .{ 14, 100, 40, 100 } },
        .{ "f", .{ 54, 100, 40, 100 } },
        .{ "g", .{ 0, 200, 100, 100 } },
        .{ "h", .{ 0, 200, 50, 90 } },
        .{ "i", .{ 50, 200, 50, 100 } },
        .{ "j", .{ 0, 290, 50, 10 } },
        .{ "k", .{ 0, 300, 100, 100 } },
        .{ "l", .{ 70, 300, 30, 100 } },
        .{ "m", .{ 0, 300, 70, 100 } },
        .{ "n", .{ 0, 400, 100, 100 } },
        .{ "o", .{ 0, 400, 30, 100 } },
        .{ "p", .{ 30, 400, 70, 100 } },
        .{ "q", .{ 0, 500, 70, 100 } },
        .{ "r", .{ 0, 500, 30, 100 } },
        .{ "s", .{ 30, 500, 70, 100 } },
        .{ "t", .{ 0, 600, 100, 100 } },
        .{ "u", .{ 0, 600, 10, 50 } },
        .{ "v", .{ 90, 600, 10, 50 } },
        .{ "w", .{ 0, 700, 100, 100 } },
        .{ "x", .{ 0, 700, 75, 100 } },
        .{ "y", .{ 75, 700, 25, 100 } },
        .{ "z", .{ 0, 800, 10, 100 } },
        .{ "aa", .{ 0, 800, 10, 50 } },
        .{ "ab", .{ 0, 850, 10, 50 } },
    });
}

test "what the height of an item is for the percentages in it" {
    try expectBoxes(
        \\<div style="display:flex;flex-direction:column"><div id="a" style="height:0;flex:0 0 100px"><div id="b" style="width:10px;height:100%"></div></div></div>
        \\<div style="display:flex;width:100px"><div style="height:60px"></div><div id="c" style="width:50px"><div id="d" style="height:40px;position:relative;top:-50%"></div></div></div>
        \\<div style="display:flex;flex-direction:column;height:50px"><div id="e" style="flex:1"><div id="f" style="height:50%"></div></div></div>
        \\<div style="display:flex;flex-direction:column"><div id="g" style="flex:0 1 40px"><div id="h" style="height:50%"></div></div></div>
        \\<div style="display:flex;flex-direction:column"><div id="i" style="flex:1 0 40px"><div id="j" style="height:50%"></div></div></div>
        \\<div style="display:flex;flex-direction:column"><div id="k" style="flex:none;height:40px"><div id="l" style="height:50%"></div></div></div>
        \\<div style="display:flex;flex-direction:column;min-height:50px"><div id="m" style="flex:1"><div id="n" style="height:50%"></div></div></div>
        \\<div style="display:flex;width:90px"><div id="o" style="flex:1"><div style="height:30px"></div></div><div id="p" style="flex:1"><div id="q" style="height:50%"></div></div></div>
        \\<div style="display:flex;flex-wrap:wrap;width:90px"><div id="r" style="flex:1"><div style="height:30px"></div></div><div id="s" style="flex:1"><div id="t" style="height:50%"></div></div></div>
        \\<div style="display:flex;width:90px;align-items:start"><div id="u" style="flex:1;height:30px"></div><div id="v" style="flex:1"><div id="w" style="height:50%"><div style="height:8px"></div></div></div></div>
        \\<div style="display:grid;grid:40px/50px"><div id="x"><div id="y" style="position:relative;top:50%;height:4px"></div></div></div>
        \\<div style="display:grid;grid:40px/50px"><div id="z" style="height:50%"><div id="aa" style="position:relative;bottom:50%;height:4px"></div></div></div>
        \\<div style="display:flex;flex-direction:column"><div id="ab" style="flex:0 0 40px"><div id="ac" style="position:relative;top:50%;height:4px"></div></div></div>
        \\<div><div id="ad" style="position:relative;top:50%;height:4px"></div></div>
    , &.{
        .{ "a", .{ 0, 0, 320, 100 } },
        .{ "b", .{ 0, 0, 10, 100 } },
        .{ "c", .{ 0, 100, 50, 60 } },
        .{ "d", .{ 0, 70, 50, 40 } },
        .{ "e", .{ 0, 160, 320, 50 } },
        .{ "f", .{ 0, 160, 320, 25 } },
        .{ "g", .{ 0, 210, 320, 40 } },
        .{ "h", .{ 0, 210, 320, 20 } },
        .{ "i", .{ 0, 250, 320, 40 } },
        .{ "j", .{ 0, 250, 320, 20 } },
        .{ "k", .{ 0, 290, 320, 40 } },
        .{ "l", .{ 0, 290, 320, 20 } },
        .{ "m", .{ 0, 330, 320, 50 } },
        .{ "n", .{ 0, 330, 320, 0 } },
        .{ "o", .{ 0, 380, 45, 30 } },
        .{ "p", .{ 45, 380, 45, 30 } },
        .{ "q", .{ 45, 380, 45, 15 } },
        .{ "r", .{ 0, 410, 45, 30 } },
        .{ "s", .{ 45, 410, 45, 30 } },
        .{ "t", .{ 45, 410, 45, 15 } },
        .{ "u", .{ 0, 440, 45, 30 } },
        .{ "v", .{ 45, 440, 45, 8 } },
        .{ "w", .{ 45, 440, 45, 8 } },
        .{ "x", .{ 0, 470, 50, 40 } },
        .{ "y", .{ 0, 490, 50, 4 } },
        .{ "z", .{ 0, 510, 50, 20 } },
        .{ "aa", .{ 0, 500, 50, 4 } },
        .{ "ab", .{ 0, 550, 320, 40 } },
        .{ "ac", .{ 0, 570, 320, 4 } },
        .{ "ad", .{ 0, 590, 320, 4 } },
    });
}

test "a box out of flow anywhere in a grid lies in the area that it asks for" {
    try expectBoxes(
        \\<div style="display:grid;position:relative;grid:20px 30px/40px 50px;padding:3px;width:150px;margin-bottom:5px"><div style="grid-area:1/1;margin:2px"><div id="a" style="position:absolute;grid-area:2/2;inset:0"></div><div id="b" style="position:absolute;grid-column:2;width:50%;height:50%"></div><div id="c" style="position:absolute;grid-area:1/1/2/3;right:0;bottom:0;width:4px;height:4px"></div><p style="margin:0"><b id="d" style="position:absolute;grid-row:2;top:1px;left:1px;width:9px;height:100%"></b></p></div></div>
        \\<div style="display:grid;position:relative;grid:20px 30px/40px 50px;width:150px;margin-bottom:5px"><div style="grid-area:1/2;position:relative"><div id="e" style="position:absolute;grid-area:2/2;inset:0"></div></div></div>
        \\<div style="display:grid;position:relative;grid:20px 30px/40px 50px;width:150px;margin-bottom:5px"><div style="grid-area:1/2;display:grid;grid:10px/25px 25px"><div id="f" style="position:absolute;grid-area:2/2;inset:0"></div></div></div>
        \\<div style="display:grid;position:relative;grid:20px 30px/40px 50px;width:150px;margin-bottom:5px"><div style="grid-area:1/2"><div id="g" style="position:fixed;grid-area:2/2;inset:0 auto auto 0;width:7px;height:7px"></div></div></div>
    , &.{
        .{ "a", .{ 43, 23, 113, 33 } },
        .{ "b", .{ 5, 5, 56.5, 28 } },
        .{ "c", .{ 89, 19, 4, 4 } },
        .{ "d", .{ 1, 24, 9, 33 } },
        .{ "e", .{ 40, 61, 50, 20 } },
        .{ "f", .{ 40, 136, 110, 30 } },
        .{ "g", .{ 0, 0, 7, 7 } },
    });
}

test "a box around floats is as wide as they are side by side" {
    try expectBoxes(
        \\<div style="width:600px"><div id="a" style="float:left;clear:left;font-size:0;line-height:0"><div style="float:left;width:60px;height:10px;"></div><div style="float:left;width:30px;height:10px;"></div></div></div><div style="clear:both"></div>
        \\<div style="width:600px"><div id="b" style="float:left;clear:left;font-size:0;line-height:0"><div style="float:left;width:60px;height:10px;"></div><div style="float:left;width:30px;height:10px;float:right;"></div></div></div><div style="clear:both"></div>
        \\<div style="width:600px"><div id="c" style="float:left;clear:left;font-size:0;line-height:0"><div style="float:left;width:60px;height:10px;"></div><div style="float:left;width:30px;height:10px;clear:left"></div></div></div><div style="clear:both"></div>
        \\<div style="width:600px"><div id="d" style="float:left;clear:left;font-size:0;line-height:0"><div style="float:left;width:60px;height:10px;"></div><div style="float:left;width:30px;height:10px;float:right;clear:left"></div></div></div><div style="clear:both"></div>
        \\<div style="width:600px"><div id="e" style="float:left;clear:left;font-size:0;line-height:0"><div style="float:left;width:60px;height:10px;"></div><div style="float:left;width:30px;height:10px;float:right;"></div><div style="float:left;width:20px;height:10px;clear:left"></div></div></div><div style="clear:both"></div>
        \\<div style="width:600px"><div id="f" style="float:left;clear:left;font-size:0;line-height:0"><div style="float:left;width:60px;height:10px;"></div><div style="float:left;width:30px;height:10px;float:right;"></div><div style="float:left;width:50px;height:10px;float:right;clear:right"></div></div></div><div style="clear:both"></div>
        \\<div style="width:600px"><div id="g" style="float:left;clear:left;font-size:0;line-height:0"><div style="float:left;width:60px;height:10px;"></div><div style="float:left;width:30px;height:10px;float:right;"></div><div style="float:left;width:5px;height:10px;"></div><div style="float:left;width:20px;height:10px;clear:both"></div></div></div><div style="clear:both"></div>
        \\<div style="width:600px"><div id="h" style="float:left;clear:left;font-size:0;line-height:0"><div style="float:left;width:60px;height:10px;margin:0 5px"></div><div style="float:left;width:30px;height:10px;"></div></div></div><div style="clear:both"></div>
        \\<div style="width:600px"><div id="i" style="float:left;clear:left;font-size:0;line-height:0"><div style="float:left;width:60px;height:10px;margin-right:-20px"></div><div style="float:left;width:30px;height:10px;"></div></div></div><div style="clear:both"></div>
        \\<div style="width:600px"><div id="j" style="float:left;clear:left;font-size:0;line-height:0"><div style="float:left;width:60px;height:10px;"></div><div style="float:left;width:30px;height:10px;margin-left:-100px"></div></div></div><div style="clear:both"></div>
        \\<div style="width:600px"><div id="k" style="float:left;clear:left;font-size:0;line-height:0"><div style="float:left;width:60px;height:10px;"></div><div style="display:inline-block;width:30px;height:10px;"></div></div></div><div style="clear:both"></div>
        \\<div style="width:600px"><div id="l" style="float:left;clear:left;font-size:0;line-height:0"><div style="float:left;width:60px;height:10px;"></div><div style=""><div style="display:inline-block;width:30px;height:10px;"></div></div></div></div><div style="clear:both"></div>
        \\<div style="width:600px"><div id="m" style="float:left;clear:left;font-size:0;line-height:0"><div style="float:left;width:60px;height:10px;"></div><div style="width:40px;height:10px;"></div></div></div><div style="clear:both"></div>
        \\<div style="width:600px"><div id="n" style="float:left;clear:left;font-size:0;line-height:0"><div style="float:left;width:60px;height:10px;"></div><div style="width:80px;height:10px;"></div></div></div><div style="clear:both"></div>
        \\<div style="width:600px"><div id="o" style="float:left;clear:left;font-size:0;line-height:0"><div style="float:left;width:60px;height:10px;"></div><div style="width:40px;height:10px;margin-left:10px"></div></div></div><div style="clear:both"></div>
        \\<div style="width:600px"><div id="p" style="float:left;clear:left;font-size:0;line-height:0"><div style="float:left;width:60px;height:10px;"></div><div style="overflow:hidden"><div style="display:inline-block;width:30px;height:10px;"></div></div></div></div><div style="clear:both"></div>
        \\<div style="width:600px"><div id="q" style="float:left;clear:left;font-size:0;line-height:0"><div style="float:left;width:60px;height:10px;"></div><div style="overflow:hidden;margin-left:10px"><div style="display:inline-block;width:30px;height:10px;"></div></div></div></div><div style="clear:both"></div>
        \\<div style="width:600px"><div id="r" style="float:left;clear:left;font-size:0;line-height:0"><div style="float:left;width:60px;height:10px;"></div><div style="overflow:hidden;margin-left:70px;margin-right:4px"><div style="display:inline-block;width:30px;height:10px;"></div></div></div></div><div style="clear:both"></div>
        \\<div style="width:600px"><div id="s" style="float:left;clear:left;font-size:0;line-height:0"><div style="float:left;width:60px;height:10px;float:right;"></div><div style="overflow:hidden;margin-left:70px;margin-right:4px"><div style="display:inline-block;width:30px;height:10px;"></div></div></div></div><div style="clear:both"></div>
        \\<div style="width:600px"><div id="t" style="float:left;clear:left;font-size:0;line-height:0"><div style="float:left;width:60px;height:10px;"></div><div style="overflow:hidden;clear:left"><div style="display:inline-block;width:30px;height:10px;"></div></div></div></div><div style="clear:both"></div>
        \\<div style="width:600px"><div id="u" style="float:left;clear:left;font-size:0;line-height:0"><div style="float:left;width:60px;height:10px;"></div><div style="display:flex"><div style="display:inline-block;width:30px;height:10px;"></div></div></div></div><div style="clear:both"></div>
        \\<div style="width:600px"><div id="v" style="float:left;clear:left;font-size:0;line-height:0"><div style="float:left;width:60px;height:10px;"></div><div style="display:grid"><div style="width:30px;height:10px;"></div></div></div></div><div style="clear:both"></div>
        \\<div style="width:600px"><div id="w" style="float:left;clear:left;font-size:0;line-height:0"><div style="float:left;width:60px;height:10px;"></div><div style=""></div><div style="display:inline-block;width:30px;height:10px;"></div></div></div><div style="clear:both"></div>
        \\<div style="width:600px"><div id="x" style="float:left;clear:left;font-size:0;line-height:0"><div style="float:left;width:60px;height:10px;"></div><div style=""></div><div style="float:left;width:30px;height:10px;"></div></div></div><div style="clear:both"></div>
        \\<div style="width:600px"><div id="y" style="float:left;clear:left;font-size:0;line-height:0"><div style=""><div style="float:left;width:30px;height:10px;"></div></div><div style="float:left;width:60px;height:10px;"></div></div></div><div style="clear:both"></div>
        \\<div style="width:600px"><div id="z" style="float:left;clear:left;font-size:0;line-height:0"><div style=""><div style="float:left;width:30px;height:10px;"></div><div style=""><div style="float:left;width:20px;height:10px;"></div></div></div><div style="float:left;width:60px;height:10px;"></div></div></div><div style="clear:both"></div>
        \\<div style="width:600px"><div id="aa" style="float:left;clear:left;font-size:0;line-height:0"><div style="float:left;width:60px;height:10px;"></div><div style=""><div style="display:inline-block;width:30px;height:10px;"></div></div><div style="float:left;width:50px;height:10px;"></div></div></div><div style="clear:both"></div>
        \\<div style="width:600px"><div id="ab" style="float:left;clear:left;font-size:0;line-height:0"><div style="display:inline-block;width:30px;height:10px;"></div><div style=""><div style="float:left;width:20px;height:10px;"></div></div><div style="display:inline-block;width:40px;height:10px;"></div></div></div><div style="clear:both"></div>
        \\<div style="width:600px"><div id="ac" style="float:left;clear:left;font-size:0;line-height:0"><div style="float:left;width:60px;height:10px;"></div><div style="position:absolute;width:200px"></div><div style="float:left;width:30px;height:10px;"></div></div></div><div style="clear:both"></div>
        \\<div style="width:600px"><div id="ad" style="float:left;clear:left;font-size:0;line-height:0"><div style="clear:left;float:left"><div style="float:left;width:60px;height:10px;"></div><div style="float:left;width:30px;height:10px;"></div></div><div style="float:left;width:20px;height:10px;"></div></div></div><div style="clear:both"></div>
    , &.{
        .{ "a", .{ 0, 0, 90, 10 } },
        .{ "b", .{ 0, 10, 90, 10 } },
        .{ "c", .{ 0, 20, 60, 20 } },
        .{ "d", .{ 0, 40, 60, 20 } },
        .{ "e", .{ 0, 60, 90, 20 } },
        .{ "f", .{ 0, 80, 110, 20 } },
        .{ "g", .{ 0, 100, 95, 20 } },
        .{ "h", .{ 0, 120, 100, 10 } },
        .{ "i", .{ 0, 130, 70, 10 } },
        .{ "j", .{ 0, 140, 60, 10 } },
        .{ "k", .{ 0, 150, 90, 10 } },
        .{ "l", .{ 0, 160, 60, 20 } },
        .{ "m", .{ 0, 180, 60, 10 } },
        .{ "n", .{ 0, 190, 80, 10 } },
        .{ "o", .{ 0, 200, 60, 10 } },
        .{ "p", .{ 0, 210, 90, 10 } },
        .{ "q", .{ 0, 220, 90, 10 } },
        .{ "r", .{ 0, 230, 104, 10 } },
        .{ "s", .{ 0, 240, 160, 10 } },
        .{ "t", .{ 0, 250, 60, 20 } },
        .{ "u", .{ 0, 270, 90, 10 } },
        .{ "v", .{ 0, 280, 90, 10 } },
        .{ "w", .{ 0, 290, 60, 20 } },
        .{ "x", .{ 0, 310, 60, 20 } },
        .{ "y", .{ 0, 330, 60, 20 } },
        .{ "z", .{ 0, 350, 60, 20 } },
        .{ "aa", .{ 0, 370, 60, 30 } },
        .{ "ab", .{ 0, 400, 40, 30 } },
        .{ "ac", .{ 0, 430, 90, 10 } },
        .{ "ad", .{ 0, 440, 110, 10 } },
    });
}

test "a line height of zero leaves no room for the text" {
    try expectBoxes(
        \\<div id="a" style="line-height:0">text</div><div id="b" style="line-height:0px">text<br>text</div><div id="c" style="line-height:10px">text</div>
    , &.{ .{ "a", .{ 0, 0, 320, 0 } }, .{ "b", .{ 0, 0, 320, 0 } }, .{ "c", .{ 0, 0, 320, 10 } } });
}
