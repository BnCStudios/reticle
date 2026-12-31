//! Synthetic RGBA patterns encoded once with a reference WebP encoder.
//! The fixtures and expected samples are self-contained.
const std = @import("std");
const media = @import("root.zig");
const t = std.testing;

const lossless = "\x52\x49\x46\x46\x30\x00\x00\x00\x57\x45\x42\x50\x56\x50\x38\x4c\x23\x00\x00\x00\x2f\x01\x40\x00\x10\x1f\x20\x10\x48\xda\x1f\x7a" ++
    "\x8d\xf9\x9f\x08\x81\x40\x8a\x43\x1b\xe6\x60\x43\x07\x28\x09\x10\x00\x45\x19\x89\xe8\x7f\x0c\x00";

const gray = "\x52\x49\x46\x46\x24\x00\x00\x00\x57\x45\x42\x50\x56\x50\x38\x20\x18\x00\x00\x00\x50\x01\x00\x9d\x01\x2a\x03\x00\x02\x00\x01\x40" ++
    "\x26\x25\xa4\x00\x04\x74\x00\x00\xe4\x40\x00\x00";

const ramp = "\x52\x49\x46\x46\x64\x00\x00\x00\x57\x45\x42\x50\x56\x50\x38\x20\x58\x00\x00\x00\x10\x04\x00\x9d\x01\x2a\x11\x00\x11\x00\x3e\x81" ++
    "\x32\x93\x47\xa5\x23\x21\xa1\x37\xe8\x00\xa0\x10\x09\x66\x00\xb5\x1b\x34\x42\x98\x3e\x93\x29\x86\x78\x2a\xf0\xa0\x00\x00\xfe\xfb" ++
    "\x94\x16\x11\xa3\xe0\x28\xcc\xfb\xa1\xbb\x61\x76\x7f\x69\x72\xcf\xf6\x90\xbe\xdf\xa9\xff\xf5\x5c\x7f\xf3\xf4\x4a\xb6\x91\xdc\xa7" ++
    "\xcd\x1e\x01\x86\x14\x3e\xe4\x9c\x23\x93\x7e\x00";

const raw_alpha = "\x52\x49\x46\x46\x7a\x00\x00\x00\x57\x45\x42\x50\x56\x50\x38\x58\x0a\x00\x00\x00\x10\x00\x00\x00\x02\x00\x00\x01\x00\x00\x41\x4c" ++
    "\x50\x48\x07\x00\x00\x00\x00\x14\x32\x50\x78\x96\xb4\x00\x56\x50\x38\x20\x4c\x00\x00\x00\x30\x02\x00\x9d\x01\x2a\x03\x00\x02\x00" ++
    "\x01\x40\x26\x25\xa8\x02\x74\xba\x01\xf8\x00\x03\x21\x06\xfb\x80\x00\xfe\xc2\xb3\x2a\x6f\x2e\x9e\xa7\x9c\x8d\x45\x5f\xfe\x7f\xc3" ++
    "\x21\x44\xf1\xa4\x76\xda\xa3\xe7\xdc\x9b\xff\x97\x27\xfe\x3d\x6f\xe4\xef\xea\x6f\xf3\x80\x7a\x3f\xe3\xd6\xfe\x4e\xfe\xa6\xff\xbb" ++
    "\x00\x00";

const compressed_alpha = "\x52\x49\x46\x46\x56\x00\x00\x00\x57\x45\x42\x50\x56\x50\x38\x58\x0a\x00\x00\x00\x10\x00\x00\x00\x08\x00\x00\x0f\x00\x00\x41\x4c" ++
    "\x50\x48\x11\x00\x00\x00\x01\x99\x8c\xe8\x7f\x40\x48\x90\xe0\xff\xef\xe6\x88\x09\x48\x73\x03\x00\x56\x50\x38\x20\x1e\x00\x00\x00" ++
    "\x30\x01\x00\x9d\x01\x2a\x09\x00\x10\x00\x07\x40\x5e\x25\x94\x00\x03\x70\x00\xfe\xf3\x40\x06\x03\xa3\x76\xaf\xc0\x00\x00";

