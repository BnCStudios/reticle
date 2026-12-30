//! Tables: their columns, and the cells that span them.

const std = @import("std");
const render = @import("render");
const testing = std.testing;
const expectBoxes = @import("flex_grid_tests.zig").expectBoxes;

test "columns that no cell starts in take no space" {
    try expectBoxes(
        \\<table id="a"  style="border-spacing:2px;font-size:0;"><tr><td id="b"  style="padding:0"><div style="width:20px;height:5px"></div></td><td id="c"  style="padding:0"><div style="width:30px;height:5px"></div></td></tr><tr><td id="d" colspan=5 style="padding:0"><div style="width:10px;height:5px"></div></td></tr></table>
        \\<table id="e"  style="border-spacing:2px;font-size:0;"><tr><td id="f"  style="padding:0"><div style="width:20px;height:5px"></div></td><td id="g"  style="padding:0"><div style="width:30px;height:5px"></div></td></tr><tr><td id="h" colspan=5 style="padding:0"><div style="width:90px;height:5px"></div></td></tr></table>
        \\<table id="i"  style="border-spacing:2px;font-size:0;"><tr><td id="j"  style="padding:0"><div style="width:20px;height:5px"></div></td><td id="k"  style="padding:0"><div style="width:30px;height:5px"></div></td><td id="l"  style="padding:0"><div style="width:40px;height:5px"></div></td></tr><tr><td id="m" colspan=1000 style="padding:0"><div style="width:10px;height:5px"></div></td></tr></table>
        \\<table id="n"  style="border-spacing:2px;font-size:0;"><tr><td id="o"  style="padding:0"><div style="width:20px;height:5px"></div></td><td id="p"  style="padding:0"><div style="width:30px;height:5px"></div></td><td id="q"  style="padding:0"><div style="width:40px;height:5px"></div></td></tr><tr><td id="r" colspan=1000 style="padding:0"><div style="width:200px;height:5px"></div></td></tr></table>
        \\<table id="s"  style="border-spacing:2px;font-size:0;"><tr><td id="t" colspan=100 style="padding:0"><div style="width:50px;height:5px"></div></td></tr></table>
        \\<table id="u"  style="border-spacing:2px;font-size:0;"><tr><td id="v" colspan=1000 style="padding:0"><div style="width:50px;height:5px"></div></td><td id="w" colspan=1000 style="padding:0"><div style="width:20px;height:5px"></div></td></tr><tr><td id="x"  style="padding:0"><div style="width:5px;height:5px"></div></td><td id="y"  style="padding:0"><div style="width:6px;height:5px"></div></td></tr></table>
        \\<table id="z"  style="border-spacing:2px;font-size:0;"><tr><td id="aa" colspan=3 style="padding:0"><div style="width:60px;height:5px"></div></td></tr><tr><td id="ab" colspan=2 style="padding:0"><div style="width:40px;height:5px"></div></td><td id="ac"  style="padding:0"><div style="width:10px;height:5px"></div></td></tr></table>
        \\<table id="ad"  style="border-spacing:2px;font-size:0;"><tr><td id="ae" colspan=2 style="padding:0"><div style="width:20px;height:5px"></div></td><td id="af"  style="padding:0"><div style="width:30px;height:5px"></div></td></tr><tr><td id="ag"  style="padding:0"><div style="width:20px;height:5px"></div></td><td id="ah" colspan=2 style="padding:0"><div style="width:30px;height:5px"></div></td></tr></table>
        \\<table id="ai"  style="border-spacing:2px;font-size:0;"><tr><td id="aj" colspan=70 style="padding:0"><div style="width:20px;height:5px"></div></td><td id="ak"  style="padding:0"><div style="width:30px;height:5px"></div></td></tr><tr><td id="al"  style="padding:0"><div style="width:20px;height:5px"></div></td><td id="am"  style="padding:0"><div style="width:30px;height:5px"></div></td></tr></table>
        \\<table id="an"  style="border-spacing:2px;font-size:0;width:200px"><tr><td id="ao"  style="padding:0"><div style="width:20px;height:5px"></div></td><td id="ap"  style="padding:0"><div style="width:30px;height:5px"></div></td></tr><tr><td id="aq" colspan=5 style="padding:0"><div style="width:10px;height:5px"></div></td></tr></table>
        \\<table id="ar"  style="border-spacing:2px;font-size:0;width:200px;table-layout:fixed"><tr><td id="as"  style="padding:0"><div style="width:20px;height:5px"></div></td><td id="at"  style="padding:0"><div style="width:30px;height:5px"></div></td></tr><tr><td id="au" colspan=5 style="padding:0"><div style="width:10px;height:5px"></div></td></tr></table>
        \\<table id="av"  style="border-spacing:2px;font-size:0;width:200px;table-layout:fixed"><tr><td id="aw" colspan=3 style="padding:0"><div style="width:20px;height:5px"></div></td><td id="ax"  style="padding:0"><div style="width:30px;height:5px"></div></td></tr><tr><td id="ay"  style="padding:0"><div style="width:10px;height:5px"></div></td><td id="az"  style="padding:0"><div style="width:5px;height:5px"></div></td></tr></table>
    , &.{
        .{ "a", .{ 0, 0, 56, 16 } },
        .{ "b", .{ 2, 2, 20, 5 } },
        .{ "c", .{ 24, 2, 30, 5 } },
        .{ "d", .{ 2, 9, 52, 5 } },
        .{ "e", .{ 0, 16, 94, 16 } },
        .{ "f", .{ 2, 18, 35.1875, 5 } },
        .{ "g", .{ 39.1875, 18, 52.8125, 5 } },
        .{ "h", .{ 2, 25, 90, 5 } },
        .{ "i", .{ 0, 32, 98, 16 } },
        .{ "j", .{ 2, 34, 20, 5 } },
        .{ "k", .{ 24, 34, 30, 5 } },
        .{ "l", .{ 56, 34, 40, 5 } },
        .{ "m", .{ 2, 41, 94, 5 } },
        .{ "n", .{ 0, 48, 204, 16 } },
        .{ "o", .{ 2, 50, 43.546875, 5 } },
        .{ "p", .{ 47.546875, 50, 65.328125, 5 } },
        .{ "q", .{ 114.875, 50, 87.125, 5 } },
        .{ "r", .{ 2, 57, 200, 5 } },
        .{ "s", .{ 0, 64, 54, 9 } },
        .{ "t", .{ 2, 66, 50, 5 } },
        .{ "u", .{ 0, 73, 76, 16 } },
        .{ "v", .{ 2, 75, 50, 5 } },
        .{ "w", .{ 54, 75, 20, 5 } },
        .{ "x", .{ 2, 82, 21.8125, 5 } },
        .{ "y", .{ 25.8125, 82, 26.1875, 5 } },
        .{ "z", .{ 0, 89, 64, 16 } },
        .{ "aa", .{ 2, 91, 60, 5 } },
        .{ "ab", .{ 2, 98, 46.390625, 5 } },
        .{ "ac", .{ 50.390625, 98, 11.609375, 5 } },
        .{ "ad", .{ 0, 105, 58, 16 } },
        .{ "ae", .{ 2, 107, 22, 5 } },
        .{ "af", .{ 26, 107, 30, 5 } },
        .{ "ag", .{ 2, 114, 20, 5 } },
        .{ "ah", .{ 24, 114, 32, 5 } },
        .{ "ai", .{ 0, 121, 88, 16 } },
        .{ "aj", .{ 2, 123, 52, 5 } },
        .{ "ak", .{ 56, 123, 30, 5 } },
        .{ "al", .{ 2, 130, 20, 5 } },
        .{ "am", .{ 24, 130, 30, 5 } },
        .{ "an", .{ 0, 137, 200, 16 } },
        .{ "ao", .{ 2, 139, 77.59375, 5 } },
        .{ "ap", .{ 81.59375, 139, 116.40625, 5 } },
        .{ "aq", .{ 2, 146, 196, 5 } },
        .{ "ar", .{ 0, 153, 200, 16 } },
        .{ "as", .{ 2, 155, 37.59375, 5 } },
        .{ "at", .{ 41.59375, 155, 37.59375, 5 } },
        .{ "au", .{ 2, 162, 196, 5 } },
        .{ "av", .{ 0, 169, 200, 16 } },
        .{ "aw", .{ 2, 171, 146.5, 5 } },
        .{ "ax", .{ 150.5, 171, 47.5, 5 } },
        .{ "ay", .{ 2, 178, 47.5, 5 } },
        .{ "az", .{ 51.5, 178, 47.5, 5 } },
    });
}

