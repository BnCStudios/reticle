//! Absolutely positioned boxes in flex and grid containers, and alignment between insets.

const expectBoxes = @import("flex_grid_tests.zig").expectBoxes;

test "an absolute child of a flex container stands where a lone item would" {
    try expectBoxes(
        \\<div id="a" style="display:flex;position:relative;width:100px;height:40px;justify-content:center;align-items:center;padding:3px 5px"><div id="a0" style="position:absolute;width:10px;height:6px;"></div><div id="a1" style="position:absolute;width:10px;height:6px;align-self:flex-end"></div><div id="a2" style="position:absolute;width:10px;height:6px;align-self:flex-start;margin:2px"></div><div id="a3" style="position:absolute;width:10px;height:6px;align-self:stretch"></div><div id="a4" style="position:absolute;width:10px;height:6px;left:1px"></div><div id="a5" style="position:absolute;width:10px;height:6px;bottom:1px"></div></div>
        \\<div id="b" style="display:flex;position:relative;width:100px;height:40px;flex-direction:column;justify-content:flex-end;align-items:center"><div id="b0" style="position:absolute;width:10px;height:6px;"></div><div id="b1" style="position:absolute;width:10px;height:6px;align-self:end"></div><div id="b2" style="position:absolute;width:10px;height:6px;align-self:baseline"></div></div>
        \\<div id="c" style="display:flex;position:relative;width:100px;height:40px;flex-direction:row-reverse;flex-wrap:wrap-reverse"><div id="c0" style="position:absolute;width:10px;height:6px;"></div><div id="c1" style="position:absolute;width:10px;height:6px;justify-self:end"></div><div id="c2" style="position:absolute;width:10px;height:6px;align-self:start"></div><div id="c3" style="position:absolute;width:10px;height:6px;align-self:center"></div></div>
        \\<div id="d" style="display:flex;position:relative;width:100px;height:40px;flex-direction:column-reverse;flex-wrap:wrap-reverse"><div id="d0" style="position:absolute;width:10px;height:6px;"></div><div id="d1" style="position:absolute;width:10px;height:6px;align-self:flex-end"></div><div id="d2" style="position:absolute;width:10px;height:6px;align-self:end"></div></div>
        \\<div id="e" style="display:flex;position:relative;width:100px;height:40px;justify-content:space-around;align-items:flex-end"><div id="e0" style="position:absolute;width:10px;height:6px;"></div><div id="e1" style="position:absolute;width:10px;height:6px;margin-left:auto"></div><div id="e2" style="position:absolute;width:10px;height:6px;margin:auto"></div></div>
        \\<div id="f" style="display:flex;position:relative;width:100px;height:40px;justify-content:space-between"><div id="f0" style="position:absolute;width:10px;height:6px;"></div><div id="f1" style="position:absolute;width:10px;height:6px;right:0"></div><div id="fx" style="position:absolute;height:4px"><div style="width:7px"></div></div></div>
    , &.{
        .{ "a", .{ 0, 0, 110, 46 } },
        .{ "a0", .{ 50, 20, 10, 6 } },
        .{ "a1", .{ 50, 37, 10, 6 } },
        .{ "a2", .{ 50, 5, 10, 6 } },
        .{ "a3", .{ 50, 3, 10, 6 } },
        .{ "a4", .{ 1, 20, 10, 6 } },
        .{ "a5", .{ 50, 39, 10, 6 } },
        .{ "b", .{ 0, 46, 100, 40 } },
        .{ "b0", .{ 45, 80, 10, 6 } },
        .{ "b1", .{ 90, 80, 10, 6 } },
        .{ "b2", .{ 0, 80, 10, 6 } },
        .{ "c", .{ 0, 86, 100, 40 } },
        .{ "c0", .{ 90, 120, 10, 6 } },
        .{ "c1", .{ 90, 120, 10, 6 } },
        .{ "c2", .{ 90, 86, 10, 6 } },
        .{ "c3", .{ 90, 103, 10, 6 } },
        .{ "d", .{ 0, 126, 100, 40 } },
        .{ "d0", .{ 90, 160, 10, 6 } },
        .{ "d1", .{ 0, 160, 10, 6 } },
        .{ "d2", .{ 90, 160, 10, 6 } },
        .{ "e", .{ 0, 166, 100, 40 } },
        .{ "e0", .{ 45, 200, 10, 6 } },
        .{ "e1", .{ 45, 200, 10, 6 } },
        .{ "e2", .{ 45, 200, 10, 6 } },
        .{ "f", .{ 0, 206, 100, 40 } },
        .{ "f0", .{ 0, 206, 10, 6 } },
        .{ "f1", .{ 90, 206, 10, 6 } },
        .{ "fx", .{ 0, 206, 7, 4 } },
    });
}

