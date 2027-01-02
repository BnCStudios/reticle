//! Images that styles name: the layers of a background, where they lie, and `content: url()`.

const std = @import("std");
const render = @import("render");

const testing = std.testing;
const Rgb = [3]u8;
const red: Rgb = .{ 255, 0, 0 };
const lime: Rgb = .{ 0, 255, 0 };
const blue: Rgb = .{ 0, 0, 255 };
const white: Rgb = .{ 255, 255, 255 };
const width = 80;
const height = 60;

/// `red.png` and `lime.png` are 10 by 10 pixels, `mixed.png` has every kind of pixel, and `two.png` is a red
/// pixel beside a lime one.
const Images = struct {
    list: [5]render.ResourceEntry,

    fn init() !Images {
        var self: Images = undefined;
        var made: usize = 0;
        errdefer for (self.list[0..made]) |entry| testing.allocator.free(entry.bytes);
        for ([_]Rgb{ red, lime }, [_][]const u8{ "red.png", "lime.png" }) |color, name| {
            var pixels: [10 * 10 * 4]u8 = undefined;
            for (0..100) |i| pixels[i * 4 ..][0..4].* = color ++ .{255};
            self.list[made] = .{ .url = name, .bytes = try render.encodePng(testing.allocator, 10, 10, &pixels) };
            made += 1;
        }
        var random: std.Random.DefaultPrng = .init(7);
        var pixels: [13 * 7 * 4]u8 = undefined;
        for (0..13 * 7) |i| pixels[i * 4 ..][0..4].* = .{ random.random().int(u8), random.random().int(u8), random.random().int(u8), switch (i % 3) {
            0 => 0,
            1 => 255,
            else => random.random().int(u8),
        } };
        self.list[made] = .{ .url = "mixed.png", .bytes = try render.encodePng(testing.allocator, 13, 7, &pixels) };
        made += 1;
        self.list[made] = .{ .url = "two.png", .bytes = try render.encodePng(testing.allocator, 2, 1, &(red ++ .{255} ++ lime ++ .{255})) };
        made += 1;
        self.list[made] = .{ .url = "any.svg", .bytes = try testing.allocator.dupe(u8, "<svg xmlns='http://www.w3.org/2000/svg'><rect width='100%' height='100%' fill='red'/></svg>") };
        return self;
    }

    fn deinit(self: *Images) void {
        for (self.list) |entry| testing.allocator.free(entry.bytes);
    }

    fn show(self: *const Images, html: []const u8) !render.RenderedPage {
        return render.renderPage(testing.allocator, html, .{ .viewport_width = width, .viewport_height = height, .resources = &self.list });
    }
};

fn expectPixels(fb: *const render.Framebuffer, expected: []const struct { [2]u32, Rgb }) !void {
    for (expected) |one| {
        const color = fb.getPixel(one[0][0], one[0][1]);
        testing.expectEqual(one[1], Rgb{ color.r, color.g, color.b }) catch |err| {
            std.debug.print("at {d},{d}\n", .{ one[0][0], one[0][1] });
            return err;
        };
    }
}

const start = "<!doctype html><style>body { margin: 0; line-height: 0 } p { margin: 0 }</style>";

test "the layers of a background lie on each other, and lists that are too short start again" {
    var images: Images = try .init();
    defer images.deinit();
    var shown = try images.show(start ++ "<p style='height: 20px; background: url(red.png) no-repeat, none, url(gone.png), url(lime.png) 20px 0 no-repeat, blue'></p>" ++
        "<p style='height: 20px; background-image: url(red.png), linear-gradient(blue, blue), url(lime.png); background-repeat: no-repeat; background-position: 0 0, 5px 5px; background-size: auto, 10px 10px'>");
    defer shown.deinit();
    try expectPixels(&shown.framebuffer, &.{
        .{ .{ 9, 9 }, red },  .{ .{ 10, 9 }, blue },  .{ .{ 20, 9 }, lime },   .{ .{ 29, 9 }, lime }, .{ .{ 30, 9 }, blue },
        .{ .{ 9, 29 }, red }, .{ .{ 12, 32 }, blue }, .{ .{ 15, 32 }, white }, .{ .{ 9, 30 }, blue }, .{ .{ 2, 32 }, white },
    });
}

