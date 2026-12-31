const std = @import("std");
const render = @import("render");

const testing = std.testing;

fn take(rest: *[]const u8, n: usize) []const u8 {
    defer rest.* = rest.*[n..];
    return rest.*[0..n];
}

/// The data of the next chunk, whose checksum is worked out byte by byte.
fn chunk(rest: *[]const u8, name: []const u8) ![]const u8 {
    const len = std.mem.readInt(u32, take(rest, 4)[0..4], .big);
    const covered = take(rest, 4 + len);
    try testing.expectEqualStrings(name, covered[0..4]);
    try testing.expectEqual(std.hash.Crc32.hash(covered), std.mem.readInt(u32, take(rest, 4)[0..4], .big));
    return covered[4..];
}

fn expectStored(width: u32, height: u32) !void {
    const gpa = testing.allocator;
    const pixels = try gpa.alloc(u8, @as(usize, width) * height * 4);
    defer gpa.free(pixels);
    var random: std.Random.DefaultPrng = .init(width);
    random.random().bytes(pixels);
    // Checksums overflow first where every byte is large.
    if (width % 2 == 0) @memset(pixels, 0xff);
    const file = try render.picture.encodeStored(gpa, width, height, pixels);
    defer gpa.free(file);

    var rest: []const u8 = file;
    try testing.expectEqualStrings("\x89PNG\r\n\x1a\n", take(&rest, 8));
    const header = try chunk(&rest, "IHDR");
    try testing.expectEqual(width, std.mem.readInt(u32, header[0..4], .big));
    try testing.expectEqual(height, std.mem.readInt(u32, header[4..8], .big));
    try testing.expectEqualSlices(u8, &.{ 8, 6, 0, 0, 0 }, header[8..]);

    var zlib = try chunk(&rest, "IDAT");
    try testing.expectEqualSlices(u8, &.{ 0x78, 0x01 }, take(&zlib, 2));
    var raw: std.ArrayList(u8) = .empty;
    defer raw.deinit(gpa);
    while (true) {
        const final = take(&zlib, 1)[0];
        const len = std.mem.readInt(u16, take(&zlib, 2)[0..2], .little);
        try testing.expectEqual(~len, std.mem.readInt(u16, take(&zlib, 2)[0..2], .little));
        try raw.appendSlice(gpa, take(&zlib, len));
        if (final == 1) break;
        // Only the last block may be short.
        try testing.expectEqual(65535, len);
    }
    var s1: u32 = 1;
    var s2: u32 = 0;
    for (raw.items) |byte| {
        s1 = (s1 + byte) % 65521;
        s2 = (s2 + s1) % 65521;
    }
    try testing.expectEqual(s2 << 16 | s1, std.mem.readInt(u32, take(&zlib, 4)[0..4], .big));
    try testing.expectEqual(0, zlib.len);

    const row = @as(usize, width) * 4;
    try testing.expectEqual((row + 1) * height, raw.items.len);
    for (0..height) |y| {
        const line = raw.items[y * (row + 1) ..][0 .. row + 1];
        try testing.expectEqual(0, line[0]);
        try testing.expectEqualSlices(u8, pixels[y * row ..][0..row], line[1..]);
    }
    try testing.expectEqual(0, (try chunk(&rest, "IEND")).len);
    try testing.expectEqual(0, rest.len);
}

test "stored PNG blocks and their checksums" {
    try expectStored(1, 1);
    try expectStored(3, 5);
    // One block exactly full, then one row more.
    try expectStored(321, 51);
    try expectStored(321, 52);
    try expectStored(320, 240);
    // A row that is longer than a block.
    try expectStored(4096, 9);
}

test "a PNG that cannot be made leaves nothing behind" {
    const pixels: [16]u8 = @splat(7);
    try testing.expectError(error.InvalidDimensions, render.encodePng(testing.allocator, 0, 1, &pixels));
    try testing.expectError(error.InvalidDimensions, render.encodePng(testing.allocator, 16385, 1, &pixels));
    try testing.expectError(error.BufferTooSmall, render.encodePng(testing.allocator, 5, 1, &pixels));
    try testing.expectError(error.OutOfMemory, render.encodePng(testing.failing_allocator, 2, 2, &pixels));
}