test "a box out of flow starts in its line if it would be in one otherwise" {
    try expectBoxes(
        \\<div style="width:200px;font-size:0"><div style="display:inline-block;width:30px;height:20px"></div><span id="a" style="position:absolute;width:5px;height:5px"></span><div id="b" style="position:absolute;width:5px;height:5px"></div><div id="c" style="display:inline-grid;position:absolute;width:5px;height:5px"></div></div>
    , &.{
        .{ "a", .{ 30, 0, 5, 5 } },
        .{ "b", .{ 0, 20, 5, 5 } },
        .{ "c", .{ 30, 0, 5, 5 } },
    });
}

test "an absolute child stays in sight where its alignment is safe" {
    try expectBoxes(
        \\<div id="a" style="display:flex;position:relative;width:100px;height:40px;justify-content:safe center;align-items:safe center"><div id="b" style="position:absolute;width:120px;height:50px"></div></div>
        \\<div id="c" style="display:flex;position:relative;width:100px;height:40px;justify-content:center;align-items:center"><div id="d" style="position:absolute;width:120px;height:50px"></div></div>
        \\<div style="position:relative;width:200px;height:100px"><div style="height:30px"></div><div style="margin-left:50px;display:flex;width:20px;height:20px;align-items:safe center;justify-content:center"><div id="e" style="position:absolute;width:40px;height:40px"></div></div></div>
        \\<div style="position:relative;width:200px;height:50px"><div style="margin-left:50px;display:flex;width:20px;height:20px;justify-content:center"><div id="f" style="position:absolute;font-size:0"><div style="display:inline-block;width:30px;height:5px"></div><div style="display:inline-block;width:30px;height:5px"></div></div></div></div>
    , &.{
        .{ "a", .{ 0, 0, 100, 40 } },
        .{ "b", .{ 0, 0, 120, 50 } },
        .{ "c", .{ 0, 40, 100, 40 } },
        .{ "d", .{ -10, 35, 120, 50 } },
        .{ "e", .{ 40, 100, 40, 40 } },
        .{ "f", .{ 30, 180, 60, 5 } },
    });
}

test "an absolute child of a grid container is aligned in the area of the container" {
    try expectBoxes(
        \\<div id="a" style="display:grid;position:relative;width:100px;height:60px;grid-template-columns:[a] 20px [b] 30px [c];grid-template-rows:[x] 10px 20px [y];justify-items:center;align-items:end;padding:4px"><div id="a0" style="position:absolute;width:10px;height:6px;"></div><div id="a1" style="position:absolute;width:10px;height:6px;justify-self:end"></div><div id="a2" style="position:absolute;width:10px;height:6px;align-self:start;margin:1px"></div><div id="a3" style="position:absolute;width:10px;height:6px;justify-self:start;align-self:center"></div><div id="a4" style="position:absolute;width:10px;height:6px;justify-self:stretch;align-self:normal"></div><div id="a5" style="position:absolute;width:10px;height:6px;left:2px"></div></div>
        \\<div style="position:relative"><div id="b" style="display:grid;width:80px;height:30px;padding:2px;justify-items:end;align-items:center"><div id="b0" style="position:absolute;width:10px;height:6px;"></div><div id="b1" style="position:absolute;width:10px;height:6px;justify-self:left"></div><div id="b2" style="position:absolute;width:10px;height:6px;justify-self:right;align-self:baseline"></div></div></div>
    , &.{
        .{ "a", .{ 0, 0, 108, 68 } },
        .{ "a0", .{ 49, 62, 10, 6 } },
        .{ "a1", .{ 98, 62, 10, 6 } },
        .{ "a2", .{ 49, 1, 10, 6 } },
        .{ "a3", .{ 0, 31, 10, 6 } },
        .{ "a4", .{ 0, 0, 10, 6 } },
        .{ "a5", .{ 2, 62, 10, 6 } },
        .{ "b", .{ 0, 68, 84, 34 } },
        .{ "b0", .{ 72, 82, 10, 6 } },
        .{ "b1", .{ 2, 82, 10, 6 } },
        .{ "b2", .{ 72, 70, 10, 6 } },
    });
}

