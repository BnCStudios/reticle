//! Repainting only what changed gives the pixels of a full repaint.

const std = @import("std");
const font = @import("font");
const render = @import("render");
const testing = std.testing;

const width = 160;
const height = 120;
const options: render.RenderOptions = .{ .viewport_width = width, .viewport_height = height };
const head = "<!doctype html><style>html,body{margin:0}div{position:absolute;color:#000}</style>";

/// Updates the picture of `before` to `after` and compares it with a full repaint.
fn updated(before: *render.RenderedPage, after: *render.RenderedPage) !bool {
    const diff = try render.diffDisplayLists(testing.allocator, &before.page, &after.page, width, height);
    try render.rasterizeDirty(&after.page, &before.framebuffer, options.background, &diff.dirty);
    return std.mem.eql(u8, after.framebuffer.pixels, before.framebuffer.pixels);
}

fn expectUpdated(before: []const u8, after: []const u8) !void {
    for ([_][2][]const u8{ .{ before, after }, .{ after, before } }) |pair| {
        var a = try render.renderPage(testing.allocator, pair[0], options);
        defer a.deinit();
        var b = try render.renderPage(testing.allocator, pair[1], options);
        defer b.deinit();
        try testing.expect(!std.mem.eql(u8, a.framebuffer.pixels, b.framebuffer.pixels));
        try testing.expect(try updated(&a, &b));
    }
}

test "repaint: a thin box that a transform widens" {
    const box = head ++ "<div style=\"left:20px;top:10px;width:.2px;height:20px;transform-origin:0 0;transform:scaleX(20);background-color:";
    try expectUpdated(box ++ "red\"></div>", box ++ "blue\"></div>");
}

test "repaint: a part of a thin round border" {
    const box = head ++ "<div style=\"left:20px;top:20px;width:50px;height:50px;border:1px solid gray;border-radius:4px\"></div>" ++
        "<div style=\"width:2px;height:2px;background-color:#fc0;";
    // The border goes on outside of what changed.
    for ([_][]const u8{ "left:20px;top:22px", "left:22px;top:20px", "left:22px;top:22px", "left:68px;top:20px", "left:20px;top:68px" }) |place| {
        var html: [512]u8 = undefined;
        try expectUpdated(box ++ "left:100px;top:100px\"></div>", try std.fmt.bufPrint(&html, "{s}{s}\"></div>", .{ box, place }));
    }
}

const overlap = head ++
    \\<div style="left:10px;top:10px;width:30px;height:30px;background-color:rgba(91,164,125,.3)"></div>
    \\<div style="left:15px;top:15px;width:30px;height:30px;background-color:rgba(200,31,77,.6)"></div>
    \\<div style="left:20px;top:20px;width:30px;height:30px;background-color:rgba(20,90,200,.35)"></div>
;

test "repaint: a blended box far away isolates the root group" {
    try expectUpdated(overlap, overlap ++
        \\<div style="left:100px;top:80px;width:20px;height:20px;mix-blend-mode:multiply;background-color:#fc0"></div>
    );
}

test "repaint: a second box in a translucent group gives the group a surface" {
    const group = head ++
        \\<div style="left:0;top:0;width:160px;height:120px;background-color:rgb(91,164,125)"></div>
        \\<div style="left:0;top:0;opacity:.3"><div style="left:10px;top:10px;width:30px;height:30px;background-color:rgba(200,31,77,.6)"></div>
    ;
    try expectUpdated(group ++ "</div>", group ++
        \\<div style="left:100px;top:80px;width:20px;height:20px;background-color:#fc0"></div></div>
    );
}

test "repaint: the blending of an outer group" {
    const back = head ++ "<div style=\"left:0;top:0;width:60px;height:60px;background-color:#0cf\"></div>";
    const inner = "opacity:.99\"><div style=\"left:5px;top:5px;width:30px;height:30px;isolation:isolate;background-color:#fc0\"></div></div>";
    try expectUpdated(back ++ "<div style=\"left:0;top:0;mix-blend-mode:multiply;" ++ inner, back ++ "<div style=\"left:0;top:0;mix-blend-mode:screen;" ++ inner);
}