// The two ANMF subchunks reuse the 2x2 lossless colors and 3x2 gray VP8
// frame. The first starts at (2, 2) on a 5x4 canvas, the second at (0, 0).
const animated = "RIFF\xa0\x00\x00\x00WEBP" ++
    "VP8X\x0a\x00\x00\x00\x12\x00\x00\x00\x04\x00\x00\x03\x00\x00" ++
    "ANIM\x06\x00\x00\x00\x00\x00\x00\x00\x00\x00" ++
    "ANMF\x3c\x00\x00\x00\x01\x00\x00\x01\x00\x00\x01\x00\x00\x01\x00\x00\x64\x00\x00\x00" ++
    lossless[12..] ++
    "ANMF\x30\x00\x00\x00\x00\x00\x00\x00\x00\x00\x02\x00\x00\x01\x00\x00\x64\x00\x00\x02" ++
    gray[12..];

test "WebP VP8L keeps every straight RGBA component and premultiplies on request" {
    var straight = try media.decodeWebp(t.allocator, lossless, .{}, .straight);
    defer straight.deinit(t.allocator);
    try t.expectEqual(2, straight.width);
    try t.expectEqual(2, straight.height);
    try t.expectEqualSlices(u8, &.{ 0, 0, 17, 64, 255, 0, 17, 164, 0, 255, 17, 64, 255, 255, 17, 164 }, straight.pixels);
    var premul = try media.decodeWebp(t.allocator, lossless, .{}, .premultiplied);
    defer premul.deinit(t.allocator);
    try t.expectEqual(media.AlphaMode.premultiplied, premul.alpha_mode);
    try t.expectEqual([4]u8{ 164, 164, 11, 164 }, premul.pixelAt(1, 1));
}

test "WebP VP8 key frames reconstruct flat gray and a ramp across four cropped macroblocks" {
    var flat = try media.decodeWebp(t.allocator, gray, .{}, .straight);
    defer flat.deinit(t.allocator);
    try t.expectEqual(6, flat.pixelCount());
    for (std.mem.bytesAsSlice([4]u8, flat.pixels)) |p| try t.expectEqual([4]u8{ 128, 128, 128, 255 }, p);
    var picture = try media.decodeImage(t.allocator, ramp, .{});
    defer picture.deinit(t.allocator);
    try t.expectEqual(17, picture.width);
    try t.expectEqual(17, picture.height);
    try t.expectEqual([4]u8{ 3, 4, 15, 255 }, picture.pixelAt(0, 0));
    try t.expectEqual([4]u8{ 124, 122, 118, 255 }, picture.pixelAt(8, 8));
    try t.expectEqual([4]u8{ 240, 241, 221, 255 }, picture.pixelAt(16, 16));
}

test "VP8 rows use independent coefficient partitions and cannot read past them" {
    // A 16x32 frame with 48 bytes of control data and two 16-byte token
    // partitions. Only the second row has a nonzero residual.
    var bytes: [114]u8 = @splat(0);
    const prefix = "RIFF\x6a\x00\x00\x00WEBPVP8 \x5d\x00\x00\x00" ++
        "\x10\x06\x00\x9d\x01\x2a\x10\x00\x20\x00\x00\x01";
    @memcpy(bytes[0..prefix.len], prefix);
    bytes[78] = 16;
    bytes[97] = 240;
    var pic = try media.decodeImage(t.allocator, &bytes, .{});
    defer pic.deinit(t.allocator);
    try t.expectEqual([4]u8{ 130, 130, 130, 255 }, pic.pixelAt(0, 0));
    try t.expectEqual([4]u8{ 129, 129, 129, 255 }, pic.pixelAt(0, 16));
    try t.expectEqual([4]u8{ 133, 133, 133, 255 }, pic.pixelAt(3, 16));
    bytes[78] = 32;
    try t.expectError(error.TruncatedInput, media.decodeImage(t.allocator, &bytes, .{}));
    bytes[78] = 33;
    try t.expectError(error.TruncatedInput, media.decodeImage(t.allocator, &bytes, .{}));
}