test "a background lies inside of the border, and repeats under it" {
    var images: Images = try .init();
    defer images.deinit();
    var shown = try images.show(start ++ "<p style='width: 30px; height: 20px; border: 5px dotted transparent; background: url(red.png) no-repeat'></p>" ++
        "<p style='width: 20px; height: 10px; border: 5px solid transparent; background: linear-gradient(lime, lime) 0 0 / 10px 10px no-repeat, url(red.png) 10px 0 / 20px 10px'>");
    defer shown.deinit();
    try expectPixels(&shown.framebuffer, &.{
        .{ .{ 4, 5 }, white }, .{ .{ 5, 4 }, white }, .{ .{ 5, 5 }, red },    .{ .{ 14, 14 }, red }, .{ .{ 15, 14 }, white },
        .{ .{ 2, 32 }, red },  .{ .{ 5, 35 }, lime }, .{ .{ 14, 44 }, lime }, .{ .{ 15, 44 }, red }, .{ .{ 29, 49 }, red },
    });
}

test "a background is placed from any edge, and sized and placed by calculations" {
    var images: Images = try .init();
    defer images.deinit();
    var shown = try images.show(start ++ "<p style='width: 60px; height: 20px; background: url(red.png) no-repeat right 10px bottom 5px'></p>" ++
        "<p style='width: 60px; height: 20px; background: url(red.png) no-repeat calc(50% + 5px) calc(100% - 10px) / calc(50% - 10px) min(50%, 5px)'></p>" ++
        "<p style='width: 60px; height: 20px; background: url(red.png) no-repeat; background-size: calc(10% + 4px)'>");
    defer shown.deinit();
    try expectPixels(&shown.framebuffer, &.{
        .{ .{ 39, 5 }, white },  .{ .{ 40, 5 }, red },    .{ .{ 49, 14 }, red },   .{ .{ 50, 14 }, white }, .{ .{ 45, 4 }, white },
        .{ .{ 25, 25 }, red },   .{ .{ 24, 25 }, white }, .{ .{ 44, 29 }, red },   .{ .{ 45, 29 }, white }, .{ .{ 30, 24 }, white },
        .{ .{ 30, 30 }, white }, .{ .{ 9, 49 }, red },    .{ .{ 10, 49 }, white }, .{ .{ 9, 50 }, white },
    });
}

test "tiles that are only copied are the same as those that are worked out" {
    var images: Images = try .init();
    defer images.deinit();
    for ([_][]const u8{ "", "opacity: 0.4;", "position: relative; left: -7px; top: -3px;" }) |more| {
        for ([_][]const u8{ "", "no-repeat", "repeat-x 3px 4px", "repeat-y -5px -2px", "right bottom", "1px 2px / 29px 31px", "3px 1px / 5px 4px no-repeat", "center / cover", "-3px 2px / 7.5px 9.25px; image-rendering: pixelated" }) |place| {
            var pictures: [2]render.RenderedPage = undefined;
            for (&pictures, [_][]const u8{ "", "border-radius: 0.001px;" }, 0..) |*picture, slow, i| {
                errdefer if (i == 1) pictures[0].deinit();
                var html: std.ArrayList(u8) = .empty;
                defer html.deinit(testing.allocator);
                try html.print(testing.allocator, "{s}<p style='width: 61px; height: 47px; {s}{s} background: teal url(mixed.png) {s}'>", .{ start, more, slow, place });
                picture.* = try images.show(html.items);
            }
            defer for (&pictures) |*picture| picture.deinit();
            // Round corners take a little from the pixels at the edges.
            for (1..46) |y| {
                const from = (y * width + 1) * 4;
                const to = from + 52 * 4;
                try testing.expectEqualSlices(u8, pictures[1].framebuffer.pixels[from..to], pictures[0].framebuffer.pixels[from..to]);
            }
        }
    }
}

/// Scrolls the window as its host does, which knows how large the document is.
fn scroll(page: *render.PageContext, dy: f32) !void {
    const canvas = &page.tree.nodes.items[0];
    canvas.style.overflow_y = .auto;
    canvas.geom.padding.h = height;
    canvas.geom.scroll_size = .{ .w = width, .h = 300 };
    try testing.expect(try render.scrollPage(page, 0, 0, dy));
}

