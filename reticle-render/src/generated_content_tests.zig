const std = @import("std");
const render = @import("render");
const testing = std.testing;

const Page = render.RenderedPage;

fn open(html: []const u8) !Page {
    return render.renderPage(testing.allocator, html, .{ .viewport_width = 200, .viewport_height = 100 });
}

/// All text in the order of the boxes, with a bar after each.
fn expectText(html: []const u8, expected: []const u8) !void {
    var page = try open(html);
    defer page.deinit();
    var out: std.ArrayList(u8) = .empty;
    defer out.deinit(testing.allocator);
    try addText(&page, page.page.tree.root, &out);
    try testing.expectEqualStrings(expected, out.items);
}

fn addText(page: *const Page, id: u32, out: *std.ArrayList(u8)) !void {
    const n = &page.page.tree.nodes.items[id];
    if (n.kind == .text) try out.print(testing.allocator, "{s}|", .{n.text});
    for (n.children.items) |child| try addText(page, child, out);
}

test "strings and attributes in front of and behind what is in an element" {
    try expectText("<style>p::before{content:'a' attr(title) '\\62'}P:AFTER{content:attr(X) attr(y,'none')}</style><p title='-t-' x=1>in</p>", "a-t-b|in|1none|");
    try expectText("<style>*::before{content:'>'}</style><body><i>x</i><br>y", ">|>|>|x|\n|y|");
    // Without the property, or with a value that has none, there is nothing.
    try expectText("<style>p::before{color:red}p::after{content:none}b::after{content:normal}i::after{display:none;content:'x'}</style><p>1<b>2</b><i>3</i>", "1|2|3|");
    // What is behind a slash is for screen readers.
    try expectText("<style>p::before{content:'a' / 'b'}</style><p>", "a|");
}

test "counters follow the document" {
    const list = "<ol><li>a</li><li>b<ol><li>c</li><li>d</li></ol></li><li>e</li></ol>";
    try expectText("<style>ol{counter-reset:i}li{counter-increment:i}li::before{content:counters(i,'.') ' '}</style>" ++ list, "1 |a|2 |b|2.1 |c|2.2 |d|3 |e|");
    try expectText("<style>ol{counter-reset:i 3}li{counter-increment:i 2}li::before{content:counter(i,upper-roman)}</style>" ++ list, "V|a|VII|b|V|c|VII|d|IX|e|");
    // One that nothing made is zero, one that is only counted starts there, and what has no box does not count.
    try expectText("<style>b{counter-increment:i}b::after{content:counter(i) counter(j)}u{display:none;counter-increment:i}i{counter-set:i 9}</style><b></b><u></u><b></b><i></i><b></b>", "10|20|100|");
    // The next sibling that makes the counter again replaces it.
    try expectText("<style>p{counter-reset:i}p::before{counter-increment:i;content:counters(i,'.')}</style><p></p><p></p>", "1|1|");
}

test "quotes know how deep they are" {
    try expectText("<style>q::before{content:open-quote}q::after{content:close-quote}</style><q>a<q>b<q>c</q></q></q>", "\u{201C}|a|\u{2018}|b|\u{2018}|c|\u{2019}|\u{2019}|\u{201D}|");
    try expectText("<style>*{quotes:'<' '>'}q::before{content:open-quote no-open-quote}q::after{content:close-quote no-close-quote close-quote}</style><q>a</q>", "<|a|>|");
}

test "a selector is only for the pseudo-element that it names" {
    try expectText("<style>p{content:'no'}.a::before{content:'1'}div .a::before{content:'2'}p:not(.a)::after{content:'3'}p::before::after{content:'4'}</style><div><p class=a></p><p></p></div>", "2|3|");
    try expectText("<style>p::before{content:'1'}@media print{p::before{content:'2'}}@layer x{p::before{content:'3'}}</style><p>", "1|");
}

test "a pseudo-element has a box of its own" {
    var page = try open("<style>body{margin:0}p{margin:0;color:#00f;width:100px}p::before{content:'';display:block;height:10px;background:currentcolor}p::after{content:'';position:absolute;left:50px;top:40px;width:5px;height:5px;background:lime}</style><p><b style='display:block;height:20px'></b></p>");
    defer page.deinit();
    const Spot = struct { u32, u32, [3]u8 };
    for ([_]Spot{ .{ 99, 9, .{ 0, 0, 255 } }, .{ 100, 9, .{ 255, 255, 255 } }, .{ 50, 10, .{ 255, 255, 255 } }, .{ 52, 42, .{ 0, 255, 0 } } }) |spot| {
        const p = page.framebuffer.getPixel(spot[0], spot[1]);
        try testing.expectEqual(spot[2], [3]u8{ p.r, p.g, p.b });
    }
}