test "a cell starts in the next free column even if it runs into another" {
    try expectBoxes(
        \\<table id="a"  style="border-spacing:2px;font-size:0;"><tr><td id="b"  style="padding:0"><div style="width:10px;height:5px"></div></td><td id="c" rowspan=2 style="padding:0"><div style="width:10px;height:5px"></div></td><td id="d"  style="padding:0"><div style="width:10px;height:5px"></div></td></tr><tr><td id="e" colspan=2 style="padding:0"><div style="width:30px;height:5px"></div></td><td id="f"  style="padding:0"><div style="width:10px;height:5px"></div></td></tr></table>
        \\<table id="g"  style="border-spacing:2px;font-size:0;"><tr><td id="h" rowspan=3 style="padding:0"><div style="width:10px;height:30px"></div></td><td id="i"  style="padding:0"><div style="width:10px;height:5px"></div></td></tr><tr><td id="j" colspan=2 style="padding:0"><div style="width:10px;height:5px"></div></td></tr><tr><td id="k"  style="padding:0"><div style="width:10px;height:5px"></div></td><td id="l"  style="padding:0"><div style="width:10px;height:5px"></div></td><td id="m"  style="padding:0"><div style="width:10px;height:5px"></div></td></tr></table>
    , &.{
        .{ "a", .{ 0, 0, 46, 16 } },
        .{ "b", .{ 2, 2, 14, 5 } },
        .{ "c", .{ 18, 2, 14, 12 } },
        .{ "d", .{ 34, 2, 10, 5 } },
        .{ "e", .{ 2, 9, 30, 5 } },
        .{ "f", .{ 34, 9, 10, 5 } },
        .{ "g", .{ 0, 16, 50, 34 } },
        .{ "h", .{ 2, 18, 10, 30 } },
        .{ "i", .{ 14, 18, 10, 8.65625 } },
        .{ "j", .{ 14, 28.65625, 22, 8.65625 } },
        .{ "k", .{ 14, 39.3125, 10, 8.6875 } },
        .{ "l", .{ 26, 39.3125, 10, 8.6875 } },
        .{ "m", .{ 38, 39.3125, 10, 8.6875 } },
    });
}