fn expectRoundTrip(width: u32, height: u32, pixels: []const u8) !usize {
    const gpa = testing.allocator;
    const png = try render.encodePng(gpa, width, height, pixels);
    defer gpa.free(png);
    var decoded = try @import("media").png.decode(gpa, png, .{ .max_width = 16384 }, .straight);
    defer decoded.deinit(gpa);
    try testing.expectEqual(width, decoded.width);
    try testing.expectEqual(height, decoded.height);
    try testing.expectEqualSlices(u8, pixels, decoded.pixels);

    // The media decoder checks chunk CRCs but ignores the zlib checksum.
    // Verify it over the filtered rows regardless of the DEFLATE block type.
    var rest: []const u8 = png[8..];
    _ = try chunk(&rest, "IHDR");
    var input: std.Io.Reader = .fixed(try chunk(&rest, "IDAT"));
    var inflater: std.compress.flate.Decompress = .init(&input, .zlib, &.{});
    const raw = try gpa.alloc(u8, pixels.len + height + 1);
    defer gpa.free(raw);
    var rows: std.Io.Writer = .fixed(raw);
    try testing.expectEqual(pixels.len + height, try inflater.reader.streamRemaining(&rows));
    var sum: std.hash.Adler32 = .{};
    sum.update(rows.buffered());
    try testing.expectEqual(sum.adler, inflater.container_metadata.zlib.adler);
    return png.len;
}

test "PNG round trip for flat, changing and noisy rows including alpha" {
    const gpa = testing.allocator;
    const pixels = try gpa.alloc(u8, 1280 * 720 * 4);
    defer gpa.free(pixels);
    @memset(pixels, 255);
    try testing.expect(try expectRoundTrip(1280, 720, pixels) < pixels.len / 20);
    var random: std.Random.DefaultPrng = .init(21);
    for ([_]u32{ 1, 2, 3, 4, 63, 64, 65, 128, 129, 130, 257, 258, 259, 512, 16384 }) |width| {
        const row = width * 4;
        const part = pixels[0 .. row * 9];
        @memset(part, 0);
        random.random().bytes(part[row .. row * 2]);
        @memcpy(part[row * 2 .. row * 3], part[row .. row * 2]);
        @memset(part[row * 5 ..], 255);
        part[part.len - 1] = 3;
        _ = try expectRoundTrip(width, 9, part);
    }
    random.random().bytes(pixels[0 .. 321 * 52 * 4]);
    try testing.expect(try expectRoundTrip(321, 52, pixels[0 .. 321 * 52 * 4]) <= 321 * 52 * 4 + 200);
}

test "a large gradient pays for work separately from its pixels" {
    const red = "<stop offset='0%' stop-color='red'/>";
    const five = red ++ red ++ red ++ red ++ red;
    const html = "<body style='margin:0'><svg width='1024' height='1024'><defs><linearGradient id='g'>" ++
        five ++ five ++ five ++
        "<stop offset='100%' stop-color='blue'/></linearGradient></defs><rect width='1024' height='1024' fill='url(#g)'/></svg>";
    var shown = try render.renderPage(testing.allocator, html, .{ .viewport_width = 1024, .viewport_height = 1024 });
    defer shown.deinit();
    try testing.expectEqual(1024 * 1024 * 4, shown.page.image_bytes);
    const center = (512 * 1024 + 512) * 4;
    const color = shown.framebuffer.pixels[center..][0..4];
    try testing.expect(color[0] > 90 and color[2] > 90 and color[1] == 0 and color[3] == 255);
}

