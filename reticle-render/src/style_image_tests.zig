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

/// `red.png` and `lime.png` are 10 by 10 pixels, and `mixed.png` has every kind of pixel.
const Images = struct {
    list: [4]render.ResourceEntry,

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