test "a table that shrinks to fit has the width of all of its columns" {
    try expectBoxes(
        \\<div id="a" style="float:left;clear:left"><table id="b"  style="border-spacing:2px;font-size:0;"><tr><td id="c"  style="padding:0"><div style="width:20px;height:5px"></div></td><td id="d"  style="padding:0"><div style="width:30px;height:5px"></div></td><td id="e"  style="padding:0"><div style="width:40px;height:5px"></div></td></tr><tr><td id="f" colspan=1000 style="padding:0"><div style="width:10px;height:5px"></div></td></tr></table></div>
        \\<div id="g" style="float:left;clear:left"><table id="h"  style="border-spacing:2px;font-size:0;"><tr><td id="i"  style="padding:0"><div style="width:1px;height:5px"></div></td><td id="j"  style="padding:0"><div style="width:1px;height:5px"></div></td><td id="k"  style="padding:0"><div style="width:1px;height:5px"></div></td><td id="l"  style="padding:0"><div style="width:1px;height:5px"></div></td><td id="m"  style="padding:0"><div style="width:1px;height:5px"></div></td><td id="n"  style="padding:0"><div style="width:1px;height:5px"></div></td><td id="o"  style="padding:0"><div style="width:1px;height:5px"></div></td><td id="p"  style="padding:0"><div style="width:1px;height:5px"></div></td><td id="q"  style="padding:0"><div style="width:1px;height:5px"></div></td><td id="r"  style="padding:0"><div style="width:1px;height:5px"></div></td><td id="s"  style="padding:0"><div style="width:1px;height:5px"></div></td><td id="t"  style="padding:0"><div style="width:1px;height:5px"></div></td><td id="u"  style="padding:0"><div style="width:1px;height:5px"></div></td><td id="v"  style="padding:0"><div style="width:1px;height:5px"></div></td><td id="w"  style="padding:0"><div style="width:1px;height:5px"></div></td><td id="x"  style="padding:0"><div style="width:1px;height:5px"></div></td><td id="y"  style="padding:0"><div style="width:1px;height:5px"></div></td><td id="z"  style="padding:0"><div style="width:1px;height:5px"></div></td><td id="aa"  style="padding:0"><div style="width:1px;height:5px"></div></td><td id="ab"  style="padding:0"><div style="width:1px;height:5px"></div></td><td id="ac"  style="padding:0"><div style="width:1px;height:5px"></div></td><td id="ad"  style="padding:0"><div style="width:1px;height:5px"></div></td><td id="ae"  style="padding:0"><div style="width:1px;height:5px"></div></td><td id="af"  style="padding:0"><div style="width:1px;height:5px"></div></td><td id="ag"  style="padding:0"><div style="width:1px;height:5px"></div></td><td id="ah"  style="padding:0"><div style="width:1px;height:5px"></div></td><td id="ai"  style="padding:0"><div style="width:1px;height:5px"></div></td><td id="aj"  style="padding:0"><div style="width:1px;height:5px"></div></td><td id="ak"  style="padding:0"><div style="width:1px;height:5px"></div></td><td id="al"  style="padding:0"><div style="width:1px;height:5px"></div></td><td id="am"  style="padding:0"><div style="width:1px;height:5px"></div></td><td id="an"  style="padding:0"><div style="width:1px;height:5px"></div></td><td id="ao"  style="padding:0"><div style="width:1px;height:5px"></div></td><td id="ap"  style="padding:0"><div style="width:1px;height:5px"></div></td><td id="aq"  style="padding:0"><div style="width:1px;height:5px"></div></td><td id="ar"  style="padding:0"><div style="width:1px;height:5px"></div></td><td id="as"  style="padding:0"><div style="width:1px;height:5px"></div></td><td id="at"  style="padding:0"><div style="width:1px;height:5px"></div></td><td id="au"  style="padding:0"><div style="width:1px;height:5px"></div></td><td id="av"  style="padding:0"><div style="width:1px;height:5px"></div></td><td id="aw"  style="padding:0"><div style="width:1px;height:5px"></div></td><td id="ax"  style="padding:0"><div style="width:1px;height:5px"></div></td><td id="ay"  style="padding:0"><div style="width:1px;height:5px"></div></td><td id="az"  style="padding:0"><div style="width:1px;height:5px"></div></td><td id="ba"  style="padding:0"><div style="width:1px;height:5px"></div></td><td id="bb"  style="padding:0"><div style="width:1px;height:5px"></div></td><td id="bc"  style="padding:0"><div style="width:1px;height:5px"></div></td><td id="bd"  style="padding:0"><div style="width:1px;height:5px"></div></td><td id="be"  style="padding:0"><div style="width:1px;height:5px"></div></td><td id="bf"  style="padding:0"><div style="width:1px;height:5px"></div></td><td id="bg"  style="padding:0"><div style="width:1px;height:5px"></div></td><td id="bh"  style="padding:0"><div style="width:1px;height:5px"></div></td><td id="bi"  style="padding:0"><div style="width:1px;height:5px"></div></td><td id="bj"  style="padding:0"><div style="width:1px;height:5px"></div></td><td id="bk"  style="padding:0"><div style="width:1px;height:5px"></div></td><td id="bl"  style="padding:0"><div style="width:1px;height:5px"></div></td><td id="bm"  style="padding:0"><div style="width:1px;height:5px"></div></td><td id="bn"  style="padding:0"><div style="width:1px;height:5px"></div></td><td id="bo"  style="padding:0"><div style="width:1px;height:5px"></div></td><td id="bp"  style="padding:0"><div style="width:1px;height:5px"></div></td><td id="bq"  style="padding:0"><div style="width:1px;height:5px"></div></td><td id="br"  style="padding:0"><div style="width:1px;height:5px"></div></td><td id="bs"  style="padding:0"><div style="width:1px;height:5px"></div></td><td id="bt"  style="padding:0"><div style="width:1px;height:5px"></div></td><td id="bu"  style="padding:0"><div style="width:1px;height:5px"></div></td><td id="bv"  style="padding:0"><div style="width:1px;height:5px"></div></td><td id="bw"  style="padding:0"><div style="width:1px;height:5px"></div></td><td id="bx"  style="padding:0"><div style="width:1px;height:5px"></div></td><td id="by"  style="padding:0"><div style="width:1px;height:5px"></div></td><td id="bz"  style="padding:0"><div style="width:1px;height:5px"></div></td><td id="ca"  style="padding:0"><div style="width:1px;height:5px"></div></td><td id="cb"  style="padding:0"><div style="width:1px;height:5px"></div></td><td id="cc"  style="padding:0"><div style="width:1px;height:5px"></div></td><td id="cd"  style="padding:0"><div style="width:1px;height:5px"></div></td><td id="ce"  style="padding:0"><div style="width:1px;height:5px"></div></td><td id="cf"  style="padding:0"><div style="width:1px;height:5px"></div></td><td id="cg"  style="padding:0"><div style="width:1px;height:5px"></div></td><td id="ch"  style="padding:0"><div style="width:1px;height:5px"></div></td><td id="ci"  style="padding:0"><div style="width:1px;height:5px"></div></td><td id="cj"  style="padding:0"><div style="width:1px;height:5px"></div></td></tr></table></div>
        \\<div id="ck" style="float:left;clear:left"><table id="cl"  style="border-spacing:2px;font-size:0;"><tr><td id="cm" rowspan=2 style="padding:0"><div style="width:10px;height:5px"></div></td><td id="cn"  style="padding:0"><div style="width:10px;height:5px"></div></td></tr><tr><td id="co"  style="padding:0"><div style="width:30px;height:5px"></div></td></tr></table></div>
    , &.{
        .{ "a", .{ 0, 0, 98, 16 } },
        .{ "b", .{ 0, 0, 98, 16 } },
        .{ "c", .{ 2, 2, 20, 5 } },
        .{ "d", .{ 24, 2, 30, 5 } },
        .{ "e", .{ 56, 2, 40, 5 } },
        .{ "f", .{ 2, 9, 94, 5 } },
        .{ "g", .{ 0, 16, 242, 9 } },
        .{ "h", .{ 0, 16, 242, 9 } },
        .{ "i", .{ 2, 18, 1, 5 } },
        .{ "j", .{ 5, 18, 1, 5 } },
        .{ "k", .{ 8, 18, 1, 5 } },
        .{ "l", .{ 11, 18, 1, 5 } },
        .{ "m", .{ 14, 18, 1, 5 } },
        .{ "n", .{ 17, 18, 1, 5 } },
        .{ "o", .{ 20, 18, 1, 5 } },
        .{ "p", .{ 23, 18, 1, 5 } },
        .{ "q", .{ 26, 18, 1, 5 } },
        .{ "r", .{ 29, 18, 1, 5 } },
        .{ "s", .{ 32, 18, 1, 5 } },
        .{ "t", .{ 35, 18, 1, 5 } },
        .{ "u", .{ 38, 18, 1, 5 } },
        .{ "v", .{ 41, 18, 1, 5 } },
        .{ "w", .{ 44, 18, 1, 5 } },
        .{ "x", .{ 47, 18, 1, 5 } },
        .{ "y", .{ 50, 18, 1, 5 } },
        .{ "z", .{ 53, 18, 1, 5 } },
        .{ "aa", .{ 56, 18, 1, 5 } },
        .{ "ab", .{ 59, 18, 1, 5 } },
        .{ "ac", .{ 62, 18, 1, 5 } },
        .{ "ad", .{ 65, 18, 1, 5 } },
        .{ "ae", .{ 68, 18, 1, 5 } },
        .{ "af", .{ 71, 18, 1, 5 } },
        .{ "ag", .{ 74, 18, 1, 5 } },
        .{ "ah", .{ 77, 18, 1, 5 } },
        .{ "ai", .{ 80, 18, 1, 5 } },
        .{ "aj", .{ 83, 18, 1, 5 } },
        .{ "ak", .{ 86, 18, 1, 5 } },
        .{ "al", .{ 89, 18, 1, 5 } },
        .{ "am", .{ 92, 18, 1, 5 } },
        .{ "an", .{ 95, 18, 1, 5 } },
        .{ "ao", .{ 98, 18, 1, 5 } },
        .{ "ap", .{ 101, 18, 1, 5 } },
        .{ "aq", .{ 104, 18, 1, 5 } },
        .{ "ar", .{ 107, 18, 1, 5 } },
        .{ "as", .{ 110, 18, 1, 5 } },
        .{ "at", .{ 113, 18, 1, 5 } },
        .{ "au", .{ 116, 18, 1, 5 } },
        .{ "av", .{ 119, 18, 1, 5 } },
        .{ "aw", .{ 122, 18, 1, 5 } },
        .{ "ax", .{ 125, 18, 1, 5 } },
        .{ "ay", .{ 128, 18, 1, 5 } },
        .{ "az", .{ 131, 18, 1, 5 } },
        .{ "ba", .{ 134, 18, 1, 5 } },
        .{ "bb", .{ 137, 18, 1, 5 } },
        .{ "bc", .{ 140, 18, 1, 5 } },
        .{ "bd", .{ 143, 18, 1, 5 } },
        .{ "be", .{ 146, 18, 1, 5 } },
        .{ "bf", .{ 149, 18, 1, 5 } },
        .{ "bg", .{ 152, 18, 1, 5 } },
        .{ "bh", .{ 155, 18, 1, 5 } },
        .{ "bi", .{ 158, 18, 1, 5 } },
        .{ "bj", .{ 161, 18, 1, 5 } },
        .{ "bk", .{ 164, 18, 1, 5 } },
        .{ "bl", .{ 167, 18, 1, 5 } },
        .{ "bm", .{ 170, 18, 1, 5 } },
        .{ "bn", .{ 173, 18, 1, 5 } },
        .{ "bo", .{ 176, 18, 1, 5 } },
        .{ "bp", .{ 179, 18, 1, 5 } },
        .{ "bq", .{ 182, 18, 1, 5 } },
        .{ "br", .{ 185, 18, 1, 5 } },
        .{ "bs", .{ 188, 18, 1, 5 } },
        .{ "bt", .{ 191, 18, 1, 5 } },
        .{ "bu", .{ 194, 18, 1, 5 } },
        .{ "bv", .{ 197, 18, 1, 5 } },
        .{ "bw", .{ 200, 18, 1, 5 } },
        .{ "bx", .{ 203, 18, 1, 5 } },
        .{ "by", .{ 206, 18, 1, 5 } },
        .{ "bz", .{ 209, 18, 1, 5 } },
        .{ "ca", .{ 212, 18, 1, 5 } },
        .{ "cb", .{ 215, 18, 1, 5 } },
        .{ "cc", .{ 218, 18, 1, 5 } },
        .{ "cd", .{ 221, 18, 1, 5 } },
        .{ "ce", .{ 224, 18, 1, 5 } },
        .{ "cf", .{ 227, 18, 1, 5 } },
        .{ "cg", .{ 230, 18, 1, 5 } },
        .{ "ch", .{ 233, 18, 1, 5 } },
        .{ "ci", .{ 236, 18, 1, 5 } },
        .{ "cj", .{ 239, 18, 1, 5 } },
        .{ "ck", .{ 0, 25, 46, 16 } },
        .{ "cl", .{ 0, 25, 46, 16 } },
        .{ "cm", .{ 2, 27, 10, 12 } },
        .{ "cn", .{ 14, 27, 30, 5 } },
        .{ "co", .{ 14, 34, 30, 5 } },
    });
}

