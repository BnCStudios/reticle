//! Format probing, decoding by content and `data:` URIs.

const std = @import("std");
const media = @import("root.zig");
const image = @import("image.zig");
const surface = @import("surface.zig");
const support = @import("test_support.zig");
const fixtures = @import("jpeg_fixtures.zig");

const t = std.testing;
const expectRgbaClose = @import("jpeg_tests.zig").expectRgbaClose;

test "probeHeader sniffs JPEG SOF0/SOF2, GIF87a/GIF89a, and WebP VP8/VP8L/VP8X" {
    const jpeg_sof0 = [_]u8{
        0xff, 0xd8,
        0xff, 0xe0,
        0x00, 0x06,
        'J',  'F',
        'I',  'F',
        0xff, 0xff,
        0xc0, 0x00,
        0x0b, 0x08,
        0x01, 0xe0,
        0x02, 0x80,
        0x03, 0x01,
        0x11, 0x00,
    };
    const j0 = try media.probeHeader(&jpeg_sof0);
    try t.expectEqual(media.Format.jpeg, j0.format);
    try t.expectEqual(@as(u32, 640), j0.width);
    try t.expectEqual(@as(u32, 480), j0.height);

    const jpeg_sof2 = [_]u8{
        0xff, 0xd8,
        0xff, 0xd0,
        0xff, 0xc2,
        0x00, 0x0b,
        0x08, 0x04,
        0x38, 0x07,
        0x80, 0x03,
        0x01, 0x11,
        0x00,
    };
    const j2 = try media.probeHeader(&jpeg_sof2);
    try t.expectEqual(media.Format.jpeg, j2.format);
    try t.expectEqual(@as(u32, 1920), j2.width);
    try t.expectEqual(@as(u32, 1080), j2.height);

    const gif89 = [_]u8{ 'G', 'I', 'F', '8', '9', 'a', 0x40, 0x01, 0xf0, 0x00 };
    const g = try media.probeHeader(&gif89);
    try t.expectEqual(media.Format.gif, g.format);
    try t.expectEqual(@as(u32, 320), g.width);
    try t.expectEqual(@as(u32, 240), g.height);

    const webp_vp8 = [_]u8{
        'R',  'I',  'F',  'F',  0x1e, 0x00, 0x00, 0x00,
        'W',  'E',  'B',  'P',  'V',  'P',  '8',  ' ',
        0x0a, 0x00, 0x00, 0x00, 0x10, 0x00, 0x00, 0x9d,
        0x01, 0x2a, 0x20, 0x03, 0x58, 0x02,
    };
    const w_vp8 = try media.probeHeader(&webp_vp8);
    try t.expectEqual(media.Format.webp, w_vp8.format);
    try t.expectEqual(@as(u32, 800), w_vp8.width);
    try t.expectEqual(@as(u32, 600), w_vp8.height);

    const vp8l_bits: u32 = (127) | (@as(u32, 63) << 14);
    var webp_vp8l = [_]u8{
        'R',  'I',  'F',  'F',  0x15, 0x00, 0x00, 0x00,
        'W',  'E',  'B',  'P',  'V',  'P',  '8',  'L',
        0x05, 0x00, 0x00, 0x00, 0x2f, 0x00, 0x00, 0x00,
        0x00,
    };
    std.mem.writeInt(u32, webp_vp8l[21..25], vp8l_bits, .little);
    const w_vp8l = try media.probeHeader(&webp_vp8l);
    try t.expectEqual(media.Format.webp, w_vp8l.format);
    try t.expectEqual(@as(u32, 128), w_vp8l.width);
    try t.expectEqual(@as(u32, 64), w_vp8l.height);

    const webp_vp8x = [_]u8{
        'R',  'I',  'F',  'F',  0x1e, 0x00, 0x00, 0x00,
        'W',  'E',  'B',  'P',  'V',  'P',  '8',  'X',
        0x0a, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
        0xff, 0x03, 0x00, 0xff, 0x01, 0x00,
    };
    const w_vp8x = try media.probeHeader(&webp_vp8x);
    try t.expectEqual(media.Format.webp, w_vp8x.format);
    try t.expectEqual(@as(u32, 1024), w_vp8x.width);
    try t.expectEqual(@as(u32, 512), w_vp8x.height);

    try t.expectError(error.TruncatedHeader, media.probeHeader(&.{ 0x89, 'P' }));
    try t.expectError(error.UnsupportedFormat, media.probeHeader("NOT_AN_IMAGE"));
    try t.expectError(error.InvalidDimensions, media.probeHeader(&.{ 'G', 'I', 'F', '8', '7', 'a', 0, 0, 10, 0 }));
}