test "the background of the viewport starts in the root element and scrolls with it" {
    var images: Images = try .init();
    defer images.deinit();
    const html = "<!doctype html><style>html { margin: 5px; border: 5px solid blue } body { margin: 0; height: 200px; background: url(red.png) no-repeat, linear-gradient(lime, lime) 20px 0 / 10px 100% repeat-y }</style>";
    var shown = try images.show(html);
    defer shown.deinit();
    try expectPixels(&shown.framebuffer, &.{ .{ .{ 9, 12 }, blue }, .{ .{ 10, 10 }, red }, .{ .{ 19, 19 }, red }, .{ .{ 20, 19 }, white }, .{ .{ 30, 0 }, lime }, .{ .{ 39, 59 }, lime }, .{ .{ 40, 0 }, white } });

    var after = try images.show(html);
    defer after.deinit();
    try scroll(&after.page, 15);
    try render.rasterize(&after.page, &after.framebuffer, .white);
    try expectPixels(&after.framebuffer, &.{ .{ .{ 10, 0 }, red }, .{ .{ 10, 4 }, red }, .{ .{ 10, 5 }, white }, .{ .{ 30, 0 }, lime } });
    const diff = try render.diffDisplayLists(testing.allocator, &shown.page, &after.page, width, height);
    try testing.expect(diff.dirty.full_repaint);
}

test "a fixed background stays in the viewport" {
    var images: Images = try .init();
    defer images.deinit();
    const html = start ++ "<body style='height: 300px; background: url(red.png) fixed right bottom no-repeat'><p style='position: absolute; top: 20px; left: 5px; width: 20px; height: 200px; background: url(lime.png) fixed no-repeat 0 25px'>";
    var shown = try images.show(html);
    defer shown.deinit();
    const expected = .{ .{ .{ 79, 59 }, red }, .{ .{ 70, 50 }, red }, .{ .{ 69, 50 }, white }, .{ .{ 5, 25 }, lime }, .{ .{ 9, 34 }, lime }, .{ .{ 10, 30 }, white }, .{ .{ 4, 30 }, white } };
    try expectPixels(&shown.framebuffer, &expected);
    try scroll(&shown.page, 12);
    try render.rasterize(&shown.page, &shown.framebuffer, .white);
    try expectPixels(&shown.framebuffer, &expected);
}

test "a lower layer that changes is painted again" {
    var images: Images = try .init();
    defer images.deinit();
    var before = try images.show(start ++ "<p style='height: 20px; background: url(red.png) no-repeat, url(lime.png)'>");
    defer before.deinit();
    var after = try images.show(start ++ "<p style='height: 20px; background: url(red.png) no-repeat, url(red.png)'>");
    defer after.deinit();
    const diff = try render.diffDisplayLists(testing.allocator, &before.page, &after.page, width, height);
    try testing.expect(diff.hasChanges());
    const same = try render.diffDisplayLists(testing.allocator, &before.page, &before.page, width, height);
    try testing.expect(!same.hasChanges());
}

/// Whether the second page has to be painted again where the first one was.
fn expectChange(images: *const Images, is_changed: bool, pages: [2][]const u8) !void {
    var before = try images.show(pages[0]);
    defer before.deinit();
    var after = try images.show(pages[1]);
    defer after.deinit();
    const diff = try render.diffDisplayLists(testing.allocator, &before.page, &after.page, width, height);
    testing.expectEqual(is_changed, diff.hasChanges()) catch |err| {
        std.debug.print("{s}\n{s}\n", .{ pages[0], pages[1] });
        return err;
    };
    // What is painted over the first page is then the second one.
    try render.rasterizeDirty(&after.page, &before.framebuffer, .white, &diff.dirty);
    try testing.expectEqualSlices(u8, after.framebuffer.pixels, before.framebuffer.pixels);
}

test "another way to scale an image paints every layer with one again" {
    var images: Images = try .init();
    defer images.deinit();
    const auto = start ++ "<div style='height: 20px; image-rendering: auto; background: ";
    const pixelated = start ++ "<div style='height: 20px; image-rendering: pixelated; background: ";
    inline for (.{ "url(two.png) 0 0 / 40px 20px'></div>", "url(red.png) no-repeat, url(two.png) 0 0 / 40px 20px'></div>" }) |rest| {
        try expectChange(&images, true, .{ auto ++ rest, pixelated ++ rest });
        try expectChange(&images, false, .{ auto ++ rest, auto ++ rest });
    }
    // There is nothing to scale.
    try expectChange(&images, false, .{ auto ++ "red'></div>", pixelated ++ "red'></div>" });
}

test "the background of the viewport is scaled as its element says" {
    var images: Images = try .init();
    defer images.deinit();
    for ([_][]const u8{ "html", "body" }) |name| {
        const html = try std.mem.concat(testing.allocator, u8, &.{ "<!doctype html><style>body { margin: 0 } ", name, " { image-rendering: pixelated; background: url(two.png) 0 0 / 40px 20px }</style>" });
        defer testing.allocator.free(html);
        var shown = try images.show(html);
        defer shown.deinit();
        try expectPixels(&shown.framebuffer, &.{ .{ .{ 0, 30 }, red }, .{ .{ 19, 30 }, red }, .{ .{ 20, 30 }, lime }, .{ .{ 39, 30 }, lime }, .{ .{ 40, 30 }, red } });
    }
}