test "generated text has a limit" {
    var html: std.ArrayList(u8) = .empty;
    defer html.deinit(testing.allocator);
    try html.appendSlice(testing.allocator, "<style>i::before{content:'");
    try html.appendNTimes(testing.allocator, 'x', 1000);
    try html.appendSlice(testing.allocator, "'}b::before{content:'y'}</style>");
    for (0..5000) |_| try html.appendSlice(testing.allocator, "<i></i>");
    // It would fit, but nothing is shown after something that did not.
    try html.appendSlice(testing.allocator, "<b></b>");
    var page = try open(html.items);
    defer page.deinit();
    var sum: usize = 0;
    for (page.page.tree.nodes.items) |*n| if (n.kind == .text) {
        try testing.expectEqual(1000, n.text.len);
        sum += n.text.len;
    };
    try testing.expect(sum > 4_000_000 and sum <= 4 << 20);
}

test "generated content that does not fit is made only once" {
    const short = try nestedCounters(1);
    try testing.expectEqual(200 * (50 + 49), short.shown);
    // Each of the 200 would be 20 MB.
    const long = try nestedCounters(400_000);
    try testing.expectEqual(0, long.shown);
    try testing.expectEqual(0, (long.asked -| short.asked) / (32 << 20));
}

/// The bytes that are shown and that were asked for by a page that writes 50 counters 200 times.
fn nestedCounters(separator: usize) !struct { shown: usize, asked: usize } {
    var html: std.ArrayList(u8) = .empty;
    defer html.deinit(testing.allocator);
    try html.appendSlice(testing.allocator, "<style>div{counter-reset:c}i::before{content:counters(c,'");
    try html.appendNTimes(testing.allocator, 'x', separator);
    try html.appendSlice(testing.allocator, "')}</style>");
    for (0..50) |_| try html.appendSlice(testing.allocator, "<div>");
    for (0..200) |_| try html.appendSlice(testing.allocator, "<i></i>");

    var counting: Counting = .{};
    var page = try render.renderPage(counting.allocator(), html.items, .{ .viewport_width = 200, .viewport_height = 100 });
    defer page.deinit();
    var shown: usize = 0;
    for (page.page.tree.nodes.items) |*n| shown += if (n.kind == .text) n.text.len else 0;
    return .{ .shown = shown, .asked = counting.bytes };
}

/// Counts all bytes that were ever asked for.
const Counting = struct {
    bytes: usize = 0,

    fn allocator(self: *Counting) std.mem.Allocator {
        return .{ .ptr = self, .vtable = &.{ .alloc = alloc, .resize = resize, .remap = remap, .free = free } };
    }

    fn of(context: *anyopaque) *Counting {
        return @ptrCast(@alignCast(context));
    }

    fn alloc(context: *anyopaque, len: usize, alignment: std.mem.Alignment, ret: usize) ?[*]u8 {
        of(context).bytes += len;
        return testing.allocator.rawAlloc(len, alignment, ret);
    }

    fn resize(context: *anyopaque, memory: []u8, alignment: std.mem.Alignment, len: usize, ret: usize) bool {
        if (!testing.allocator.rawResize(memory, alignment, len, ret)) return false;
        of(context).bytes += len -| memory.len;
        return true;
    }

    fn remap(context: *anyopaque, memory: []u8, alignment: std.mem.Alignment, len: usize, ret: usize) ?[*]u8 {
        const moved = testing.allocator.rawRemap(memory, alignment, len, ret) orelse return null;
        of(context).bytes += len -| memory.len;
        return moved;
    }

    fn free(_: *anyopaque, memory: []u8, alignment: std.mem.Alignment, ret: usize) void {
        testing.allocator.rawFree(memory, alignment, ret);
    }
};

