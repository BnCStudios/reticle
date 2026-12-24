//! Text with a font of simple shapes: "A" is a box from 0.1 to 0.6 of the font
//! size and 0.7 high, with an advance of 0.7.

const std = @import("std");
const font = @import("font");
const render = @import("render");
const testing = std.testing;

const Rgb = [3]u8;

const Fonts = struct {
    library: font.Library,
    files: [2][]u8,

    fn init(self: *Fonts) !void {
        const shapes = try font.synthetic.build(testing.allocator, .{ .capitals = true });
        errdefer testing.allocator.free(shapes);
        const joined = try font.synthetic.build(testing.allocator, .{ .family = "Joined", .weight = 700, .ligature = true, .pair_table = true });
        errdefer testing.allocator.free(joined);
        self.files = .{ shapes, joined };
        self.library = .init(testing.allocator, .{});
        errdefer self.library.deinit();
        for (self.files) |f| try self.library.addBytes(f);
    }

    fn deinit(self: *Fonts) void {
        self.library.deinit();
        for (self.files) |f| testing.allocator.free(f);
    }
};

const Page = struct {
    fonts: Fonts,
    rendered: render.RenderedPage,

    fn init(self: *Page, comptime body: []const u8) !void {
        try self.fonts.init();
        errdefer self.fonts.deinit();
        self.rendered = try paint(testing.allocator, &self.fonts.library, body);
    }

    fn deinit(self: *Page) void {
        self.rendered.deinit();
        self.fonts.deinit();
    }

    fn at(self: *const Page, x: u32, y: u32) Rgb {
        const c = self.rendered.framebuffer.getPixel(x, y);
        return .{ c.r, c.g, c.b };
    }

    fn expectRow(self: *const Page, x: u32, y: u32, expected: []const u8) !void {
        var actual: [64]u8 = undefined;
        for (expected, 0..) |_, i| actual[i] = self.at(x + @as(u32, @intCast(i)), y)[0];
        try testing.expectEqualSlices(u8, expected, actual[0..expected.len]);
    }
};