test "the width of a cell is its widest unless the content needs more" {
    try expectBoxes(
        \\<table id="a"  style="border-spacing:2px;font-size:0;"><tr><td id="b"  style="padding:0;width:70px"><b style="display:inline-block;width:60px;height:5px;vertical-align:top"></b><b style="display:inline-block;width:30px;height:5px;vertical-align:top"></b></td><td id="c"  style="padding:0;height:5px;"><div style="width:10px"></div></td></tr></table>
        \\<table id="d"  style="border-spacing:2px;font-size:0;"><tr><td id="e"  style="padding:0;width:20px"><b style="display:inline-block;width:60px;height:5px;vertical-align:top"></b><b style="display:inline-block;width:30px;height:5px;vertical-align:top"></b></td><td id="f"  style="padding:0;height:5px;"><div style="width:10px"></div></td></tr></table>
        \\<table id="g"  style="border-spacing:2px;font-size:0;"><tr><td id="h"  style="padding:0;width:120px"><b style="display:inline-block;width:60px;height:5px;vertical-align:top"></b><b style="display:inline-block;width:30px;height:5px;vertical-align:top"></b></td><td id="i"  style="padding:0;height:5px;"><div style="width:10px"></div></td></tr></table>
        \\<table id="j"  style="border-spacing:2px;font-size:0;width:80px"><tr><td id="k"  style="padding:0;"><b style="display:inline-block;width:60px;height:5px;vertical-align:top"></b><b style="display:inline-block;width:30px;height:5px;vertical-align:top"></b></td><td id="l"  style="padding:0;height:5px;"><div style="width:10px"></div></td></tr></table>
        \\<table id="m"  style="border-spacing:2px;font-size:0;width:300px"><tr><td id="n"  style="padding:0;width:20px"><b style="display:inline-block;width:60px;height:5px;vertical-align:top"></b><b style="display:inline-block;width:30px;height:5px;vertical-align:top"></b></td><td id="o"  style="padding:0;height:5px;width:30px"><div style="width:0px"></div></td></tr></table>
        \\<table id="p"  style="border-spacing:2px;font-size:0;width:300px"><tr><td id="q"  style="padding:0;height:5px;width:20px"><div style="width:0px"></div></td><td id="r"  style="padding:0;height:5px;width:30px"><div style="width:0px"></div></td></tr></table>
        \\<table id="s"  style="border-spacing:2px;font-size:0;width:300px"><tr><td id="t"  style="padding:0;height:5px;width:20px"><div style="width:0px"></div></td><td id="u"  style="padding:0;height:5px;width:30px"><div style="width:0px"></div></td><td id="v"  style="padding:0;height:5px;"><div style="width:10px"></div></td></tr></table>
        \\<table id="w"  style="border-spacing:2px;font-size:0;width:300px"><tr><td id="x"  style="padding:0;height:5px;width:20px"><div style="width:0px"></div></td><td id="y"  style="padding:0;height:5px;width:30px"><div style="width:0px"></div></td><td id="z"  style="padding:0;height:5px;"><div style="width:0px"></div></td></tr></table>
        \\<table id="aa"  style="border-spacing:2px;font-size:0;width:300px"><tr><td id="ab"  style="padding:0;height:5px;"><div style="width:0px"></div></td><td id="ac"  style="padding:0;height:5px;"><div style="width:0px"></div></td></tr></table>
    , &.{
        .{ "a", .{ 0, 0, 86, 14 } },
        .{ "b", .{ 2, 2, 70, 10 } },
        .{ "c", .{ 74, 2, 10, 10 } },
        .{ "d", .{ 0, 14, 76, 14 } },
        .{ "e", .{ 2, 16, 60, 10 } },
        .{ "f", .{ 64, 16, 10, 10 } },
        .{ "g", .{ 0, 28, 136, 9 } },
        .{ "h", .{ 2, 30, 120, 5 } },
        .{ "i", .{ 124, 30, 10, 5 } },
        .{ "j", .{ 0, 37, 80, 14 } },
        .{ "k", .{ 2, 39, 64, 10 } },
        .{ "l", .{ 68, 39, 10, 10 } },
        .{ "m", .{ 0, 51, 300, 9 } },
        .{ "n", .{ 2, 53, 196, 5 } },
        .{ "o", .{ 200, 53, 98, 5 } },
        .{ "p", .{ 0, 60, 300, 9 } },
        .{ "q", .{ 2, 62, 117.59375, 5 } },
        .{ "r", .{ 121.59375, 62, 176.40625, 5 } },
        .{ "s", .{ 0, 69, 300, 9 } },
        .{ "t", .{ 2, 71, 20, 5 } },
        .{ "u", .{ 24, 71, 30, 5 } },
        .{ "v", .{ 56, 71, 242, 5 } },
        .{ "w", .{ 0, 78, 300, 9 } },
        .{ "x", .{ 2, 80, 20, 5 } },
        .{ "y", .{ 24, 80, 30, 5 } },
        .{ "z", .{ 56, 80, 242, 5 } },
        .{ "aa", .{ 0, 87, 300, 9 } },
        .{ "ab", .{ 2, 89, 147, 5 } },
        .{ "ac", .{ 151, 89, 147, 5 } },
    });
}