test "rect clips positioned boxes and descendants at border-relative edges" {
    inline for (.{ "absolute", "fixed", "static", "relative" }, 0..) |position, i| {
        inline for (.{ "5px, 15px, auto, 5px", "5px 15px auto 5px" }) |rect| {
            var shown = try open("<style>body{margin:0}div{position:" ++ position ++ ";width:20px;height:20px;background:black;clip:rect(" ++ rect ++ ")}b{display:block;background:red;height:10px}</style><div><b></b></div>");
            defer shown.deinit();
            const fb = &shown.framebuffer;
            const outside: u8 = if (i < 2) 255 else 0;
            try testing.expectEqual(outside, fb.getPixel(7, 4).g);
            try testing.expectEqual(outside, fb.getPixel(4, 12).r);
            try testing.expectEqual(outside, fb.getPixel(15, 12).r);
            try testing.expectEqual(@as(u8, 0), fb.getPixel(5, 19).r);
            try testing.expectEqual(@as(u8, 0), fb.getPixel(14, 5).g);
        }
    }
}

test "a block breaks all enclosing inline boxes, including their decoration" {
    inline for (.{ "", "<i>" }, .{ "", "</i>" }) |start, end| {
        var shown = try open("<style>body{margin:0;line-height:20px}span{background:red;border:2px solid blue;padding:2px;margin:2px}div{height:20px}</style><span>" ++ start ++ "<b id=a>before</b><div id=m>mid</div><b id=z>after</b>" ++ end ++ "</span>");
        defer shown.deinit();
        const p = &shown.page;
        const nodes = p.tree.nodes.items;
        const a = nodes[p.findLayoutNodeById("a").?].geom.content;
        const m = nodes[p.findLayoutNodeById("m").?].geom.content;
        const z = nodes[p.findLayoutNodeById("z").?].geom.content;
        try testing.expect(a.y < m.y and m.y < z.y);
        try testing.expectEqual(@as(f32, 6), a.x);
        try testing.expectEqual(@as(f32, 0), z.x);
        try testing.expectEqual(@as(u8, 255), shown.framebuffer.getPixel(3, 10).b);
        try testing.expectEqual(@as(u8, 0), shown.framebuffer.getPixel(4, 10).g);
        try testing.expectEqual(@as(u8, 255), shown.framebuffer.getPixel(4, 30).g);
    }
}

test "nested inline splits add one continuation per ancestor at each break" {
    const depth = 32;
    const count = 64;
    var html: std.ArrayList(u8) = .empty;
    defer html.deinit(testing.allocator);
    for (0..depth) |_| try html.appendSlice(testing.allocator, "<span>");
    for (0..count) |_| try html.appendSlice(testing.allocator, "x<div></div>");
    try html.append(testing.allocator, 'y');
    for (0..depth) |_| try html.appendSlice(testing.allocator, "</span>");
    var shown = try open(html.items);
    defer shown.deinit();
    const nodes = shown.page.tree.nodes.items;
    try testing.expect(nodes.len <= depth * (count + 1) + 2 * count + 5);
    var blocks: usize = 0;
    for (nodes) |n| {
        if (n.style.display == .block and n.children.items.len == 0) blocks += 1;
    }
    try testing.expectEqual(@as(usize, count), blocks);
}

test "relative inline moves a lifted block and holds absolute descendants across the break" {
    var shown = try open("<style>body{margin:0}span{position:relative;left:30px;top:10px}div{height:30px}b{position:absolute;top:0;left:0}</style><span id=s>one<div id=m><b id=a>x</b></div>two<b id=z>x</b></span>");
    defer shown.deinit();
    const p = &shown.page;
    const nodes = p.tree.nodes.items;
    const id = p.findLayoutNodeById("s").?;
    const first = nodes[id].geom.padding;
    const m = nodes[p.findLayoutNodeById("m").?].geom.border;
    try testing.expectEqual(@as(f32, 30), m.x);
    inline for (.{ "a", "z" }) |name| {
        const child = nodes[p.findLayoutNodeById(name).?].geom.border;
        try testing.expectEqual(first.x, child.x);
        try testing.expectEqual(first.y, child.y);
    }
    const boxes = try render.client_rects.ofBox(testing.allocator, p, id, .viewport);
    defer testing.allocator.free(boxes);
    try testing.expectEqual(@as(usize, 3), boxes.len);
    try testing.expectEqual(m, boxes[1]);
    try testing.expect(render.client_rects.around(boxes, .not_empty).h > 30);
}