test "probeHeader counts the JPEG frame header against the default marker limit" {
    const comment = "\xff\xfe\x00\x02";
    var jpeg: std.ArrayList(u8) = .empty;
    defer jpeg.deinit(t.allocator);
    try jpeg.appendSlice(t.allocator, "\xff\xd8");
    for (1..(media.Limits{}).max_chunks) |_| try jpeg.appendSlice(t.allocator, comment);
    try jpeg.appendSlice(t.allocator, "\xff\xc0\x00\x0b\x08\x00\x01\x00\x01\x01\x01\x11\x00");
    try t.expectEqual(media.Format.jpeg, (try media.probeHeader(jpeg.items)).format);

    try jpeg.insertSlice(t.allocator, 2, comment);
    try t.expectError(error.InvalidHeader, media.probeHeader(jpeg.items));
}

test "decodeImage auto-sniffs PNG and JPEG and rejects unknown or truncated inputs" {
    const png_bytes = support.checker_png;

    var png_surf = try media.decodeImage(t.allocator, &png_bytes, .{});
    defer png_surf.deinit(t.allocator);
    try t.expectEqual(@as(u32, 8), png_surf.width);
    try t.expectEqual(@as(u32, 8), png_surf.height);
    try t.expectEqual([4]u8{ 0xde, 0xad, 0xbe, 0xff }, png_surf.pixelAt(0, 0));

    var jpeg_surf = try media.decodeImage(t.allocator, fixtures.jpeg_444_13x9.jpeg, .{});
    defer jpeg_surf.deinit(t.allocator);
    try t.expectEqual(@as(u32, 13), jpeg_surf.width);
    try t.expectEqual(@as(u32, 9), jpeg_surf.height);
    try expectRgbaClose(jpeg_surf.pixels, fixtures.jpeg_444_13x9.ref_rgba, 3);

    try t.expectError(error.TruncatedInput, media.decodeImage(t.allocator, &.{}, .{}));
    try t.expectError(error.MissingImageData, media.decodeImage(t.allocator, &.{ 0xff, 0xd8 }, .{}));
    try t.expectError(error.TruncatedInput, media.decodeImage(t.allocator, "GIF89a\x01\x00\x01\x00", .{}));
    try t.expectError(error.InvalidWebp, media.decodeImage(t.allocator, "RIFF\x00\x00\x00\x00WEBP", .{}));
    try t.expectError(error.UnsupportedFormat, media.decodeImage(t.allocator, "RIFF\x04\x00\x00\x00WAVE", .{}));
}

test "decodeImage, probeHeader and data URIs agree on GIF87a, GIF89a and WebP" {
    const cases = [_]struct { mime: []const u8, format: media.Format, base64: []const u8, second: [4]u8 }{
        .{ .mime = "image/gif", .format = .gif, .base64 = "R0lGODdhAgABAIAAAP8AAAAA/ywAAAAAAgABAAACAkQKADs=", .second = .{ 0, 0, 255, 255 } },
        .{ .mime = "IMAGE/GIF", .format = .gif, .base64 = "R0lGODlhAgABAIAAAP8AAAAA/yH5BAEAAAEALAAAAAACAAEAAAICRAoAOw==", .second = .{ 0, 0, 0, 0 } },
        .{ .mime = "image/webp", .format = .webp, .base64 = "UklGRjAAAABXRUJQVlA4TCMAAAAvAUAAEB8gEEjaH3qN+Z8IgUCKQxvmYEMHKAkQAEUZieh/DAA=", .second = .{ 255, 0, 17, 164 } },
    };
    for (cases) |case| {
        const decoder = std.base64.standard.Decoder;
        var buf: [64]u8 = undefined;
        const bytes = buf[0..try decoder.calcSizeForSlice(case.base64)];
        try decoder.decode(bytes, case.base64);
        const header = try media.probeHeader(bytes);
        try t.expectEqual(case.format, header.format);
        var decoded = try media.decodeImage(t.allocator, bytes, .{});
        defer decoded.deinit(t.allocator);
        try t.expectEqual(header.width, decoded.width);
        try t.expectEqual(header.height, decoded.height);
        try t.expectEqual(case.second, decoded.pixelAt(1, 0));
        const uri = try std.fmt.allocPrint(t.allocator, "data:{s};base64,{s}", .{ case.mime, case.base64 });
        defer t.allocator.free(uri);
        var from_uri = try image.decodeDataUriWithAlpha(t.allocator, uri, .{}, .premultiplied);
        defer from_uri.deinit(t.allocator);
        decoded.toPremultipliedInPlace();
        try t.expectEqualSlices(u8, decoded.pixels, from_uri.pixels);
    }
    const mismatch = "data:image/webp;base64," ++ cases[0].base64;
    try t.expectError(error.InvalidSignature, media.decodeDataUri(t.allocator, mismatch, .{}));
}