test "WebP VP8X unfilters raw ALPH at the top and left edges and inside the image" {
    const residuals = [_][6]u8{
        .{ 20, 50, 80, 120, 150, 180 },
        .{ 20, 30, 30, 100, 30, 30 },
        .{ 20, 30, 30, 100, 100, 100 },
        .{ 20, 30, 30, 100, 0, 0 },
    };
    for (residuals, 0..) |plane, filter| {
        var file = raw_alpha.*;
        file[38] = @intCast(filter << 2);
        file[39..45].* = plane;
        var pic = try media.decodeImage(t.allocator, &file, .{});
        defer pic.deinit(t.allocator);
        try t.expectEqualSlices(u8, &.{
            0,  39,  0,  20,  41,  57,  0,  50,  126, 56,  0,  80,
            60, 119, 36, 120, 121, 136, 56, 150, 205, 135, 63, 180,
        }, pic.pixels);
    }
}

test "WebP compressed ALPH uses the headerless VP8L green channel" {
    var pic = try media.decodeImage(t.allocator, compressed_alpha, .{});
    defer pic.deinit(t.allocator);
    for (0..16) |y| {
        for (0..9) |x| try t.expectEqual(x + y, pic.pixelAt(@intCast(x), @intCast(y))[3]);
    }
    try t.expectEqual([4]u8{ 14, 26, 22, 23 }, pic.pixelAt(8, 15));
}

fn expectSameImage(original: []const u8, variant: []const u8) !void {
    var expected = try media.decodeImage(t.allocator, original, .{});
    defer expected.deinit(t.allocator);
    var actual = try media.decodeImage(t.allocator, variant, .{});
    defer actual.deinit(t.allocator);
    try t.expectEqual(expected.width, actual.width);
    try t.expectEqual(expected.height, actual.height);
    try t.expectEqualSlices(u8, expected.pixels, actual.pixels);
}

test "VP8L and compressed ALPH stop at the last pixel even with bytes left in the chunk" {
    // Extend each odd-sized payload into its pad byte, leaving RIFF intact.
    var image = lossless.*;
    image[16] += 1;
    image[image.len - 1] = 0xa5;
    try expectSameImage(lossless, &image);

    var alpha = compressed_alpha.*;
    alpha[34] += 1;
    alpha[55] = 0xa5;
    try expectSameImage(compressed_alpha, &alpha);
}

test "WebP honors ALPH without the VP8X flag and consumes only the required raw samples" {
    var unflagged = raw_alpha.*;
    unflagged[20] &= ~@as(u8, 0x10);
    try expectSameImage(raw_alpha, &unflagged);

    var extra = raw_alpha.*;
    extra[34] += 1;
    extra[45] = 0xff;
    try expectSameImage(raw_alpha, &extra);

    // Remove the final sample and padding, keeping the VP8 chunk aligned.
    var short = (raw_alpha[0..44] ++ raw_alpha[46..]).*;
    short[4] -= 2;
    short[34] -= 1;
    try t.expectError(error.InvalidWebp, media.decodeImage(t.failing_allocator, &short, .{}));
}

test "WebP ignores bytes beyond RIFF and permits an unpadded final odd chunk" {
    try expectSameImage(lossless, lossless ++ "\xff");
    var unpadded = lossless.*;
    unpadded[4] -= 1;
    try expectSameImage(lossless, unpadded[0 .. unpadded.len - 1]);

    // Bytes outside RIFF cannot complete a truncated chunk.
    unpadded[4] -= 1;
    try t.expectError(error.TruncatedInput, media.decodeImage(t.failing_allocator, &unpadded, .{}));
}

test "WebP ANMF renders only the first frame and bounds every nested chunk" {
    var pic = try media.decodeImage(t.allocator, animated, .{ .max_chunks = 6 });
    defer pic.deinit(t.allocator);
    try t.expectEqual(5, pic.width);
    try t.expectEqual(4, pic.height);
    try t.expectEqual([4]u8{ 0, 0, 0, 0 }, pic.pixelAt(0, 0));
    try t.expectEqual([4]u8{ 0, 0, 17, 64 }, pic.pixelAt(2, 2));
    try t.expectEqual([4]u8{ 255, 255, 17, 164 }, pic.pixelAt(3, 3));
    try t.expectEqual([4]u8{ 0, 0, 0, 0 }, pic.pixelAt(4, 3));
    try t.expectError(error.TooManyChunks, media.decodeImage(t.failing_allocator, animated, .{ .max_chunks = 5 }));
    var bad = animated.*;
    bad[52] = 2;
    try t.expectError(error.InvalidDimensions, media.decodeImage(t.failing_allocator, &bad, .{}));
    bad = animated.*;
    bad[140] = 255;
    try t.expectError(error.TruncatedInput, media.decodeImage(t.failing_allocator, &bad, .{}));
}