test "a cell over several columns widens them by what they have" {
    try expectBoxes(
        \\<table id="a"  style="border-spacing:2px;font-size:0;"><tr><td id="b"  style="padding:0;"><b style="display:inline-block;width:60px;height:5px;vertical-align:top"></b><b style="display:inline-block;width:30px;height:5px;vertical-align:top"></b></td><td id="c"  style="padding:0;height:5px;"><div style="width:10px"></div></td></tr><tr><td id="d" colspan=2 style="padding:0;"><b style="display:inline-block;width:60px;height:5px;vertical-align:top"></b><b style="display:inline-block;width:30px;height:5px;vertical-align:top"></b></td></tr></table>
        \\<table id="e"  style="border-spacing:2px;font-size:0;"><tr><td id="f"  style="padding:0;"><b style="display:inline-block;width:60px;height:5px;vertical-align:top"></b><b style="display:inline-block;width:30px;height:5px;vertical-align:top"></b></td><td id="g"  style="padding:0;height:5px;"><div style="width:10px"></div></td></tr><tr><td id="h" colspan=2 style="padding:0;height:5px;width:200px"><div style="width:0px"></div></td></tr></table>
        \\<table id="i"  style="border-spacing:2px;font-size:0;"><tr><td id="j"  style="padding:0;"><b style="display:inline-block;width:60px;height:5px;vertical-align:top"></b><b style="display:inline-block;width:30px;height:5px;vertical-align:top"></b></td><td id="k"  style="padding:0;height:5px;"><div style="width:10px"></div></td></tr><tr><td id="l" colspan=2 style="padding:0;height:5px;"><div style="width:85px"></div></td></tr></table>
        \\<table id="m"  style="border-spacing:2px;font-size:0;"><tr><td id="n"  style="padding:0;height:5px;width:20px"><div style="width:0px"></div></td><td id="o"  style="padding:0;height:5px;"><div style="width:10px"></div></td></tr><tr><td id="p" colspan=2 style="padding:0;height:5px;"><div style="width:100px"></div></td></tr></table>
        \\<table id="q"  style="border-spacing:2px;font-size:0;"><tr><td id="r"  style="padding:0;height:5px;width:20px"><div style="width:0px"></div></td><td id="s"  style="padding:0;height:5px;width:30px"><div style="width:0px"></div></td></tr><tr><td id="t" colspan=2 style="padding:0;height:5px;"><div style="width:100px"></div></td></tr></table>
        \\<table id="u"  style="border-spacing:2px;font-size:0;"><tr><td id="v"  style="padding:0;height:5px;"><div style="width:0px"></div></td><td id="w"  style="padding:0;height:5px;"><div style="width:0px"></div></td></tr><tr><td id="x" colspan=2 style="padding:0;height:5px;"><div style="width:100px"></div></td></tr></table>
        \\<table id="y"  style="border-spacing:2px;font-size:0;"><tr><td id="z"  style="padding:0;height:5px;"><div style="width:0px"></div></td><td id="aa"  style="padding:0;height:5px;"><div style="width:0px"></div></td><td id="ab"  style="padding:0;height:5px;"><div style="width:0px"></div></td></tr><tr><td id="ac" colspan=2 style="padding:0;height:5px;"><div style="width:50px"></div></td><td id="ad"  style="padding:0;height:5px;"><div style="width:0px"></div></td></tr><tr><td id="ae"  style="padding:0;height:5px;"><div style="width:0px"></div></td><td id="af" colspan=2 style="padding:0;height:5px;"><div style="width:80px"></div></td></tr></table>
        \\<table id="ag"  style="border-spacing:2px;font-size:0;"><tr><td id="ah"  style="padding:0;height:5px;"><div style="width:9px"></div></td><td id="ai" colspan=3 style="padding:0;height:5px;"><div style="width:50px"></div></td></tr><tr><td id="aj" colspan=2 style="padding:0;height:5px;"><div style="width:20px"></div></td><td id="ak"  style="padding:0;height:5px;"><div style="width:0px"></div></td><td id="al"  style="padding:0;height:5px;"><div style="width:7px"></div></td></tr></table>
    , &.{
        .{ "a", .{ 0, 0, 106, 16 } },
        .{ "b", .{ 2, 2, 90, 5 } },
        .{ "c", .{ 94, 2, 10, 5 } },
        .{ "d", .{ 2, 9, 102, 5 } },
        .{ "e", .{ 0, 16, 204, 16 } },
        .{ "f", .{ 2, 18, 178.1875, 5 } },
        .{ "g", .{ 182.1875, 18, 19.8125, 5 } },
        .{ "h", .{ 2, 25, 200, 5 } },
        .{ "i", .{ 0, 32, 106, 16 } },
        .{ "j", .{ 2, 34, 90, 5 } },
        .{ "k", .{ 94, 34, 10, 5 } },
        .{ "l", .{ 2, 41, 102, 5 } },
        .{ "m", .{ 0, 48, 104, 16 } },
        .{ "n", .{ 2, 50, 20, 5 } },
        .{ "o", .{ 24, 50, 78, 5 } },
        .{ "p", .{ 2, 57, 100, 5 } },
        .{ "q", .{ 0, 64, 104, 16 } },
        .{ "r", .{ 2, 66, 39.1875, 5 } },
        .{ "s", .{ 43.1875, 66, 58.8125, 5 } },
        .{ "t", .{ 2, 73, 100, 5 } },
        .{ "u", .{ 0, 80, 104, 16 } },
        .{ "v", .{ 2, 82, 49, 5 } },
        .{ "w", .{ 53, 82, 49, 5 } },
        .{ "x", .{ 2, 89, 100, 5 } },
        .{ "y", .{ 0, 96, 110, 23 } },
        .{ "z", .{ 2, 98, 24, 5 } },
        .{ "aa", .{ 28, 98, 78, 5 } },
        .{ "ab", .{ 108, 98, 0, 5 } },
        .{ "ac", .{ 2, 105, 104, 5 } },
        .{ "ad", .{ 108, 105, 0, 5 } },
        .{ "ae", .{ 2, 112, 24, 5 } },
        .{ "af", .{ 28, 112, 80, 5 } },
        .{ "ag", .{ 0, 119, 74, 16 } },
        .{ "ah", .{ 2, 121, 18, 5 } },
        .{ "ai", .{ 22, 121, 50, 5 } },
        .{ "aj", .{ 2, 128, 20, 5 } },
        .{ "ak", .{ 24, 128, 0, 5 } },
        .{ "al", .{ 26, 128, 46, 5 } },
    });
}

test "rows and groups" {
    try expectBoxes(
        \\<table id="a" style="border-spacing:2px;font-size:0"><tbody id="b"><tr id="c"><td id="d" rowspan=5 style="padding:0;height:5px;"><div style="width:10px"></div></td><td id="e"  style="padding:0;height:5px;"><div style="width:5px"></div></td></tr></tbody><tbody id="f"><tr id="g"><td id="h"  style="padding:0;height:5px;"><div style="width:5px"></div></td></tr><tr id="i"></tr></tbody></table>
        \\<table id="j" style="border-spacing:2px;font-size:0"><caption id="k" style="height:5px"><div style="width:90px"></div></caption><tr><td id="l"  style="padding:0;height:5px;"><div style="width:5px"></div></td></tr></table>
        \\<div id="m" style="float:left;clear:left"><table id="n" style="border-spacing:2px;font-size:0"><caption id="o" style="height:5px"><div style="width:90px"></div></caption><tr><td id="p"  style="padding:0;height:5px;"><div style="width:5px"></div></td></tr></table></div>
    , &.{
        .{ "a", .{ 0, 0, 21, 18 } },
        .{ "b", .{ 2, 2, 17, 5 } },
        .{ "c", .{ 2, 2, 17, 5 } },
        .{ "d", .{ 2, 2, 10, 5 } },
        .{ "e", .{ 14, 2, 5, 5 } },
        .{ "f", .{ 2, 9, 17, 7 } },
        .{ "g", .{ 2, 9, 17, 5 } },
        .{ "h", .{ 2, 9, 10, 5 } },
        .{ "i", .{ 2, 16, 17, 0 } },
        .{ "j", .{ 0, 18, 90, 14 } },
        .{ "k", .{ 0, 18, 90, 5 } },
        .{ "l", .{ 2, 25, 86, 5 } },
        .{ "m", .{ 0, 32, 90, 14 } },
        .{ "n", .{ 0, 32, 90, 14 } },
        .{ "o", .{ 0, 32, 90, 5 } },
        .{ "p", .{ 2, 39, 86, 5 } },
    });
}