test "decodeDataUri decodes base64 PNG and JPEG and enforces MIME, base64, and size bounds" {
    const png_bytes = support.checker_png;

    const png_b64_len = std.base64.standard.Encoder.calcSize(png_bytes.len);
    const png_b64 = try t.allocator.alloc(u8, png_b64_len);
    defer t.allocator.free(png_b64);
    _ = std.base64.standard.Encoder.encode(png_b64, &png_bytes);

    const png_uri = try std.fmt.allocPrint(t.allocator, "data:image/png;base64,{s}", .{png_b64});
    defer t.allocator.free(png_uri);
    var png_surf = try media.decodeDataUri(t.allocator, png_uri, .{});
    defer png_surf.deinit(t.allocator);
    try t.expectEqual(@as(u32, 8), png_surf.width);
    try t.expectEqual([4]u8{ 0xde, 0xad, 0xbe, 0xff }, png_surf.pixelAt(0, 0));

    const jpg = fixtures.jpeg_gray_9x7;
    const jpg_b64_len = std.base64.standard.Encoder.calcSize(jpg.jpeg.len);
    const jpg_b64 = try t.allocator.alloc(u8, jpg_b64_len);
    defer t.allocator.free(jpg_b64);
    _ = std.base64.standard.Encoder.encode(jpg_b64, jpg.jpeg);

    // Case-insensitive scheme/media type + embedded whitespace in base64 payload.
    const jpg_uri = try std.fmt.allocPrint(t.allocator, "DATA:IMAGE/JPEG;BASE64, {s}\r\n{s} ", .{ jpg_b64[0..16], jpg_b64[16..] });
    defer t.allocator.free(jpg_uri);
    var jpg_surf = try media.decodeDataUri(t.allocator, jpg_uri, .{});
    defer jpg_surf.deinit(t.allocator);
    try t.expectEqual(jpg.width, jpg_surf.width);
    try t.expectEqual(jpg.height, jpg_surf.height);
    try expectRgbaClose(jpg_surf.pixels, jpg.ref_rgba, 3);

    // MIME mismatch: JPEG bytes declared as image/png.
    const mismatch_uri = try std.fmt.allocPrint(t.allocator, "data:image/png;base64,{s}", .{jpg_b64});
    defer t.allocator.free(mismatch_uri);
    try t.expectError(error.InvalidSignature, media.decodeDataUri(t.allocator, mismatch_uri, .{}));

    // MIME mismatch: PNG bytes declared as image/jpeg.
    const mismatch_uri2 = try std.fmt.allocPrint(t.allocator, "data:image/jpeg;base64,{s}", .{png_b64});
    defer t.allocator.free(mismatch_uri2);
    try t.expectError(error.InvalidSignature, media.decodeDataUri(t.allocator, mismatch_uri2, .{}));

    // Bound enforcement before decoding/allocating.
    try t.expectError(error.InputTooLarge, media.decodeDataUri(t.allocator, jpg_uri, .{ .max_compressed_bytes = 64 }));

    // Invalid URI / non-base64 / unsupported MIME / bad base64.
    try t.expectError(error.InvalidDataUri, media.decodeDataUri(t.allocator, "https://example.com/a.png", .{}));
    try t.expectError(error.InvalidDataUri, media.decodeDataUri(t.allocator, "data:image/png;base64", .{}));
    try t.expectError(error.UnsupportedDataUri, media.decodeDataUri(t.allocator, "data:image/png,rawbytes", .{}));
    try t.expectError(error.UnsupportedDataUri, media.decodeDataUri(t.allocator, "data:text/plain;base64,SGVsbG8=", .{}));
    try t.expectError(error.InvalidBase64, media.decodeDataUri(t.allocator, "data:image/png;base64,!!!invalid!!!", .{}));
    try t.expectError(error.InvalidBase64, media.decodeDataUri(t.allocator, "data:image/png;base64,ABC", .{}));
}