test "lines of the grid make the containing block of an absolute child" {
    try expectBoxes(
        \\<div id="a" style="display:grid;position:relative;width:100px;height:60px;grid-template-columns:[a] 20px [b] 30px [c];grid-template-rows:[x] 10px 20px [y];padding:4px;gap:5px"><div id="a0" style="position:absolute;inset:0;"></div><div id="a1" style="position:absolute;inset:0;grid-column:2"></div><div id="a2" style="position:absolute;inset:0;grid-column:a / b;grid-row:2 / 3"></div><div id="a3" style="position:absolute;inset:0;grid-column:auto / 2;grid-row:2 / auto"></div><div id="a4" style="position:absolute;inset:0;grid-column:7 / 9"></div><div id="a5" style="position:absolute;inset:0;grid-column:3 / 1"></div><div id="a6" style="position:absolute;inset:0;grid-column:span 2 / 3"></div><div id="a7" style="position:absolute;inset:0;grid-column:-2 / -1;grid-row:-1"></div><div id="a8" style="position:absolute;inset:0;grid-area:x / b / y / c"></div></div>
        \\<div id="b" style="display:grid;position:relative;width:100px;height:40px;grid-template-columns:20px;grid-auto-columns:15px"><div style="width:3px;height:3px;grid-column:3"></div><div style="width:3px;height:3px;grid-column:1"></div><div id="b0" style="position:absolute;inset:0;grid-column:2 / 4"></div><div id="b1" style="position:absolute;inset:0;grid-column:3 / 6"></div><div id="b2" style="position:absolute;grid-column:3 / 4;width:50%;height:50%;right:1px;bottom:2px"></div></div>
        \\<div id="c" style="display:grid;position:relative;width:100px;height:40px;grid-template-columns:repeat(auto-fit,20px);justify-content:end;column-gap:5px"><div style="width:3px;height:3px"></div><div id="c0" style="position:absolute;inset:0;grid-column:1 / 2"></div><div id="c1" style="position:absolute;inset:0;grid-column:2 / 4"></div></div>
    , &.{
        .{ "a", .{ 0, 0, 108, 68 } },
        .{ "a0", .{ 0, 0, 108, 68 } },
        .{ "a1", .{ 29, 0, 79, 68 } },
        .{ "a2", .{ 4, 19, 20, 20 } },
        .{ "a3", .{ 0, 19, 24, 49 } },
        .{ "a4", .{ 0, 0, 108, 68 } },
        .{ "a5", .{ 4, 0, 55, 68 } },
        .{ "a6", .{ 4, 0, 55, 68 } },
        .{ "a7", .{ 29, 39, 30, 29 } },
        .{ "a8", .{ 29, 4, 30, 35 } },
        .{ "b", .{ 0, 68, 100, 40 } },
        .{ "b0", .{ 20, 68, 30, 40 } },
        .{ "b1", .{ 35, 68, 65, 40 } },
        .{ "b2", .{ 41.5, 86, 7.5, 20 } },
        .{ "c", .{ 0, 108, 100, 40 } },
        .{ "c0", .{ 80, 108, 20, 40 } },
        .{ "c1", .{ 100, 108, 0, 40 } },
    });
}

test "an absolute box between two insets is aligned and centred by auto margins" {
    try expectBoxes(
        \\<div style="position:relative;width:100px;height:60px"><div id="a0" style="position:absolute;inset:10px 20px;width:10px;height:6px;"></div><div id="a1" style="position:absolute;inset:10px 20px;width:10px;height:6px;justify-self:center;align-self:center"></div><div id="a2" style="position:absolute;inset:10px 20px;width:10px;height:6px;justify-self:end;align-self:end"></div><div id="a3" style="position:absolute;inset:10px 20px;width:10px;height:6px;margin:auto"></div><div id="a4" style="position:absolute;inset:10px 20px;width:10px;height:6px;margin:auto 0 auto auto"></div><div id="a5" style="position:absolute;inset:10px 20px;width:10px;height:6px;margin-top:auto"></div><div id="a6" style="position:absolute;inset:10px 20px;width:10px;height:6px;justify-self:stretch;align-self:stretch"></div><div id="a7" style="position:absolute;inset:10px 20px;width:10px;height:6px;justify-self:right;align-self:flex-end"></div><div id="a8" style="position:absolute;inset:10px 20px;width:10px;height:6px;align-self:center;margin:2px 0 8px"></div></div>
        \\<div style="position:relative;width:100px;height:60px"><div id="b0" style="position:absolute;inset:10px 20px;justify-self:center;align-self:center;padding:3px"></div><div id="b1" style="position:absolute;inset:10px 20px;justify-self:start"></div><div id="b2" style="position:absolute;inset:10px 20px;align-self:end;height:auto"></div><div id="b3" style="position:absolute;inset:10px 20px;width:70px;height:50px;justify-self:center;align-self:center"></div><div id="b4" style="position:absolute;inset:10px 20px;width:120px;height:80px;justify-self:end;align-self:end"></div><div id="b5" style="position:absolute;inset:10px 20px;width:120px;height:80px;justify-self:safe end;align-self:safe end"></div><div id="b6" style="position:absolute;inset:10px 20px;width:120px;height:80px;margin:auto"></div><div id="b7" style="position:absolute;inset:10px 20px;width:120px;margin-left:auto"></div></div>
    , &.{
        .{ "a0", .{ 20, 10, 10, 6 } },
        .{ "a1", .{ 45, 27, 10, 6 } },
        .{ "a2", .{ 70, 44, 10, 6 } },
        .{ "a3", .{ 45, 27, 10, 6 } },
        .{ "a4", .{ 70, 27, 10, 6 } },
        .{ "a5", .{ 20, 44, 10, 6 } },
        .{ "a6", .{ 20, 10, 10, 6 } },
        .{ "a7", .{ 70, 44, 10, 6 } },
        .{ "a8", .{ 20, 24, 10, 6 } },
        .{ "b0", .{ 47, 87, 6, 6 } },
        .{ "b1", .{ 20, 70, 0, 40 } },
        .{ "b2", .{ 20, 110, 60, 0 } },
        .{ "b3", .{ 15, 65, 70, 50 } },
        .{ "b4", .{ 0, 60, 120, 80 } },
        .{ "b5", .{ 20, 70, 120, 80 } },
        .{ "b6", .{ 20, 50, 120, 80 } },
        .{ "b7", .{ -40, 70, 120, 40 } },
    });
}