test "a table has the boxes that its parts need" {
    const box = "<div style='width:20px;height:5px'></div>";
    try expectBoxes("<style>.t{display:table}.r{display:table-row}.c{display:table-cell}.g{display:table-row-group}</style>" ++
        // Cells beside each other share a row, and what is no cell shares a cell.
        "<div><div class=c id=a>" ++ box ++ "</div> <div class=c id=b>" ++ box ++ "</div></div>" ++
        "<div class=t><div class=g>" ++ box ++ "<div id=c>" ++ box ++ "</div></div><div class=c id=d>" ++ box ++ "</div><div class=c id=e>" ++ box ++ "</div></div>" ++
        // Text between two rows ends a table, and starts another one after it.
        "<div style='line-height:10px'><div class=r><div class=c id=f>" ++ box ++ "</div></div>x<div class=r><div class=c id=g>" ++ box ++ "</div></div></div>" ++
        // The table is a part of the line that it is in.
        "<div style='font-size:0;line-height:0'><span><b style='display:inline-block;width:10px;height:5px'></b><b class=c id=h>" ++ box ++ "</b> <b class=c id=i>" ++ box ++ "</b><b id=j style='display:inline-block;width:10px;height:5px'></b></span></div>", &.{
        .{ "a", .{ 0, 0, 20, 5 } },   .{ "b", .{ 20, 0, 20, 5 } },
        .{ "c", .{ 0, 10, 20, 5 } },  .{ "d", .{ 0, 15, 20, 5 } },
        .{ "e", .{ 20, 15, 20, 5 } }, .{ "f", .{ 0, 20, 20, 5 } },
        .{ "g", .{ 0, 35, 20, 5 } },  .{ "h", .{ 10, 40, 20, 5 } },
        .{ "i", .{ 30, 40, 20, 5 } }, .{ "j", .{ 50, 40, 10, 5 } },
    });
}

test "attributes of a table and its cells" {
    try expectBoxes(
        \\<table id="a" cellpadding="3" cellspacing="0" width="100" align="right"><tr><td id="b" width="25%" height="20"><div style="width:10px;height:5px"></div></td><td id="c"></td></tr></table>
    , &.{ .{ "a", .{ 220, 0, 100, 26 } }, .{ "b", .{ 220, 0, 25, 26 } }, .{ "c", .{ 245, 0, 75, 26 } } });
}

test "a fixed table adds the padding of a cell to its share" {
    try expectBoxes(
        \\<table style="border-spacing:0;table-layout:fixed;width:100px"><tr><td id="a" style="padding:0 10px;width:50%"></td><td id="b" style="padding:0"></td></tr></table>
    , &.{ .{ "a", .{ 0, 0, 70, 0 } }, .{ "b", .{ 70, 0, 30, 0 } } });
}

test "columns give the cells their width, and lie behind them" {
    const box = "<div style='width:10px;height:5px'></div>";
    try expectBoxes("<style>td{padding:0}table{border-spacing:2px}</style>" ++
        "<table id=a><colgroup id=b width=30><col id=c><col id=d span=2 width=20></colgroup><col id=e><tr><td id=f>" ++ box ++ "<td id=g>" ++ box ++ "<td>" ++ box ++ "<td id=h>" ++ box ++ "</table>" ++
        "<table id=i style='table-layout:fixed;width:108px'><col id=j width=40><tr><td width=10>" ++ box ++ "<td id=k>" ++ box ++ "</table>", &.{
        .{ "a", .{ 0, 0, 90, 9 } },   .{ "b", .{ 2, 2, 74, 5 } },
        .{ "c", .{ 2, 2, 30, 5 } },   .{ "d", .{ 34, 2, 42, 5 } },
        .{ "e", .{ 78, 2, 10, 5 } },  .{ "f", .{ 2, 2, 30, 5 } },
        .{ "g", .{ 34, 2, 20, 5 } },  .{ "h", .{ 78, 2, 10, 5 } },
        .{ "i", .{ 0, 9, 108, 9 } },  .{ "j", .{ 2, 11, 40, 5 } },
        .{ "k", .{ 44, 11, 62, 5 } },
    });
}

test "captions are outside of the border of a table" {
    try expectBoxes("<style>td{padding:0}caption{height:6px}</style>" ++
        "<table id=a cellspacing=0 style='border:3px solid;padding:4px;height:40px'><caption id=b></caption><caption id=c style='caption-side:bottom'></caption><tr id=d><td id=e><div style='width:20px;height:5px'></div></table>", &.{
        .{ "a", .{ 0, 0, 34, 52 } },  .{ "b", .{ 0, 0, 34, 6 } },   .{ "c", .{ 0, 46, 34, 6 } },
        .{ "d", .{ 7, 13, 20, 26 } }, .{ "e", .{ 7, 13, 20, 26 } },
    });
}

test "the rows share the height of their table" {
    const box = "<div style='width:10px;height:5px'></div>";
    try expectBoxes("<style>td{padding:0;vertical-align:top}table{border-spacing:0;height:100px}</style>" ++
        // Rows that say nothing get all of the rest, by the height that they have.
        "<table><thead><tr id=a><td>" ++ box ++ "<tbody><tr id=b style='height:20px'><td>" ++ box ++ "<tr id=c><td>" ++ box ++ "<tr id=d><td>" ++ box ++ box ++ "</table>" ++
        "<table><tr id=e style='height:30%'><td>" ++ box ++ "<tr id=f><td>" ++ box ++ "</table>" ++
        "<table><tr id=g style='height:10px'><td>" ++ box ++ "<tr id=h style='height:30px'><td>" ++ box ++ "</table>" ++
        // It is only a least height.
        "<table id=i style='height:3px'><tr><td>" ++ box ++ "</table>", &.{
        .{ "a", .{ 0, 0, 10, 5 } },    .{ "b", .{ 0, 5, 10, 20 } },
        .{ "c", .{ 0, 25, 10, 25 } },  .{ "d", .{ 0, 50, 10, 50 } },
        .{ "e", .{ 0, 100, 10, 30 } }, .{ "f", .{ 0, 130, 10, 70 } },
        .{ "g", .{ 0, 200, 10, 25 } }, .{ "h", .{ 0, 225, 10, 75 } },
        .{ "i", .{ 0, 300, 10, 5 } },
    });
}

test "cells of a row share a baseline" {
    const line = "<b style='display:inline-block;width:10px;vertical-align:baseline;height:";
    try expectBoxes("<style>td{padding:0;vertical-align:baseline;line-height:0;font-size:0}</style>" ++
        "<table cellspacing=0><tr id=a><td>" ++ line ++ "30px'></b><td>" ++ line ++ "10px' id=b></b><div style='height:15px'></div><td><div id=c style='height:4px'></div></table>", &.{
        .{ "a", .{ 0, 0, 20, 45 } }, .{ "b", .{ 10, 20, 10, 10 } }, .{ "c", .{ 20, 26, 0, 4 } },
    });
}