test "percentages in min() and the like are of the space that is left" {
    var images: Images = try .init();
    defer images.deinit();
    const box = "<p style='width: 70px; height: 20px; background: url(red.png) no-repeat ";
    // 60 pixels are left across, and 10 down.
    var shown = try images.show(start ++ box ++ "min(50%, 40px) max(50%, 2px)'></p>" ++ box ++ "right min(50%, 20px) bottom clamp(1px, 20%, 8px)'></p>" ++
        "<img src=red.png style='display: block; width: 70px; height: 20px; object-fit: none; object-position: max(50%, 40px) min(100%, 3px)'>");
    defer shown.deinit();
    try expectPixels(&shown.framebuffer, &.{
        .{ .{ 29, 5 }, white },  .{ .{ 30, 5 }, red },  .{ .{ 39, 14 }, red }, .{ .{ 40, 14 }, white }, .{ .{ 30, 4 }, white },
        .{ .{ 39, 28 }, white }, .{ .{ 40, 28 }, red }, .{ .{ 49, 37 }, red }, .{ .{ 50, 37 }, white }, .{ .{ 40, 27 }, white },
        .{ .{ 39, 43 }, white }, .{ .{ 40, 43 }, red }, .{ .{ 49, 52 }, red }, .{ .{ 50, 52 }, white }, .{ .{ 40, 42 }, white },
    });
}

test "a calculation that is the same in some boxes only is another one" {
    var images: Images = try .init();
    defer images.deinit();
    const box = start ++ "<div style='width: 200px; height: 20px; background: url(red.png) no-repeat ";
    const last = "'></div>";
    // The first two pairs agree in no space and in a lot of it.
    for ([_][2][]const u8{
        .{ box ++ "0 0 / min(50%, 100px)" ++ last, box ++ "0 0 / min(25%, 100px)" ++ last },
        .{ box ++ "min(10%, 100px) 0" ++ last, box ++ "min(20%, 100px) 0" ++ last },
        .{ box ++ "right max(40%, 130px) top 0" ++ last, box ++ "right max(40%, 150px) top 0" ++ last },
        .{ box ++ "calc(1em + 1%) 0; font-size: 10px" ++ last, box ++ "calc(1em + 1%) 0; font-size: 20px" ++ last },
        .{ box ++ "min(2em, 50%) 0; font-size: 10px" ++ last, box ++ "min(2em, 50%) 0; font-size: 20px" ++ last },
    }) |pages| {
        try expectChange(&images, true, pages);
        try expectChange(&images, false, .{ pages[0], pages[0] });
    }
}

/// Gives all pixels of a picture that is wider than an `f32` can count, the last of them in lime.
const Wide = struct {
    const pixels = (1 << 24) + 4;
    size: [2]u32,
    bytes: []u8,

    fn load(ctx: *anyopaque, _: *anyopaque) error{OutOfMemory}!?render.Pixels {
        const self: *Wide = @ptrCast(@alignCast(ctx));
        return .{ .width = self.size[0], .height = self.size[1], .bytes = self.bytes };
    }

    fn find(ctx: *anyopaque, _: []const u8) error{OutOfMemory}!?render.Picture {
        const self: *Wide = @ptrCast(@alignCast(ctx));
        return .{ .later = .{ .width = self.size[0], .height = self.size[1], .picture = .{ .handle = self, .hash = 1 } } };
    }

    fn show(self: *Wide, html: []const u8) !render.RenderedPage {
        const picture = (try find(self, "")).?;
        return render.renderPage(testing.allocator, html, .{
            .viewport_width = width,
            .viewport_height = height,
            .pictures = .{ .attribute = "x-picture", .items = &.{picture}, .loader = .{ .ctx = self, .load = load } },
            .style_pictures = .{ .ctx = self, .find = find },
        });
    }
};