test "block-only link retains its geometry, stacking position and opacity" {
    var shown = try open("<style>body{margin:0}a{position:relative;left:30px;top:10px;opacity:.5;z-index:2}div{height:30px;background:red}aside{position:absolute;inset:0;background:blue;z-index:1}</style><a id=s><div></div></a><aside></aside>");
    defer shown.deinit();
    const p = &shown.page;
    const boxes = try render.client_rects.ofBox(testing.allocator, p, p.findLayoutNodeById("s").?, .document);
    defer testing.allocator.free(boxes);
    try testing.expectEqual(@as(usize, 1), boxes.len);
    try testing.expectEqual(@as(f32, 30), boxes[0].x);
    try testing.expectEqual(@as(f32, 10), boxes[0].y);
    try testing.expectEqual(@as(f32, 30), boxes[0].h);
    const color = shown.framebuffer.getPixel(35, 15);
    try testing.expect(color.r >= 126 and color.r <= 129 and color.b >= 126 and color.b <= 129);
}

test "middle run retains both wrappers and only outside corners are rounded" {
    var shown = try open("<span id=s style='border-radius:4px;background:red'><i>aaa<div></div><b id=m>bbb</b><div></div>ccc</i></span>");
    defer shown.deinit();
    const p = &shown.page;
    const nodes = p.tree.nodes.items;
    const first = p.findLayoutNodeById("s").?;
    const middle = nodes[first].next_fragment;
    try testing.expectEqual(middle, nodes[nodes[p.findLayoutNodeById("m").?].parent].parent);
    try testing.expect(p.nodeExtra(first).?.corner_radii.tl.isPositive());
    try testing.expect(!p.nodeExtra(first).?.corner_radii.tr.isPositive());
    try testing.expect(p.nodeExtra(middle).?.corner_radii.isZero());
    try testing.expect(p.nodeExtra(nodes[middle].next_fragment).?.corner_radii.tr.isPositive());
}

test "an over-budget split leaves the whole original subtree linked" {
    var html: std.ArrayList(u8) = .empty;
    defer html.deinit(testing.allocator);
    for (0..64) |_| try html.appendSlice(testing.allocator, "<span>");
    for (0..4100) |_| try html.appendSlice(testing.allocator, "<div></div>");
    for (0..64) |_| try html.appendSlice(testing.allocator, "</span>");
    var shown = try open(html.items);
    defer shown.deinit();
    for (shown.page.tree.nodes.items) |*n| {
        if (n.children.items.len == 4100) {
            for (n.children.items) |child| try testing.expectEqual(n.id, shown.page.tree.nodes.items[child].parent);
            return;
        }
    }
    return error.MissingChildren;
}

test "clip is square for paint and hit testing and lets descendants compete by z-index" {
    var shown = try open("<style>body{margin:0}div,aside,b{position:absolute;inset:0;width:80px;height:80px}div{border-radius:40px;clip:rect(20px,60px,60px,20px)}b{background:red;z-index:5}aside{background:blue;z-index:1}</style><div><b id=top></b></div><aside></aside>");
    defer shown.deinit();
    try testing.expectEqual(@as(u8, 255), shown.framebuffer.getPixel(21, 21).r);
    try testing.expectEqual(@as(u8, 255), shown.framebuffer.getPixel(19, 21).b);
    try testing.expectEqualStrings("top", render.hitTestPage(&shown.page, 58, 58).?.id.?);
}

test "capitalize follows words across inline boundaries and transforms Unicode labels" {
    try expectText("<div style='text-transform:capitalize'><span>h</span>ello wor<b>ld</b> école foo&nbsp;bar “hello”</div>", "H|ello Wor|ld| École Foo\u{a0}Bar “Hello”|");
    try expectText("<div style='text-transform:uppercase'>café straße ж</div>", "CAFÉ STRASSE Ж|");
    try expectText("<select style='text-transform:lowercase'><option>ÉCOLE Ж</option></select>", "école ж|");
}

test "vertical breaks cut the bottom then top edge" {
    var shown = try open("<style>body{writing-mode:vertical-rl}span{border:2px solid}</style><span id=s>x<div></div>y</span>");
    defer shown.deinit();
    const nodes = shown.page.tree.nodes.items;
    const first = &nodes[shown.page.findLayoutNodeById("s").?];
    try testing.expectEqual(@as(f32, 0), first.style.border.bottom);
    try testing.expectEqual(@as(f32, 2), first.style.border.left);
    try testing.expectEqual(@as(f32, 0), nodes[first.next_fragment].style.border.top);
}