test "WebP bounds are enforced before allocation for simple and extended formats" {
    for ([_][]const u8{ lossless, ramp, raw_alpha, animated }) |file| {
        const header = try media.probeHeader(file);
        try t.expectEqual(media.Format.webp, header.format);
        const n = @as(u64, header.width) * header.height;
        try t.expectError(error.DimensionsExceedLimit, media.decodeImage(t.failing_allocator, file, .{ .max_width = header.width - 1 }));
        try t.expectError(error.DimensionsExceedLimit, media.decodeImage(t.failing_allocator, file, .{ .max_height = header.height - 1 }));
        try t.expectError(error.PixelBudgetExceeded, media.decodeImage(t.failing_allocator, file, .{ .max_pixels = n - 1 }));
        try t.expectError(error.InputTooLarge, media.decodeImage(t.failing_allocator, file, .{ .max_compressed_bytes = file.len - 1 }));
    }
    var oversized = raw_alpha.*;
    @memset(oversized[24..30], 255);
    try t.expectError(error.DimensionsExceedLimit, media.decodeImage(t.failing_allocator, &oversized, .{}));
}

fn reject(bytes: []const u8) !void {
    if (media.decodeImage(t.allocator, bytes, .{})) |value| {
        var pic = value;
        pic.deinit(t.allocator);
        return error.InvalidFileAccepted;
    } else |_| {}
}

test "WebP rejects every truncated prefix and corrupt chunk and partition lengths" {
    for ([_][]const u8{ lossless, gray, ramp, raw_alpha, compressed_alpha, animated }) |file| {
        for (0..file.len) |n| try reject(file[0..n]);
    }
    var a = raw_alpha.*;
    a[38] = 2; // Reserved compression method.
    try reject(&a);
    a = raw_alpha.*;
    a[45] = 1; // Invalid padding.
    try reject(&a);
    var b = lossless.*;
    b[24] |= 0x20; // Lossless version.
    try reject(&b);
    var c = ramp.*;
    c[20] |= 1; // Interframe.
    try reject(&c);
    c = ramp.*;
    c[22] = 255;
    try reject(&c);
    c = ramp.*;
    @memset(c[16..20], 255);
    try reject(&c);
    // Cut the coefficient partition while preserving both RIFF lengths.
    c = ramp.*;
    c[4] = 64;
    c[16] = 52;
    try reject(c[0..72]);
}

test "WebP bit flips stay within small decode budgets" {
    const limits = media.Limits{ .max_width = 32, .max_height = 32, .max_pixels = 1024 };
    var buf: [256 * 1024]u8 = undefined;
    for ([_][]const u8{ ramp, lossless, compressed_alpha, animated }) |file| {
        var bytes: [192]u8 = undefined;
        @memcpy(bytes[0..file.len], file);
        for (12..file.len) |i| {
            for (0..8) |bit| {
                var fixed = std.heap.FixedBufferAllocator.init(&buf);
                bytes[i] ^= @as(u8, 1) << @intCast(bit);
                defer bytes[i] = file[i];
                var pic = media.decodeImage(fixed.allocator(), bytes[0..file.len], limits) catch continue;
                defer pic.deinit(fixed.allocator());
                pic.assertInvariants();
                _ = try limits.validateDimensions(pic.width, pic.height);
            }
        }
    }
}

fn decodeOnce(allocator: std.mem.Allocator, bytes: []const u8) !void {
    var pic = try media.decodeWebp(allocator, bytes, .{}, .premultiplied);
    pic.deinit(allocator);
}

test "WebP releases frame, alpha and transform buffers on allocation failure" {
    for ([_][]const u8{ animated, compressed_alpha }) |file| {
        try t.checkAllAllocationFailures(t.allocator, decodeOnce, .{file});
    }
}