test "repaint: a filter draws beyond a clip inside it" {
    const box = head ++ "<div style=\"left:40px;top:40px;filter:blur(4px)\"><div style=\"left:0;top:0;width:20px;height:20px;overflow:hidden\"><div style=\"left:0;top:0;width:60px;height:60px;background-color:";
    try expectUpdated(box ++ "red\"></div></div></div>", box ++ "blue\"></div></div></div>");
}

test "repaint: part of a blurred box" {
    var page = try render.renderPage(testing.allocator, head ++
        \\<div style="left:20px;top:20px;width:60px;height:60px;filter:blur(5px);background-image:linear-gradient(40deg,red,blue)"></div>
    , options);
    defer page.deinit();
    var again: render.Framebuffer = try .init(testing.allocator, width, height);
    defer again.deinit();
    @memcpy(again.pixels, page.framebuffer.pixels);
    var region: render.DirtyRegion = .{};
    region.addRect(.{ .x0 = 30, .y0 = 15, .x1 = 50, .y1 = 35 }, .full(width, height));
    try render.rasterizeDirty(&page.page, &again, options.background, &region);
    try testing.expectEqualSlices(u8, page.framebuffer.pixels, again.pixels);
}

test "repaint: a clip without width shows nothing, moved or not" {
    var page = try render.renderPage(testing.allocator, head ++
        \\<div style="left:20px;top:10px;width:0;height:20px;overflow:hidden;transform:translate(2.5px,1.25px)">Words</div>
    , options);
    defer page.deinit();
    for (page.framebuffer.pixels) |v| try testing.expectEqual(@as(u8, 255), v);
}

const Property = struct { name: []const u8, values: []const []const u8 };

/// The first value of each is the usual one.
const properties = [_]Property{
    .{ .name = "left", .values = &.{ "10px", "0", "23px", "40.5px", "71.3px", "-8px", "120px" } },
    .{ .name = "top", .values = &.{ "10px", "0", "17px", "33.5px", "62.7px", "-6px", "90px" } },
    .{ .name = "width", .values = &.{ "40px", "0", ".2px", "7px", "25.4px", "80px", "200px" } },
    .{ .name = "height", .values = &.{ "30px", "0", ".2px", "5px", "18.6px", "70px", "150px" } },
    .{ .name = "background-color", .values = &.{ "transparent", "#fc0", "rgba(0,0,0,.5)", "rgba(20,90,200,.3)", "rgba(200,31,77,.01)" } },
    .{ .name = "background-image", .values = &.{ "none", "linear-gradient(30deg,red,blue)", "linear-gradient(transparent,transparent)", "radial-gradient(circle,rgba(0,99,0,.4),transparent)" } },
    .{ .name = "border", .values = &.{ "0 solid #000", "3px solid #06c", "1px dashed #000", "4px solid rgba(9,99,9,.4)" } },
    .{ .name = "border-radius", .values = &.{ "0", "6px", "50%", "2px 14px" } },
    .{ .name = "box-shadow", .values = &.{ "none", "3px 4px 5px rgba(0,0,0,.5)", "0 0 0 4px #c0c", "inset 2px 2px 3px #000" } },
    .{ .name = "outline", .values = &.{ "0 solid #000", "2px solid #090" } },
    .{ .name = "overflow", .values = &.{ "visible", "hidden" } },
    .{ .name = "opacity", .values = &.{ "1", ".5", "0", ".73" } },
    .{ .name = "mix-blend-mode", .values = &.{ "normal", "multiply", "difference" } },
    .{ .name = "isolation", .values = &.{ "auto", "isolate" } },
    .{ .name = "filter", .values = &.{ "none", "blur(3px)", "brightness(.6)", "drop-shadow(3px 2px 2px #000)" } },
    .{ .name = "transform", .values = &.{ "none", "scaleX(6)", "translate(5px,3px)", "translate(2.5px,1.25px)", "rotate(20deg)", "scale(.4)" } },
    .{ .name = "transform-origin", .values = &.{ "50% 50%", "0 0" } },
    .{ .name = "font-size", .values = &.{ "16px", "9.5px", "31px" } },
    .{ .name = "font-family", .values = &.{ "Shapes", "Joined" } },
    .{ .name = "text-shadow", .values = &.{ "none", "3px 2px 4px #c00" } },
    .{ .name = "text-decoration", .values = &.{ "none", "underline" } },
    .{ .name = "color", .values = &.{ "#000", "rgba(200,31,77,.6)" } },
    .{ .name = "z-index", .values = &.{ "auto", "0", "2", "-1" } },
};