test "empty split edges with padding or border create lines" {
    inline for (.{ "padding:0 3px", "border:3px solid" }) |edge| {
        var shown = try open("<style>body{margin:0;line-height:20px}span{" ++ edge ++ ";background:red}</style><span><div id=m></div></span>");
        defer shown.deinit();
        const p = &shown.page;
        try testing.expectEqual(@as(f32, 20), p.tree.nodes.items[p.findLayoutNodeById("m").?].geom.border.y);
        try testing.expectEqual(@as(u8, 0), shown.framebuffer.getPixel(1, 10).g);
    }
}

test "clip supports CSS-wide keywords and resolves nested functions at paint time" {
    inline for (.{ "calc(2px + 3px) 15px 15px 5px", "min(5px, 8px), 15px, 15px, 5px" }) |edges| {
        var shown = try open("<style>body{margin:0}@supports (clip:inherit){div{position:absolute;width:20px;height:20px;background:black;clip:rect(" ++ edges ++ ")}}</style><div></div>");
        defer shown.deinit();
        try testing.expectEqual(@as(u8, 255), shown.framebuffer.getPixel(7, 4).r);
        try testing.expectEqual(@as(u8, 0), shown.framebuffer.getPixel(7, 5).r);
    }
}

test "lowercase chooses final sigma across case-ignorable marks" {
    try expectText("<div style='text-transform:lowercase'>\u{39f}\u{394}\u{39f}\u{3a3} A\u{301}\u{3a3} A\u{3a3}\u{301}B \u{3a3}</div>", "\u{3bf}\u{3b4}\u{3bf}\u{3c2} a\u{301}\u{3c2} a\u{3c3}\u{301}b \u{3c3}|");
}

test "empty split link fragments anchor absolute badges without advancing flow" {
    inline for (.{ "<b id=t></b><div></div>", "<div><b id=t></b></div>", "<div></div><b id=t></b>", " <div><b id=t></b></div> " }) |body| {
        inline for (.{ 0, 10 }) |left| {
            var shown = try open("<style>body,p{margin:0}p{height:40px}a{position:relative;left:" ++ std.fmt.comptimePrint("{d}", .{left}) ++ "px}div{height:30px}b{position:absolute}#t{top:0;left:0}#b{bottom:0;right:0;width:5px;height:5px}#i{inset:0}</style><p></p><a id=s>" ++ body ++ "<b id=b></b><b id=i></b></a>");
            defer shown.deinit();
            const p = &shown.page;
            const nodes = p.tree.nodes.items;
            const first = nodes[p.findLayoutNodeById("s").?];
            const last = nodes[first.next_fragment].geom.padding;
            const top = nodes[p.findLayoutNodeById("t").?].geom.border;
            const bottom = nodes[p.findLayoutNodeById("b").?].geom.border;
            const fill = nodes[p.findLayoutNodeById("i").?].geom.border;
            try testing.expectEqual(@as(f32, left), top.x);
            try testing.expectEqual(@as(f32, 40), top.y);
            try testing.expectEqual(@as(f32, 70), last.y);
            try testing.expect(last.h > 0);
            try testing.expectEqual(last.bottom(), bottom.bottom());
            try testing.expectEqual(last.right(), bottom.right());
            try testing.expectEqual(top.y, fill.y);
            try testing.expectEqual(last.bottom(), fill.bottom());
            try testing.expectEqual(last.right(), fill.right());
        }
    }
}

test "sticky split inline moves its block and continuation together" {
    var shown = try open("<style>body{margin:0}section{height:100px;overflow:auto}main{height:500px}a{position:sticky;top:60px}div{height:30px}</style><body><section id=port><main><a id=s>t<div></div>two</a></main></section></body>");
    defer shown.deinit();
    const p = &shown.page;
    const nodes = p.tree.nodes.items;
    const id = p.findLayoutNodeById("s").?;
    const block = nodes[id].intervening_block;
    const tail = nodes[id].next_fragment;
    try testing.expectEqual(@as(f32, 60), nodes[id].geom.border.y);
    try testing.expect(nodes[block].geom.border.y > 60);
    const y = nodes[tail].geom.border.y;
    try testing.expect(y >= nodes[block].geom.border.bottom());
    try testing.expect(try render.scrollPage(p, p.findLayoutNodeById("port").?, 0, 10));
    try testing.expectEqual(y + 10, nodes[tail].geom.border.y);
}
