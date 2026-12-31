//! Shadow trees in the boxes and pixels of a page.

const std = @import("std");
const render = @import("render");

const testing = std.testing;

/// Without a font every character is 0.6 em wide, so 10 px here.
const base = "<!doctype html><style>body { margin: 0; font-size: 16.6666667px; line-height: 20px; color: #010101 }</style>";

fn build(html: []const u8) !render.PageContext {
    const source = try std.mem.concat(testing.allocator, u8, &.{ base, html });
    defer testing.allocator.free(source);
    return render.buildPage(testing.allocator, source, .{ .viewport_width = 320, .viewport_height = 240 });
}

/// Lists the texts as `x,y:text` with the red of their colour.
fn expectTexts(html: []const u8, expected: []const u8) !void {
    errdefer std.debug.print("html: {s}\n", .{html});
    var page = try build(html);
    defer page.deinit();
    var out: std.Io.Writer.Allocating = .init(testing.allocator);
    defer out.deinit();
    for (page.render_list.commands.items) |cmd| if (cmd.kind == .draw_text) {
        try out.writer.print("{d:.0},{d:.0}:{s}/{d};", .{ cmd.rect.x, cmd.rect.y, cmd.text, cmd.color.r });
    };
    try testing.expectEqualStrings(expected, out.written());
}