const style =
    \\<!doctype html><style>html,body{margin:0;background:#fff}div{position:absolute;left:0;top:0;white-space:nowrap;
    \\color:#000;font-family:Shapes;font-size:20px;line-height:20px}</style>
;

fn paint(allocator: std.mem.Allocator, fonts: ?*font.Library, comptime body: []const u8) !render.RenderedPage {
    return render.renderPage(allocator, style ++ body, .{ .viewport_width = 160, .viewport_height = 80, .fonts = fonts });
}

test "text: a glyph stands on its baseline, at a quarter of a pixel" {
    var page: Page = undefined;
    // 16 above and 4 below the baseline fill the line; the box is 14 high.
    try page.init("<div style='left:10px;top:10px'>A</div><div style='left:50.25px;top:10px'>A</div><div style='left:90.1px;top:10.6px'>A</div>");
    defer page.deinit();
    const row = [_]u8{ 255, 255, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 255 };
    for ([_]u32{ 12, 25 }) |y| try page.expectRow(10, y, &row);
    for ([_]u32{ 11, 26 }) |y| try page.expectRow(10, y, &@as([row.len]u8, @splat(255)));
    // One quarter further, with the contrast of black text.
    try page.expectRow(50, 20, &.{ 255, 255, 69, 0, 0, 0, 0, 0, 0, 0, 0, 0, 192, 255 });
    try page.expectRow(90, 12, &@as([row.len]u8, @splat(255)));
    for ([_]u32{ 13, 26 }) |y| try page.expectRow(90, y, &row);
}

test "text: colours are blended as Chrome does it" {
    var page: Page = undefined;
    try page.init(
        \\<div style='width:160px;height:80px;background-color:rgb(60,110,200)'></div>
        \\<div style='left:10.25px;top:0'>A</div>
        \\<div style='left:10.25px;top:20px;color:rgb(255,200,20)'>A</div>
        \\<div style='left:10.25px;top:40px;color:rgba(255,200,20,0.4)'>A</div>
    );
    defer page.deinit();
    const expected = [_][3]Rgb{
        .{ .{ 16, 30, 54 }, .{ 0, 0, 0 }, .{ 45, 82, 150 } },
        .{ .{ 211, 179, 60 }, .{ 255, 200, 20 }, .{ 115, 136, 148 } },
        .{ .{ 120, 138, 144 }, .{ 138, 146, 128 }, .{ 82, 119, 179 } },
    };
    var actual: [3][3]Rgb = undefined;
    for (&actual, [_]u32{ 10, 30, 50 }) |*row, y| row.* = .{ page.at(12, y), page.at(15, y), page.at(22, y) };
    try testing.expectEqualDeep(expected, actual);
}

test "text: layout and painting use the same positions" {
    var page: Page = undefined;
    try page.init("<div id='a' style='font-family:Joined'>AC ABA</div><div id='b' style='left:80px'>AAA</div>");
    defer page.deinit();
    const tree = &page.rendered.page.tree;
    const measurer = page.rendered.page.textMeasurer();
    const run = tree.line_runs.items[0];
    try testing.expectEqualStrings("AC ABA", run.text);
    // Advances of 14, 12, 10 (unknown), 15 for "AB" and 14; "AC" stands 4 closer.
    const expected = [_]f32{ 0, 10, 22, 32, 32, 47, 61 };
    for (expected, 0..) |x, i| try testing.expectApproxEqAbs(x, measurer.clusterX(run.text, i, run.font), 0.001);
    try testing.expectApproxEqAbs(61, run.width, 1.0 / 64.0);
    try testing.expectEqual(3, measurer.clusterBefore(run.text, 46.9, run.font));
    try testing.expectEqual(5, measurer.clusterBefore(run.text, 47.1, run.font));
    // The last letter's box starts 2 after its position.
    try testing.expectEqual(255, page.at(48, 10)[0]);
    try testing.expectEqual(0, page.at(49, 10)[0]);
    // Another font has other widths.
    try testing.expectApproxEqAbs(42, tree.line_runs.items[1].width, 1.0 / 64.0);
    try testing.expect(run.font.id != tree.line_runs.items[1].font.id);
}

test "text: weight and slant choose or imitate a face" {
    var page: Page = undefined;
    try page.init(
        \\<div>A</div>
        \\<div style='left:40px;font-weight:bold'>A</div>
        \\<div style='left:80px;font-style:italic'>A</div>
        \\<div style='left:120px;font-weight:bold;font-family:"Joined"'>AB</div>
    );
    defer page.deinit();
    try testing.expectEqual(255, page.at(12, 10)[0]);
    try testing.expect(page.at(52, 10)[0] < 255);
    // Slanted by a quarter: 14 high, the top is 3.5 further.
    try page.expectRow(80, 3, &.{ 255, 255, 255, 255, 255 });
    try testing.expectEqual(0, page.at(80 + 14, 3)[0]);
    try testing.expectEqual(0, page.at(80 + 3, 15)[0]);
    // The triangle for "AB" is empty at its upper left.
    try testing.expectEqual(255, page.at(123, 4)[0]);
    try testing.expectEqual(0, page.at(128, 14)[0]);
}

test "text: clips, opacity and scaling" {
    var page: Page = undefined;
    try page.init(
        \\<div style='width:8px;height:10px;overflow:hidden'>A</div>
        \\<div style='left:40px;opacity:0.5'>A</div>
        \\<div style='left:80px;transform-origin:0 0;transform:scale(2)'>A</div>
        \\<div style='left:120px;width:20px;height:20px;border-radius:10px;overflow:hidden'>A</div>
    );
    defer page.deinit();
    try page.expectRow(6, 9, &.{ 0, 0, 255, 255 });
    try testing.expectEqual(255, page.at(5, 10)[0]);
    try testing.expectEqual(126, page.at(45, 10)[0]);
    try testing.expectEqual([4]u8{ 255, 0, 0, 255 }, [4]u8{ page.at(83, 20)[0], page.at(84, 20)[0], page.at(103, 20)[0], page.at(104, 20)[0] });
    try testing.expectEqual([2]u8{ 255, 0 }, [2]u8{ page.at(90, 3)[0], page.at(90, 4)[0] });
    try testing.expectEqual(0, page.at(123, 10)[0]);
    const corner = page.at(122, 3)[0];
    try testing.expect(corner > 0 and corner < 255);
}

test "text: what does not fit ends in an ellipsis" {
    var page: Page = undefined;
    // The ellipsis is an unknown character of width 10 here, so it paints nothing.
    try page.init("<div style='width:40px;overflow:hidden;text-overflow:ellipsis'>AAAA</div>");
    defer page.deinit();
    try testing.expectEqual(0, page.at(20, 10)[0]);
    for (28..60) |x| try testing.expectEqual(255, page.at(@intCast(x), 10)[0]);
}

test "text: a password field without a bullet glyph still shows dots" {
    var page: Page = undefined;
    try page.init("<input type=password value='abc' style='position:absolute;left:0;top:0;font-family:Shapes;color:#000;background:#fff;border-width:0'>");
    defer page.deinit();
    const run = for (page.rendered.page.render_list.commands.items) |cmd| {
        if (cmd.kind == .draw_text) break cmd;
    } else return error.NothingDrawn;
    var dark: usize = 0;
    var x: u32 = @intFromFloat(run.rect.x);
    const y: u32 = @intFromFloat(run.baseline - run.font.size * 0.36);
    while (x < 60) : (x += 1) dark += @intFromBool(page.at(x, y)[0] == 0 and page.at(x - 1, y)[0] != 0);
    try testing.expectEqual(3, dark);
}

test "text: small repaints equal a full one and a new font is seen" {
    var fonts: Fonts = undefined;
    try fonts.init();
    defer fonts.deinit();
    const body = "<div style='left:10.3px;top:10px;width:120px;white-space:normal'>AC ABA CAB AAC BBC</div>";
    var before = try paint(testing.allocator, &fonts.library, body);
    defer before.deinit();
    var after = try paint(testing.allocator, &fonts.library, body ++ "<style>div{font-family:Joined}</style>");
    defer after.deinit();
    const seen = try render.diffDisplayLists(testing.allocator, &before.page, &after.page, 160, 80);
    try testing.expect(seen.hasChanges());

    var random: std.Random.DefaultPrng = .init(3);
    var fb: render.Framebuffer = try .init(testing.allocator, 160, 80);
    defer fb.deinit();
    @memcpy(fb.pixels, after.framebuffer.pixels);
    for (0..60) |_| {
        const x0 = random.random().uintLessThan(usize, 151);
        const y0 = random.random().uintLessThan(usize, 73);
        for (y0..y0 + 7) |y| for (x0..x0 + 9) |x| {
            fb.pixels[(y * 160 + x) * 4] ^= 0x55;
        };
        var region: render.DirtyRegion = .{};
        region.addRect(.{ .x0 = @intCast(x0), .y0 = @intCast(y0), .x1 = @intCast(x0 + 9), .y1 = @intCast(y0 + 7) }, .full(160, 80));
        try render.rasterizeDirty(&after.page, &fb, .white, &region);
        errdefer std.debug.print("{d},{d}\n", .{ x0, y0 });
        try testing.expectEqualSlices(u8, after.framebuffer.pixels, fb.pixels);
    }
}

fn renderText(allocator: std.mem.Allocator) !void {
    const bytes = try font.synthetic.build(allocator, .{ .ligature = true, .pair_table = true });
    defer allocator.free(bytes);
    var library: font.Library = .init(allocator, .{});
    defer library.deinit();
    try library.addBytes(bytes);
    var page = try paint(allocator, &library, "<div style='font-family:Shapes;text-shadow:1px 1px 2px red'>ABC A<b>C</b></div><div style='top:30px;width:50px;overflow:hidden;text-overflow:ellipsis;font-family:Shapes'>AAAAA</div>");
    page.deinit();
}

test "text: running out of memory is reported and leaves nothing behind" {
    try testing.checkAllAllocationFailures(testing.allocator, renderText, .{});
}

test "text: a page is not laid out with widths that lack a font" {
    const bytes = try font.synthetic.build(testing.allocator, .{});
    defer testing.allocator.free(bytes);
    var failures: usize = 0;
    while (true) : (failures += 1) {
        // Only the fonts run out of memory, so nothing else reports it.
        var failing: std.testing.FailingAllocator = .init(testing.allocator, .{ .fail_index = failures });
        var library: font.Library = .init(failing.allocator(), .{});
        defer library.deinit();
        library.addBytes(bytes) catch continue;
        var page = render.buildPage(testing.allocator, style ++ "<div>ABC</div>", .{ .fonts = &library }) catch |err| {
            try testing.expectEqual(error.OutOfMemory, err);
            continue;
        };
        page.deinit();
        try testing.expect(!failing.has_induced_failure);
        break;
    }
    try testing.expect(failures > 2);
}

test "text: a font change that keeps every width is repainted" {
    var fonts: Fonts = undefined;
    try fonts.init();
    defer fonts.deinit();
    var before = try paint(testing.allocator, &fonts.library, "<div>AAA</div>");
    defer before.deinit();
    var after = try paint(testing.allocator, &fonts.library, "<div style='font-style:italic'>AAA</div>");
    defer after.deinit();
    const seen = try render.diffDisplayLists(testing.allocator, &before.page, &after.page, 160, 80);
    try render.rasterizeDirty(&after.page, &before.framebuffer, .white, &seen.dirty);
    try testing.expectEqualSlices(u8, after.framebuffer.pixels, before.framebuffer.pixels);
}

test "text: a library without a usable font behaves like none" {
    var library: font.Library = .init(testing.allocator, .{});
    defer library.deinit();
    const body = "<div style='width:50px;overflow:hidden;text-overflow:ellipsis'>ABCDEFGHI</div>";
    var none = try paint(testing.allocator, null, body);
    defer none.deinit();
    var empty = try paint(testing.allocator, &library, body);
    defer empty.deinit();
    const without = none.page.textMeasurer();
    const measurer = empty.page.textMeasurer();
    const text = "AB\u{2022}CD";
    try testing.expectEqual(measurer.measure(text, .{}).width, measurer.clusterX(text, text.len, .{}));
    // Where words break and where a caret stands.
    for ([_]f32{ -1, 0, 9, 10, 25, 47, 48, 99 }) |x| try testing.expectEqual(without.clusterBefore(text, x, .{}), measurer.clusterBefore(text, x, .{}));
    try testing.expectEqualSlices(u8, none.framebuffer.pixels, empty.framebuffer.pixels);
}

test "text: another font library is repainted, even at the same address" {
    // The first has bold letters, the second makes them as wide ones bolder.
    const bold = try font.synthetic.build(testing.allocator, .{ .weight = 700 });
    defer testing.allocator.free(bold);
    const normal = try font.synthetic.build(testing.allocator, .{});
    defer testing.allocator.free(normal);
    const body = "<div style='font-weight:bold'>AB</div>";
    var library: font.Library = .init(testing.allocator, .{});
    library.addBytes(bold) catch |err| {
        library.deinit();
        return err;
    };
    var before = paint(testing.allocator, &library, body) catch |err| {
        library.deinit();
        return err;
    };
    defer before.deinit();
    library.deinit();
    library = .init(testing.allocator, .{});
    defer library.deinit();
    try library.addBytes(normal);
    var after = try paint(testing.allocator, &library, body);
    defer after.deinit();
    try testing.expectEqualDeep(before.page.tree.line_runs.items[0], after.page.tree.line_runs.items[0]);
    try testing.expect(!std.mem.eql(u8, after.framebuffer.pixels, before.framebuffer.pixels));
    const seen = try render.diffDisplayLists(testing.allocator, &before.page, &after.page, 160, 80);
    try render.rasterizeDirty(&after.page, &before.framebuffer, .white, &seen.dirty);
    try testing.expectEqualSlices(u8, after.framebuffer.pixels, before.framebuffer.pixels);
}

test "text: only the bullets of a text are drawn as dots" {
    var fonts: Fonts = undefined;
    try fonts.init();
    defer fonts.deinit();
    // The bullets are 10 wide; between them A is a box from 12 to 22.
    // The font has no x either, and that stays its empty box.
    var page = try paint(testing.allocator, &fonts.library, "<div>\u{2022}A\u{2022}x</div>");
    defer page.deinit();
    const middle: u32 = 16 - 7;
    var starts: [4]u32 = @splat(0);
    var count: usize = 0;
    var last: u8 = 255;
    for (0..60) |x| {
        const c = page.framebuffer.getPixel(@intCast(x), middle).r;
        if (c == 0 and last != 0) {
            starts[count] = @intCast(x);
            count += 1;
        }
        last = c;
    }
    try testing.expectEqual(3, count);
    // A is a filled box to its top; the dots are not that high.
    for (0..60) |x| {
        const expected: u8 = if (x >= 12 and x < 22) 0 else 255;
        try testing.expectEqual(expected, page.framebuffer.getPixel(@intCast(x), 3).r);
    }
}

test "text: a text that starts with a bullet keeps its letters and its ellipsis" {
    const bytes = try font.synthetic.build(testing.allocator, .{ .ellipsis = true });
    defer testing.allocator.free(bytes);
    var library: font.Library = .init(testing.allocator, .{});
    defer library.deinit();
    try library.addBytes(bytes);
    var page = try paint(testing.allocator, &library, "<div style='width:40px;overflow:hidden;text-overflow:ellipsis'>\u{2022}AAAA</div>");
    defer page.deinit();
    // The bullet and A end at 24; the ellipsis is a box like A here, from 26 to 36.
    for (0..40) |x| {
        const expected: u8 = if ((x >= 12 and x < 22) or (x >= 26 and x < 36)) 0 else 255;
        try testing.expectEqual(expected, page.framebuffer.getPixel(@intCast(x), 3).r);
    }
}

test "text: letters of a font that the page did not name stand on whole pixels" {
    const bytes = try font.synthetic.build(testing.allocator, .{ .capitals = true });
    defer testing.allocator.free(bytes);
    var library: font.Library = .init(testing.allocator, .{ .families = .{ .whole_pixels = true } });
    defer library.deinit();
    try library.addBytes(bytes);
    var page = try paint(testing.allocator, &library, "<div style='left:10.25px;font-family:Nowhere'>A</div><div style='left:50.6px;font-family:Nowhere'>A</div>");
    defer page.deinit();
    for (0..80) |x| {
        const dark = (x >= 12 and x < 22) or (x >= 53 and x < 63);
        try testing.expectEqual(@as(u8, if (dark) 0 else 255), page.framebuffer.getPixel(@intCast(x), 10).r);
    }
}