test "alignment by the start and the end of a container that is reversed" {
    try expectBoxes(
        \\<div id="a" style="display:flex;flex-direction:row-reverse;width:100px;height:20px;justify-content:start"><div id="a0" style="width:10px;height:5px"></div></div>
        \\<div id="b" style="display:flex;flex-direction:row-reverse;width:100px;height:20px;justify-content:flex-start"><div id="b0" style="width:10px;height:5px"></div></div>
        \\<div id="c" style="display:flex;flex-direction:row-reverse;width:100px;height:20px;justify-content:left"><div id="c0" style="width:10px;height:5px"></div></div>
        \\<div id="d" style="display:flex;flex-direction:row-reverse;width:100px;height:20px;justify-content:end"><div id="d0" style="width:10px;height:5px"></div></div>
        \\<div id="e" style="display:flex;flex-wrap:wrap-reverse;width:100px;height:20px;align-items:start"><div id="e0" style="width:10px;height:5px"></div><div id="e1" style="width:10px;height:5px;align-self:flex-start"></div><div id="e2" style="width:10px;height:5px;align-self:end"></div><div id="e3" style="width:10px;height:5px;align-self:self-start"></div><div id="e4" style="width:10px;align-self:normal"></div></div>
        \\<div id="f" style="display:flex;flex-direction:column;width:100px;height:20px;justify-content:right"><div id="f0" style="width:10px;height:5px"></div></div>
    , &.{
        .{ "a", .{ 0, 0, 100, 20 } },
        .{ "a0", .{ 0, 0, 10, 5 } },
        .{ "b", .{ 0, 20, 100, 20 } },
        .{ "b0", .{ 90, 20, 10, 5 } },
        .{ "c", .{ 0, 40, 100, 20 } },
        .{ "c0", .{ 0, 40, 10, 5 } },
        .{ "d", .{ 0, 60, 100, 20 } },
        .{ "d0", .{ 90, 60, 10, 5 } },
        .{ "e", .{ 0, 80, 100, 20 } },
        .{ "e0", .{ 0, 80, 10, 5 } },
        .{ "e1", .{ 10, 95, 10, 5 } },
        .{ "e2", .{ 20, 95, 10, 5 } },
        .{ "e3", .{ 30, 80, 10, 5 } },
        .{ "e4", .{ 40, 80, 10, 20 } },
        .{ "f", .{ 0, 100, 100, 20 } },
        .{ "f0", .{ 0, 100, 10, 5 } },
    });
}

test "an absolute child of a grid takes any line numbers that a page writes" {
    try expectBoxes(
        \\<div style="display:grid;position:relative;width:100px;height:40px;grid-template-columns:20px"><div id="a" style="position:absolute;inset:0;grid-column:32767 / span 32767"></div><div id="b" style="position:absolute;inset:0;grid-column:-32768 / 99999999999"></div><div id="c" style="position:absolute;inset:0;grid-column:span 99999999999 / 1"></div></div>
    , &.{
        .{ "a", .{ 0, 0, 100, 40 } }, .{ "b", .{ 0, 0, 100, 40 } }, .{ "c", .{ 0, 0, 0, 40 } },
    });
}