test "probeHeader on every prefix of a file errors or agrees with the whole" {
    for ([_][]const u8{ &support.checker_png, fixtures.jpeg_420_17x13.jpeg }) |file| {
        const whole = try media.probeHeader(file);
        for (0..file.len) |cut| {
            if (media.probeHeader(file[0..cut])) |header| {
                try t.expectEqual(whole, header);
            } else |_| {}
        }
    }
}

test "decodeImageWithAlpha and data URIs premultiply when asked" {
    var straight = try media.decodeImage(t.allocator, &support.checker_png, .{});
    defer straight.deinit(t.allocator);
    straight.toPremultipliedInPlace();

    var premul = try image.decodeImageWithAlpha(t.allocator, &support.checker_png, .{}, .premultiplied);
    defer premul.deinit(t.allocator);
    try t.expectEqual(media.AlphaMode.premultiplied, premul.alpha_mode);
    try t.expectEqualSlices(u8, straight.pixels, premul.pixels);

    var b64: [std.base64.standard.Encoder.calcSize(support.checker_png.len)]u8 = undefined;
    _ = std.base64.standard.Encoder.encode(&b64, &support.checker_png);
    const uri = try std.fmt.allocPrint(t.allocator, "data:image/png;base64,{s}", .{&b64});
    defer t.allocator.free(uri);
    var from_uri = try image.decodeDataUriWithAlpha(t.allocator, uri, .{}, .premultiplied);
    defer from_uri.deinit(t.allocator);
    try t.expectEqualSlices(u8, premul.pixels, from_uri.pixels);
}

test "premultiplying rounds to nearest and leaves opaque pixels alone" {
    const premul = surface.premulChannel;
    for (0..256) |c| {
        const channel: u8 = @intCast(c);
        try t.expectEqual(channel, premul(channel, 255));
        try t.expectEqual(0, premul(channel, 0));
        try t.expectEqual(@as(u8, @intCast((c * 128 + 127) / 255)), premul(channel, 128));
    }
}

test "decodeDataUri refuses an oversized payload before allocating, padding included" {
    const no_memory = t.failing_allocator;
    const three: media.Limits = .{ .max_compressed_bytes = 3 };
    // Four bytes in the space that six could fill.
    for ([_][]const u8{
        "data:image/png;base64,AQIDBA==",
        "data:image/png;base64, AQID\r\nBA=\t= ",
        "data:image/png;base64,AQIDBAU=",
        "data:image/png;base64,AQIDBAUG",
    }) |uri| {
        try t.expectError(error.InputTooLarge, media.decodeDataUri(no_memory, uri, three));
    }
    // A payload of exactly the limit gets as far as allocating.
    for ([_]struct { []const u8, usize }{
        .{ "data:image/png;base64,AQID", 3 },
        .{ "data:image/png;base64,AQIDBA==", 4 },
        .{ "data:image/png;base64,AQIDBAU=", 5 },
    }) |case| {
        const exact: media.Limits = .{ .max_compressed_bytes = case[1] };
        try t.expectError(error.OutOfMemory, media.decodeDataUri(no_memory, case[0], exact));
        const less: media.Limits = .{ .max_compressed_bytes = case[1] - 1 };
        try t.expectError(error.InputTooLarge, media.decodeDataUri(no_memory, case[0], less));
    }
    // A length that is no multiple of four is refused without allocating too.
    try t.expectError(error.InvalidBase64, media.decodeDataUri(no_memory, "data:image/png;base64,ABC", .{}));
}

test "pixelAt outside of the image is transparent, not a pixel of another row" {
    var pixels = [_]u8{ 1, 2, 3, 255, 1, 2, 3, 255, 4, 5, 6, 255, 4, 5, 6, 255 };
    const picture: surface.RgbaSurface = .{ .width = 2, .height = 2, .alpha_mode = .straight, .pixels = &pixels };
    try std.testing.expectEqual([4]u8{ 1, 2, 3, 255 }, picture.pixelAt(1, 0));
    try std.testing.expectEqual([4]u8{ 4, 5, 6, 255 }, picture.pixelAt(0, 1));
    const max = std.math.maxInt(u32);
    for ([_][2]u32{ .{ 2, 0 }, .{ 0, 2 }, .{ max, max } }) |at| {
        try std.testing.expectEqual([4]u8{ 0, 0, 0, 0 }, picture.pixelAt(at[0], at[1]));
    }
}