const Box = struct {
    choice: [properties.len]u8 = @splat(0),
    text: bool = false,
    /// Whether the box is a child of the one before it, or ends that many boxes first.
    child: bool = false,
    ends: u8 = 0,

    fn random(rand: std.Random) Box {
        var box: Box = .{ .text = rand.uintLessThan(u8, 5) == 0, .child = rand.boolean(), .ends = rand.uintLessThan(u8, 3) };
        for (&box.choice, properties, 0..) |*choice, property, i| {
            if (i < 5 or rand.uintLessThan(u8, 6) == 0) choice.* = rand.uintLessThan(u8, @intCast(property.values.len));
        }
        return box;
    }
};

const Scene = struct {
    boxes: [8]Box = undefined,
    len: usize = 0,

    fn change(self: *Scene, rand: std.Random) void {
        const at = rand.uintLessThan(usize, self.len + 1);
        switch (rand.uintLessThan(u8, 8)) {
            0 => if (self.len < self.boxes.len) {
                @memmove(self.boxes[at + 1 .. self.len + 1], self.boxes[at..self.len]);
                self.boxes[at] = .random(rand);
                self.len += 1;
            },
            1 => if (at < self.len) {
                @memmove(self.boxes[at .. self.len - 1], self.boxes[at + 1 .. self.len]);
                self.len -= 1;
            },
            else => if (at < self.len) {
                const which = rand.uintLessThan(usize, properties.len + 1);
                if (which == properties.len) {
                    self.boxes[at].text = !self.boxes[at].text;
                } else {
                    self.boxes[at].choice[which] = rand.uintLessThan(u8, @intCast(properties[which].values.len));
                }
            },
        }
    }

    fn write(self: *const Scene, buffer: []u8) ![]const u8 {
        var out: std.Io.Writer = .fixed(buffer);
        try out.writeAll(head);
        var depth: usize = 0;
        for (self.boxes[0..self.len]) |box| {
            if (!box.child) {
                for (0..@min(depth, @as(usize, box.ends) + 1)) |_| {
                    try out.writeAll("</div>");
                    depth -= 1;
                }
            }
            try out.writeAll("\n<div style=\"");
            for (box.choice, properties) |choice, property| {
                if (choice != 0 or property.name[0] == 'l' or property.name[0] == 't' or property.name[0] == 'w' or property.name[0] == 'h')
                    try out.print("{s}:{s};", .{ property.name, property.values[choice] });
            }
            try out.writeAll(if (box.text) "\">ABBA fi AB" else "\">");
            depth += 1;
        }
        for (0..depth) |_| try out.writeAll("</div>");
        return out.buffered();
    }
};

test "repaint: random small changes" {
    var html: [2][16 * 1024]u8 = undefined;
    var sources: [2][]const u8 = undefined;
    const shapes = try font.synthetic.build(testing.allocator, .{ .family = "Shapes", .capitals = true });
    defer testing.allocator.free(shapes);
    const joined = try font.synthetic.build(testing.allocator, .{ .family = "Joined", .weight = 700, .ligature = true, .pair_table = true });
    defer testing.allocator.free(joined);
    var fonts: font.Library = .init(testing.allocator, .{});
    defer fonts.deinit();
    try fonts.addBytes(shapes);
    try fonts.addBytes(joined);
    var with_fonts = options;
    with_fonts.fonts = &fonts;
    for (0..40) |seed| {
        var prng: std.Random.DefaultPrng = .init(seed);
        const rand = prng.random();
        var scene: Scene = .{ .len = 5 };
        for (scene.boxes[0..scene.len]) |*box| box.* = .random(rand);
        sources[0] = try scene.write(&html[0]);
        var before = try render.renderPage(testing.allocator, sources[0], with_fonts);
        defer before.deinit();
        for (1..13) |step| {
            scene.change(rand);
            const now = step % 2;
            sources[now] = try scene.write(&html[now]);
            var after = try render.renderPage(testing.allocator, sources[now], with_fonts);
            defer after.deinit();
            if (!try updated(&before, &after)) {
                std.debug.print("seed {d}, step {d}, from\n{s}\nto\n{s}\n", .{ seed, step, sources[1 - now], sources[now] });
                return error.TestExpectedEqual;
            }
            std.mem.swap(render.RenderedPage, &before, &after);
        }
    }
}