test "the far edge of a picture that is wider or higher than floats can count is its last pixel" {
    const bytes = try testing.allocator.alloc(u8, Wide.pixels * 4);
    defer testing.allocator.free(bytes);
    @memset(bytes, 255);
    bytes[bytes.len - 4 ..][0..4].* = lime ++ .{255};
    for ([_][2]u32{ .{ Wide.pixels, 1 }, .{ 1, Wide.pixels } }) |size| for ([_][]const u8{ "auto", "pixelated" }) |rendering| for ([_][]const u8{ "", "border-radius: 0.001px" }) |slow| {
        var wide: Wide = .{ .size = size, .bytes = bytes };
        // The last pixel of the box has its centre on the edge of the picture.
        const html = try std.fmt.allocPrint(testing.allocator, "{s}<img x-picture=0 style='display: block; width: 80px; height: 20px; object-position: -0.5px -0.5px; image-rendering: {s}; {s}'>" ++
            "<p style='height: 20px; image-rendering: {s}; {s}; background: url(x) 0 0 / 100% 100%'></p>", .{ start, rendering, slow, rendering, slow });
        defer testing.allocator.free(html);
        var shown = try wide.show(html);
        defer shown.deinit();
        const last: [2]u32 = if (size[0] > 1) .{ 79, 10 } else .{ 40, 19 };
        try expectPixels(&shown.framebuffer, &.{.{ last, lime }});
    };
}

test "a picture that says it is larger than all addresses is not read past its bytes" {
    var bytes = red ++ .{255};
    for ([_][2]u32{ .{ std.math.maxInt(u32), std.math.maxInt(u32) }, .{ 1 << 31, 1 << 31 }, .{ 1 << 30, 4 }, .{ 2, 1 } }) |size| for ([_][]const u8{ "", "; border-radius: 1px" }) |slow| {
        var wide: Wide = .{ .size = size, .bytes = &bytes };
        const html = try std.fmt.allocPrint(testing.allocator, "{s}<img x-picture=0 style='display: block; width: 80px; height: 20px{s}'><p style='height: 20px; background: url(x) 0 0 / 80px 20px{s}'></p>", .{ start, slow, slow });
        defer testing.allocator.free(html);
        var shown = try wide.show(html);
        defer shown.deinit();
        try expectPixels(&shown.framebuffer, &.{ .{ .{ 79, 19 }, white }, .{ .{ 79, 39 }, white } });
    };
}

test "content shows images and text in their order" {
    var images: Images = try .init();
    defer images.deinit();
    var shown = try images.show(start ++ "<style>p { height: 20px; font: 10px/10px sans-serif } p::before { content: url(red.png) 'x' url('lime.png') } p + p::before { content: url(lime.png) url(gone.png) url(red.png) / 'url(x)' }</style><p></p><p></p>");
    defer shown.deinit();
    try expectPixels(&shown.framebuffer, &.{ .{ .{ 0, 0 }, red }, .{ .{ 9, 9 }, red }, .{ .{ 0, 20 }, lime }, .{ .{ 9, 29 }, lime }, .{ .{ 10, 20 }, red }, .{ .{ 19, 29 }, red }, .{ .{ 20, 20 }, white } });
    var texts: usize = 0;
    var pictures: usize = 0;
    for (shown.page.tree.nodes.items) |*node| switch (node.kind) {
        .text => texts += 1,
        .image => pictures += 1,
        else => {},
    };
    try testing.expectEqual(1, texts);
    try testing.expectEqual(4, pictures);
}

test "an image takes the place of what is in the element" {
    var images: Images = try .init();
    defer images.deinit();
    var shown = try images.show(start ++ "<style>* { background: none }</style><p style='content: url(red.png)'>old</p><p style='content: url(gone.png); height: 10px; background: blue'></p>" ++
        "<img src=lime.png style='content: url(red.png); width: 20px; display: block'>");
    defer shown.deinit();
    try expectPixels(&shown.framebuffer, &.{ .{ .{ 9, 9 }, red }, .{ .{ 10, 9 }, white }, .{ .{ 50, 15 }, blue }, .{ .{ 19, 39 }, red }, .{ .{ 20, 39 }, white } });
}

test "an image without a size of its own is as large as the box" {
    var images: Images = try .init();
    defer images.deinit();
    var shown = try images.show(start ++ "<p style='width: 40px; height: 30px; background: url(any.svg) no-repeat'></p><p style='width: 40px; height: 30px; background: url(any.svg) no-repeat 0 0 / 10px'>");
    defer shown.deinit();
    try expectPixels(&shown.framebuffer, &.{ .{ .{ 0, 0 }, red }, .{ .{ 39, 29 }, red }, .{ .{ 40, 29 }, white }, .{ .{ 9, 59 }, red }, .{ .{ 10, 59 }, white } });
}