test "the height of a cell of its own is not above a shared baseline" {
    const css = "<style>td{padding:0;vertical-align:baseline;line-height:0;font-size:0;width:10px}</style><table cellspacing=0><tr>";
    const line = "<td><b id=b style='display:inline-block;width:10px;height:10px'></b></table>";
    try expectBoxes(css ++ "<td id=a style='height:30px'>" ++ line, &.{ .{ "a", .{ 0, 0, 10, 30 } }, .{ "b", .{ 10, 0, 10, 10 } } });
    try expectBoxes(css ++ "<td id=a style='height:30px'><div id=c style='height:5px'></div>" ++ line, &.{ .{ "a", .{ 0, 0, 10, 30 } }, .{ "b", .{ 10, 0, 10, 10 } }, .{ "c", .{ 0, 5, 10, 5 } } });
    try expectBoxes(css ++ "<td id=a style='padding:20px 0 7px'>" ++ line, &.{ .{ "a", .{ 0, 0, 10, 27 } }, .{ "b", .{ 10, 0, 10, 10 } } });
    try expectBoxes(css ++ "<td id=a style='padding:20px 0 7px;height:30px'><div style='height:5px'></div>" ++ line, &.{ .{ "a", .{ 0, 0, 10, 57 } }, .{ "b", .{ 10, 15, 10, 10 } } });
}

test "text in a cell with its content in the middle lies on the baseline of its line" {
    var page = try render.renderPage(testing.allocator, "<table><tr><td>a<span style='font-size:2em'>b</span></table>", .{ .viewport_width = 120, .viewport_height = 120 });
    defer page.deinit();
    const runs = page.page.tree.line_runs.items;
    try testing.expectEqual(2, runs.len);
    try testing.expectEqual(runs[1].baseline, runs[0].baseline);
}

test "the rows that a cell reaches over share what it needs" {
    const css = "<style>td{padding:0;vertical-align:top;width:10px}</style><table cellspacing=0><tr id=a><td rowspan=2 style='height:90px'>";
    try expectBoxes(css ++ "<td style='height:30px'><tr id=b><td style='height:40px'></table>", &.{ .{ "a", .{ 0, 0, 20, 38.5625 } }, .{ "b", .{ 0, 38.5625, 20, 51.4375 } } });
    try expectBoxes(css ++ "<td style='height:10px'><tr id=b><td><div style='height:20px'></div></table>", &.{ .{ "a", .{ 0, 0, 20, 10 } }, .{ "b", .{ 0, 10, 20, 80 } } });
    try expectBoxes(css ++ "<td><tr id=b><td></table>", &.{ .{ "a", .{ 0, 0, 20, 0 } }, .{ "b", .{ 0, 0, 20, 90 } } });
}

test "a table in a flex box starts from the height of its content, and its ratio makes it higher" {
    try expectBoxes("<style>.f{display:flex;flex-direction:column;width:100px}.t{display:table;width:100px}</style>" ++
        "<div class=f><div id=a class=t style='height:500px;flex:0 0 100px'></div></div>" ++
        "<div class=f style='height:200px'><div id=b class=t style='min-height:80px;flex:1 0 auto'><div style='height:1px'></div></div><div style='flex:1 0 1px'></div></div>" ++
        "<div id=c class=t style='aspect-ratio:2'></div>", &.{
        .{ "a", .{ 0, 0, 100, 100 } }, .{ "b", .{ 0, 100, 100, 100 } }, .{ "c", .{ 0, 300, 100, 50 } },
    });
}

test "rows and columns that collapse are gone, and change no other" {
    const box = "<div style='width:10px;height:5px'></div>";
    try expectBoxes("<style>td{padding:0}table{border-spacing:2px}</style>" ++
        "<table id=a><col><col style='visibility:collapse'><col><tr><td>" ++ box ++ "<td>" ++ box ++ box ++ "<td id=b>" ++ box ++ "<tr id=c style='visibility:collapse'><td colspan=3><div style='width:60px;height:20px'></div><tr id=d><td id=e colspan=2><td></table>", &.{
        .{ "a", .{ 0, 0, 43.34375, 16 } }, .{ "b", .{ 22.65625, 2, 18.6875, 10 } }, .{ "c", .{ 2, 12, 39.34375, 0 } },
        .{ "d", .{ 2, 14, 39.34375, 0 } }, .{ "e", .{ 2, 14, 18.65625, 0 } },
    });
}

const Spot = struct { u32, u32, u24 };

fn expectColors(comptime html: []const u8, spots: []const Spot) !void {
    var page = try render.renderPage(testing.allocator, "<!doctype html><style>body{margin:0}td{padding:0;width:20px;height:20px}</style>" ++ html, .{ .viewport_width = 120, .viewport_height = 120 });
    defer page.deinit();
    var failed = false;
    for (spots) |spot| {
        const x, const y, const expected = spot;
        const p = page.framebuffer.getPixel(x, y);
        const found = @as(u24, p.r) << 16 | @as(u24, p.g) << 8 | p.b;
        if (found == expected) continue;
        std.debug.print("{d},{d}: expected {x:0>6}, found {x:0>6}\n", .{ x, y, expected, found });
        failed = true;
    }
    if (failed) return error.WrongColor;
}

test "backgrounds of columns, groups and rows show behind their cells only" {
    try expectColors("<table cellspacing=10 style='background:#111111'>" ++
        "<colgroup style='background:#222222'><col><col style='background:#333333'></colgroup><col style='background:#444444'>" ++
        "<tbody style='background:#555555'><tr><td style='background:#666666'><td><td></tbody><tr><td><td style='background:linear-gradient(#777777,#777777)'><td>" ++
        "</table>", &.{
        .{ 15, 15, 0x666666 }, .{ 45, 15, 0x555555 }, .{ 75, 15, 0x555555 }, .{ 35, 15, 0x111111 },
        .{ 15, 45, 0x222222 }, .{ 45, 45, 0x777777 }, .{ 75, 45, 0x444444 }, .{ 65, 45, 0x111111 },
    });
    // A cell keeps the row that it starts in.
    try expectColors("<table cellspacing=0><col style='background:#111111;visibility:hidden'><col style='background:#222222'>" ++
        "<tr style='background:linear-gradient(#333333,#333333)'><td><td rowspan=2><tr><td><tr><td><td></table>", &.{
        .{ 5, 5, 0x333333 }, .{ 25, 5, 0x333333 }, .{ 5, 25, 0x111111 }, .{ 25, 45, 0x222222 },
    });
}

test "a cell without content can be without border and background" {
    try expectColors("<table cellspacing=0 style='empty-cells:hide'><tr style='background:#111111'><td style='background:#222222;border:2px solid #333333'><td style='background:#222222'>&nbsp;</table>", &.{
        .{ 0, 0, 0x111111 }, .{ 10, 10, 0x111111 }, .{ 38, 1, 0x222222 },
    });
}