test "inline SVGs share the page loader with deferred pictures" {
    const Lazy = struct {
        fn load(ctx: *anyopaque, handle: *anyopaque) error{OutOfMemory}!?render.Pixels {
            const asked: *bool = @ptrCast(ctx);
            asked.* = true;
            const color: *[4]u8 = @ptrCast(handle);
            return .{ .width = 1, .height = 1, .bytes = color };
        }
    };
    var asked = false;
    var green = [4]u8{ 0, 255, 0, 255 };
    const svg = "<svg width='1' height='1'><rect width='1' height='1'/></svg>";
    const html = "<body style='margin:0'><img x-picture=0 style='display:block;width:4px;height:4px'>" ++ svg ++ svg;
    const item: render.Picture = .{ .later = .{ .width = 1, .height = 1, .picture = .{ .handle = &green, .hash = 1 } } };
    var shown = try render.renderPage(testing.allocator, html, .{
        .viewport_width = 40,
        .viewport_height = 40,
        .pictures = .{ .attribute = "x-picture", .items = &.{item}, .loader = .{ .ctx = &asked, .load = Lazy.load } },
    });
    defer shown.deinit();
    try testing.expect(asked);
    try testing.expectEqual(8, shown.page.image_bytes);
    try testing.expectEqualSlices(u8, &green, shown.framebuffer.pixels[0..4]);
}

test "failed SVG attempts consume image slots before another parse" {
    const loop = "<svg width='120' height='60'><use id='a' href='#a'/></svg>";
    var page = try render.buildPage(testing.allocator, "<img src='loop.svg'><img src='loop.svg'><img src='ok.svg'>", .{
        .max_images = 1,
        .resources = &.{ .{ .url = "loop.svg", .bytes = loop }, .{ .url = "ok.svg", .bytes = "<svg width='1' height='1'/>" } },
    });
    defer page.deinit();
    try testing.expectEqual(1, page.failed_images);
    try testing.expectEqual(0, page.images.items.len);
}

test "preloaded images share the remaining page budget with decoder scratch" {
    const png = try @import("test_support.zig").makeChecker2x2Png(testing.allocator);
    defer testing.allocator.free(png);
    const info = try @import("media").png.inspect(png, .{});
    const small = try render.encodePng(testing.allocator, 1, 1, &.{ 1, 2, 3, 255 });
    defer testing.allocator.free(small);
    // The second checker would fit without its scratch. Its refusal leaves
    // enough room to decode the smaller picture.
    var page = try render.buildPage(testing.allocator, "<img src=a><img src=b><img src=c>", .{
        .resources = &.{ .{ .url = "a", .bytes = png }, .{ .url = "b", .bytes = png }, .{ .url = "c", .bytes = small } },
        .max_image_bytes = info.idat_len + info.scratch_raw_len + info.rgba_len,
    });
    defer page.deinit();
    try testing.expectEqual(1, page.failed_images);
    try testing.expectEqual(2, page.images.items.len);
    try testing.expectEqual(20, page.image_bytes);
    try testing.expectEqualSlices(u8, &.{ 1, 2, 3, 255 }, page.images.items[1].pixels);
}

test "data backgrounds remember failures and share pixels even at the image limit" {
    const uri = try @import("test_support.zig").makeSolidPngDataUri(testing.allocator, 1, 2, 3, 255);
    defer testing.allocator.free(uri);
    // Different computed styles force separate background lookups.
    const html = try std.fmt.allocPrint(testing.allocator, "<style>p{{background-image:url(data:image/png;base64,AAAA)}}div{{background-image:url({s})}}</style>" ++
        "<p></p><p style='width:2px'></p><div id=a></div><div id=b style='width:3px'></div>", .{uri});
    defer testing.allocator.free(html);
    var page = try render.buildPage(testing.allocator, html, .{ .max_images = 2 });
    defer page.deinit();
    try testing.expectEqual(1, page.failed_images);
    try testing.expectEqual(1, page.images.items.len);
    for ([_][]const u8{ "a", "b" }) |id| {
        const extra = page.nodeExtra(page.findLayoutNodeById(id).?).?;
        try testing.expectEqual(1, extra.bg_image.image_id);
    }
}

test "a parsed SVG keeps its natural size after a raster failure" {
    const svg = "<svg width='120' height='60'><use id='a' href='#a'/></svg>";
    var page = try render.buildPage(testing.allocator, "<img id='picture' src='loop.svg'>", .{
        .resources = &.{.{ .url = "loop.svg", .bytes = svg }},
    });
    defer page.deinit();
    const id = page.findLayoutNodeById("picture") orelse return error.MissingPicture;
    const rect = page.tree.nodes.items[id].geom.content;
    try testing.expectEqual(120, rect.w);
    try testing.expectEqual(60, rect.h);
    try testing.expectEqual(0, page.image_bytes);
}