test "controls in a shadow tree have boxes, are painted in their host and can be hit" {
    var page = try build(
        \\<x-panel id=host style="display: block; position: absolute; left: 40px; top: 30px; width: 200px; height: 100px">
        \\<template shadowrootmode=closed><style>
        \\button { width: 60px; height: 20px; border: 0; padding: 0; margin: 10px 0 0 10px; display: block; background: #00ff00 }
        \\</style><button id=deep></button><input id=go type=checkbox></template></x-panel>
    );
    defer page.deinit();
    const nodes = page.tree.nodes.items;
    const host = nodes[page.findLayoutNodeById("host").?].geom.border;
    const deep = nodes[page.findLayoutNodeIn(page.flat.roots[0], "deep").?].geom.border;
    const go = nodes[page.findLayoutNodeIn(page.flat.roots[0], "go").?].geom.border;
    try testing.expectEqualDeep([4]f32{ 50, 40, 60, 20 }, [4]f32{ deep.x, deep.y, deep.w, deep.h });
    for ([_]@TypeOf(host){ deep, go }) |box| {
        try testing.expect(box.w > 0 and box.h > 0);
        try testing.expect(box.x >= host.x and box.y >= host.y and box.right() <= host.right() and box.bottom() <= host.bottom());
    }
    try testing.expectEqualStrings("deep", render.hitTestPage(&page, 60, 50).?.id.?);

    var fb = try render.Framebuffer.init(testing.allocator, 320, 240);
    defer fb.deinit();
    try render.rasterize(&page, &fb, .white);
    try testing.expectEqualSlices(u8, &.{ 0, 255, 0, 255 }, fb.pixels[(50 * 320 + 60) * 4 ..][0..4]);
    try testing.expectEqualSlices(u8, &.{ 255, 255, 255, 255 }, fb.pixels[(50 * 320 + 45) * 4 ..][0..4]);
}

test "a slot shows what the host has for it, or else what is in the slot" {
    const cases = [_][2][]const u8{
        .{ "<div><template shadowrootmode=open><p style='margin: 0'>a</p><slot></slot><p style='margin: 0'>c</p></template>b</div>", "0,1:a/1;0,21:b/1;0,41:c/1;" },
        // By name, in the order of the slots. Nothing shows a child without a slot.
        .{ "<div><template shadowrootmode=open><slot name=y></slot><slot name=x></slot></template><b slot=x>x</b>lost<i slot=y>y</i><u slot=z>z</u></div>", "0,1:y/1;10,1:x/1;" },
        .{ "<div><template shadowrootmode=open></template>lost</div>", "" },
        .{ "<div><template shadowrootmode=open><slot name=x>own</slot><slot>other</slot></template><b slot=x>x</b></div>", "0,1:x/1;10,1:other/1;" },
        // Only the first slot of a name gets something.
        .{ "<div><template shadowrootmode=open><slot>1</slot><slot>2</slot></template>x</div>", "0,1:x/1;10,1:2/1;" },
        // Outside of a shadow tree it is like any other element.
        .{ "<slot>plain</slot>", "0,1:plain/1;" },
        .{ "<section><template shadowrootmode=open><style>div { display: flex; flex-direction: row-reverse; width: 100px }</style><div><slot></slot></div></template><b>a</b><b>b</b></section>", "90,1:a/1;80,1:b/1;" },
    };
    for (cases) |case| try expectTexts(case[0], case[1]);
}

test "style sheets apply to their own tree, and what is inherited goes through" {
    const cases = [_][2][]const u8{
        // Neither tree sees the rules of the other.
        .{ "<style>b { color: #0a0000 }</style><div><template shadowrootmode=open><b>in</b></template></div><b>out</b>", "0,1:in/1;0,21:out/10;" },
        .{ "<div><template shadowrootmode=open><style>b, * { color: #0a0000 }</style><b>in</b></template></div><b>out</b>", "0,1:in/10;0,21:out/1;" },
        .{ "<div><template shadowrootmode=open><style>b { color: #0a0000 }</style><b>1</b></template></div><div><template shadowrootmode=open><style>b { color: #140000 }</style><b>2</b></template></div>", "0,1:1/10;0,21:2/20;" },
        // What is in a slot has the rules of the page, and inherits from around the slot.
        .{ "<style>b { color: #0a0000 }</style><div><template shadowrootmode=open><style>b, i { color: #140000 } u { color: #1e0000 }</style><u><slot></slot></u></template><b>b</b><i>i</i></div>", "0,1:b/10;10,1:i/30;" },
        .{ "<div style='color: #0a0000'><template shadowrootmode=open><p style='margin: 0'>in</p></template></div>", "0,1:in/10;" },
        // Nothing in the content of a template counts.
        .{ "<template><style>b { color: #0a0000 }</style></template><b>x</b>", "0,1:x/1;" },
        // The browser's own rules are for all trees.
        .{ "<div><template shadowrootmode=open><p>x</p></template></div>", "0,18:x/1;" },
    };
    for (cases) |case| try expectTexts(case[0], case[1]);
}

test "a shadow tree styles its host, under the rules of the page" {
    const cases = [_][2][]const u8{
        .{ "<div><template shadowrootmode=open><style>:host { color: #0a0000; padding-left: 5px }</style>x</template></div>", "5,1:x/10;" },
        .{ "<style>div { color: #140000 }</style><div><template shadowrootmode=open><style>:host { color: #0a0000 }</style>x</template></div>", "0,1:x/20;" },
        .{ "<div class=on><template shadowrootmode=open><style>:host(.on) { color: #0a0000 } :host(.off) { color: #140000 }</style>x</template></div>", "0,1:x/10;" },
        .{ "<div class=on><template shadowrootmode=open><style>:host(.on) b { color: #0a0000 } :host(.off) b { color: #140000 }</style><b>x</b></template></div>", "0,1:x/10;" },
        .{ "<div><template shadowrootmode=open><style>:host::before { content: 'b' } :host::after { content: 'a' } i::before { content: 'i' }</style><i></i>x</template></div>", "0,1:b/1;10,1:i/1;20,1:x/1;30,1:a/1;" },
        // Two hosts with the same matches of the page and other shadow trees.
        .{ "<div><template shadowrootmode=open><style>:host { color: #0a0000 }</style>1</template></div><div><template shadowrootmode=open><style>:host { color: #140000 }</style>2</template></div>", "0,1:1/10;0,21:2/20;" },
    };
    for (cases) |case| try expectTexts(case[0], case[1]);
}

test "shadow trees nest" {
    const cases = [_][2][]const u8{
        // Each tree has its own rules.
        .{ "<x-a><template shadowrootmode=open><style>b { color: #0a0000 }</style><b>1</b><x-b><template shadowrootmode=closed><style>b { color: #140000 }</style><b>2</b></template></x-b></template></x-a><b>3</b>", "0,1:1/10;10,1:2/20;20,1:3/1;" },
        // A slot hands on what it was given, or its own content.
        .{ "<x-a><template shadowrootmode=open><x-b><template shadowrootmode=open>[<slot></slot>]</template><slot>none</slot></x-b></template>x</x-a>", "0,1:[/1;10,1:x/1;20,1:]/1;" },
        .{ "<x-a><template shadowrootmode=open><x-b><template shadowrootmode=open>[<slot></slot>]</template><slot>own</slot></x-b></template></x-a>", "0,1:[/1;10,1:own/1;40,1:]/1;" },
    };
    for (cases) |case| try expectTexts(case[0], case[1]);

    var html: std.ArrayList(u8) = .empty;
    defer html.deinit(testing.allocator);
    const levels = 50;
    for (0..levels) |_| try html.appendSlice(testing.allocator, "<x-a><template shadowrootmode=open><slot></slot>");
    try html.appendSlice(testing.allocator, "deep");
    for (0..levels) |_| try html.appendSlice(testing.allocator, "</template>x</x-a>");
    var page = try build(html.items);
    defer page.deinit();
    var texts: usize = 0;
    for (page.render_list.commands.items) |cmd| texts += @intFromBool(cmd.kind == .draw_text);
    try testing.expectEqual(levels + 1, texts);
}

fn buildAndDrop(allocator: std.mem.Allocator) !void {
    var page = try render.buildPage(allocator, "<style>p { color: red }</style><x-a><template shadowrootmode=open><style>:host { color: red }</style><slot></slot></template>x</x-a>", .{ .viewport_width = 32, .viewport_height = 32 });
    page.deinit();
}

test "a page with shadow trees gives back its memory at each point where there is none left" {
    try testing.checkAllAllocationFailures(testing.allocator, buildAndDrop, .{});
}