test "collapsed borders: the winner of each edge" {
    const table = "<table style='border-collapse:collapse;border:4px solid #111111'>";
    // The wider one wins, and half of it is in each cell.
    try expectColors(table ++ "<tr><td style='border-right:2px solid #222222'><td style='border-left:6px solid #333333'></table>", &.{
        .{ 1, 12, 0x111111 },  .{ 3, 12, 0x111111 },  .{ 4, 12, 0xffffff },  .{ 23, 12, 0xffffff },
        .{ 24, 12, 0x333333 }, .{ 29, 12, 0x333333 }, .{ 30, 12, 0xffffff }, .{ 51, 12, 0x111111 },
        // Where they meet, too.
        .{ 26, 1, 0x333333 },
    });
    // Of the same width: double, solid, dashed, and then the left one.
    try expectColors(table ++ "<tr><td style='border-right:4px solid #222222'><td style='border:4px double #333333'><td style='border-left:4px dashed #222222'></table>", &.{
        .{ 24, 12, 0x333333 }, .{ 25, 12, 0xffffff }, .{ 48, 12, 0x333333 }, .{ 49, 12, 0xffffff }, .{ 1, 12, 0x111111 },
    });
    try expectColors(table ++ "<tr><td style='border-right:4px solid #222222'><td style='border-left:4px solid #333333'></table>", &.{.{ 25, 12, 0x222222 }});
    try expectColors("<table style='border-collapse:collapse'><tr><td style='border:4px solid #111111'><td style='border:4px solid #222222'><tr><td style='border:4px solid #333333'><td style='border:4px solid #444444'></table>", &.{
        .{ 25, 1, 0x111111 }, .{ 30, 1, 0x222222 }, .{ 25, 25, 0x111111 }, .{ 1, 25, 0x111111 }, .{ 25, 40, 0x333333 }, .{ 49, 25, 0x222222 },
    });
    // A cell comes before its row, that before its group, and so on. `hidden` beats all.
    const colors = "<style>table{border-collapse:collapse}td{border:4px solid #111111}tr{border:4px solid #222222}tbody{border:4px solid #333333}col{border:4px solid #444444}table{border:4px solid #555555}</style>";
    try expectColors(colors ++ "<table><col><tbody><tr><td></table>", &.{.{ 1, 12, 0x111111 }});
    try expectColors(colors ++ "<table><col><tbody><tr><td style='border:0'></table>", &.{.{ 1, 12, 0x222222 }});
    try expectColors(colors ++ "<table><col><tbody><tr style='border:0'><td style='border:0'></table>", &.{.{ 1, 12, 0x333333 }});
    try expectColors(colors ++ "<table><col><tbody style='border:0'><tr style='border:0'><td style='border:0'></table>", &.{.{ 1, 12, 0x444444 }});
    try expectColors(colors ++ "<table><tbody style='border:0'><tr style='border:0'><td style='border:0'></table>", &.{.{ 1, 12, 0x555555 }});
    try expectColors(colors ++ "<table><tbody><tr><td style='border-style:hidden'></table>", &.{ .{ 1, 12, 0xffffff }, .{ 12, 1, 0xffffff } });
}

test "no border of a row or column goes through a cell" {
    try expectColors("<style>table{border-collapse:collapse}tr{border:2px solid #111111}col{border:2px solid #222222}td{height:18px;width:18px}</style>" ++
        "<table><col><col><tr><td rowspan=2 colspan=2><td><tr><td></table>", &.{
        .{ 11, 10, 0xffffff }, .{ 5, 21, 0xffffff }, .{ 21, 10, 0x222222 }, .{ 30, 21, 0x111111 },
    });
}

test "the widest collapsed borders fit into the table" {
    const box = "<div style='width:8px;height:6px'></div>";
    try expectBoxes("<style>td{padding:0}</style><table id=a style='border-collapse:collapse;padding:9px'><tr><td id=b style='border-left:20px solid'><div style='height:6px'></div><tr><td id=c style='border-right:10px solid'>" ++ box ++ "</table>", &.{
        .{ "a", .{ 0, 0, 28, 12 } }, .{ "b", .{ 10, 0, 13, 6 } }, .{ "c", .{ 10, 6, 13, 6 } },
    });
}

test "a page can not make the tables with collapsed borders too large" {
    var html: std.ArrayList(u8) = .empty;
    defer html.deinit(testing.allocator);
    try html.appendSlice(testing.allocator, "<style>table{border-collapse:collapse}td{border:1px solid}</style><table><col span=1000><col span=1000><col span=1000>");
    for (0..600) |_| try html.appendSlice(testing.allocator, "<tr><td rowspan=65534 colspan=1000><td rowspan=65534 colspan=1000>");
    var page = try render.buildPage(testing.allocator, html.items, .{});
    defer page.deinit();
}

test "the sides of a border meet in diagonals" {
    const Row = struct { u32, []const u24 };
    const cases = [_]struct { []const u8, []const Row }{
        .{ "border:10px solid transparent;border-top-color:red", &.{
            .{ 0, &.{ 0xff7f7f, 0xff0000 } }, .{ 1, &.{ 0xffffff, 0xff7f7f, 0xff0000 } }, .{ 10, &.{ 0xffffff, 0xffffff } },
        } },
        .{ "border:6px inset red;width:9px;height:9px", &.{
            .{ 0, &.{ 0xab0000, 0xab0000 } },
            .{ 5, &.{ 0xab0000, 0xab0000, 0xab0000, 0xab0000, 0xab0000, 0xab0000, 0xab0000 } },
            .{ 6, &.{ 0xab0000, 0xab0000, 0xab0000, 0xab0000, 0xab0000, 0xab0000, 0xffffff } },
        } },
        .{ "border:4px double;width:9px;height:9px", &.{
            .{ 0, &.{ 0, 0, 0, 0, 0 } },               .{ 1, &.{ 0, 0xffffff, 0xffffff, 0xffffff } },
            .{ 3, &.{ 0, 0xffffff, 0xffffff, 0, 0 } }, .{ 4, &.{ 0, 0xffffff, 0xffffff, 0, 0xffffff } },
        } },
        .{ "border-left:5px groove red;height:9px", &.{.{ 2, &.{ 0xab0000, 0xab0000, 0xab0000, 0xff0000, 0xff0000, 0xffffff } }} },
        .{ "border-left:2px outset #101010;border-right:2px outset #808080;width:0;height:9px", &.{.{ 2, &.{ 0xb8b8b8, 0xb8b8b8, 0x2c2c2c, 0x2c2c2c } }} },
    };
    for (cases) |case| {
        const html = try std.mem.concat(testing.allocator, u8, &.{ "<!doctype html><style>body{margin:0}div{width:0;height:0;", case[0], "}</style><div></div>" });
        defer testing.allocator.free(html);
        var page = try render.renderPage(testing.allocator, html, .{ .viewport_width = 40, .viewport_height = 40 });
        defer page.deinit();
        for (case[1]) |row| for (row[1], 0..) |expected, x| {
            const p = page.framebuffer.getPixel(@intCast(x), row[0]);
            inline for (.{ p.r, p.g, p.b }, .{ 16, 8, 0 }) |found, shift| {
                errdefer std.debug.print("{s}: {d},{d} is {any}\n", .{ case[0], x, row[0], p });
                try testing.expectApproxEqAbs(@as(f32, @floatFromInt(expected >> shift & 0xff)), @as(f32, @floatFromInt(found)), 1);
            }
        };
    }
}

test "an empty row keeps the table height and rowspan zero ends at its row group" {
    try expectBoxes(
        \\<style>table{border-spacing:0}td{padding:0;width:20px;height:10px}</style>
        \\<table height=100 id=empty><tr></tr></table>
        \\<table><tbody><tr><td id=span rowspan=0></td><td></td></tr><tr><td id=beside></td></tr></tbody><tbody><tr><td id=next></td></tr></tbody></table>
    , &.{
        .{ "empty", .{ 0, 0, 0, 100 } },
        .{ "span", .{ 0, 100, 20, 20 } },
        .{ "beside", .{ 20, 110, 20, 10 } },
        .{ "next", .{ 0, 120, 20, 10 } },
    });
}
