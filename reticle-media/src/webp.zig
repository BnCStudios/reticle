//! RIFF WebP (RFC 9649). Scan all chunk boundaries before allocating. For
//! animation, decode only the first frame on a transparent browser canvas.
const std = @import("std");
const surface = @import("surface.zig");
const probe = @import("probe.zig");
const lossless = @import("webp_lossless.zig");
const lossy = @import("webp_lossy.zig");

pub const DecodeError = surface.Limits.DimensionError || lossless.Error || lossy.Error || error{
    InputTooLarge,
    InvalidSignature,
    TooManyChunks,
    MissingImageData,
};

const Chunk = struct {
    tag: *const [4]u8,
    data: []const u8,

    fn is(self: Chunk, tag: *const [4]u8) bool {
        return std.mem.eql(u8, self.tag, tag);
    }

    fn header(self: Chunk) DecodeError!probe.ImageHeader {
        return probe.webpChunkHeader(self.tag, self.data) catch |err| switch (err) {
            error.TruncatedHeader => error.TruncatedInput,
            error.InvalidDimensions => error.InvalidDimensions,
            else => error.InvalidWebp,
        };
    }
};

const Chunks = struct {
    rest: []const u8,
    budget: *usize,

    fn next(self: *Chunks) DecodeError!?Chunk {
        if (self.rest.len == 0) return null;
        if (self.budget.* == 0) return error.TooManyChunks;
        self.budget.* -= 1;
        if (self.rest.len < 8) return error.TruncatedInput;
        const tag = self.rest[0..4];
        const n: usize = std.mem.readInt(u32, self.rest[4..8], .little);
        const body = self.rest[8..];
        if (n > body.len) return error.TruncatedInput;
        self.rest = body[n..];
        if (n & 1 != 0) {
            if (self.rest.len == 0) return error.TruncatedInput;
            if (self.rest[0] != 0) return error.InvalidWebp;
            self.rest = self.rest[1..];
        }
        return .{ .tag = tag, .data = body[0..n] };
    }
};

const Frame = struct {
    x: u32 = 0,
    y: u32 = 0,
    width: u32,
    height: u32,
    alpha: ?[]const u8 = null,
    image: ?Chunk = null,

    fn add(self: *Frame, chunk: Chunk, allow_alpha: bool) DecodeError!void {
        const data = chunk.data;
        if (chunk.is("ALPH")) {
            if (!allow_alpha or self.image != null or self.alpha != null) return error.InvalidWebp;
            if (data.len < 2) return error.TruncatedInput;
            if (data[0] & 3 > 1 or data[0] & 0x30 > 0x10) return error.InvalidWebp;
            if (data[0] & 3 == 0 and data.len - 1 != @as(u64, self.width) * self.height) return error.InvalidWebp;
            self.alpha = data;
        } else if (chunk.is("VP8L") or chunk.is("VP8 ")) {
            if (self.image != null) return error.InvalidWebp;
            const declared = try chunk.header();
            if (declared.width != self.width or declared.height != self.height) return error.InvalidDimensions;
            if (chunk.is("VP8L")) {
                if (self.alpha != null or data[4] & 0xe0 != 0) return error.InvalidWebp;
                if (data.len == 5) return error.TruncatedInput;
            } else {
                // A visible key frame, VP8 profile 0 through 3.
                if (data[0] & 0x19 != 0x10) return error.InvalidWebp;
                if (std.mem.readInt(u24, data[0..3], .little) >> 5 >= data.len - 10) return error.TruncatedInput;
            }
            self.image = chunk;
        } else if (chunk.is("VP8X") or chunk.is("ANMF") or chunk.is("ANIM")) {
            return error.InvalidWebp;
        }
        // Other chunks (including ICCP, EXIF and XMP) do not carry pixels.
    }

    fn fromAnimation(data: []const u8, canvas: probe.ImageHeader, budget: *usize, alpha: bool) DecodeError!Frame {
        if (data.len < 16) return error.TruncatedInput;
        var f = Frame{
            .x = @as(u32, std.mem.readInt(u24, data[0..3], .little)) * 2,
            .y = @as(u32, std.mem.readInt(u24, data[3..6], .little)) * 2,
            .width = @as(u32, std.mem.readInt(u24, data[6..9], .little)) + 1,
            .height = @as(u32, std.mem.readInt(u24, data[9..12], .little)) + 1,
        };
        if (f.x + f.width > canvas.width or f.y + f.height > canvas.height) return error.InvalidDimensions;
        var sub = Chunks{ .rest = data[16..], .budget = budget };
        while (try sub.next()) |chunk| try f.add(chunk, alpha);
        if (f.image == null) return error.MissingImageData;
        return f;
    }

    fn render(self: Frame, allocator: std.mem.Allocator, rgba: []u8) DecodeError!void {
        const chunk = self.image orelse return error.MissingImageData;
        if (chunk.is("VP8L")) {
            return lossless.decode(allocator, chunk.data[5..], self.width, self.height, rgba);
        }
        try lossy.decode(allocator, chunk.data, self.width, self.height, rgba);
        const a = self.alpha orelse return;
        const filter: u2 = @truncate(a[0] >> 2);
        if (a[0] & 3 == 0) {
            applyAlpha(rgba, self.width, a[1..], 1, filter);
        } else {
            // A headerless lossless stream carries alpha in the green channel.
            const pixels = try allocator.alloc(u8, rgba.len);
            defer allocator.free(pixels);
            try lossless.decode(allocator, a[1..], self.width, self.height, pixels);
            applyAlpha(rgba, self.width, pixels[1..], 4, filter);
        }
    }
};

fn applyAlpha(rgba: []u8, width: usize, values: []const u8, step: usize, filter: u2) void {
    const stride = width * 4;
    for (0..rgba.len / 4) |i| {
        const at = 4 * i + 3;
        const prediction: u8 = if (filter == 0 or i == 0)
            0
        else if (i % width == 0 or (filter == 2 and i >= width))
            rgba[at - stride]
        else if (i < width or filter == 1)
            rgba[at - 4]
        else
            @intCast(std.math.clamp(@as(i32, rgba[at - 4]) + rgba[at - stride] - rgba[at - stride - 4], 0, 255));
        rgba[at] = prediction +% values[i * step];
    }
}

pub fn decode(
    allocator: std.mem.Allocator,
    bytes: []const u8,
    limits: surface.Limits,
    alpha_mode: surface.AlphaMode,
) DecodeError!surface.RgbaSurface {
    if (bytes.len > limits.max_compressed_bytes) return error.InputTooLarge;
    if (bytes.len < 12) return error.TruncatedInput;
    if (!probe.isWebp(bytes)) return error.InvalidSignature;
    const size = std.mem.readInt(u32, bytes[4..8], .little);
    if (size > bytes.len - 8) return error.TruncatedInput;
    if (size != bytes.len - 8) return error.InvalidWebp;
    var budget = limits.max_chunks;
    var chunks = Chunks{ .rest = bytes[12..], .budget = &budget };
    const first = try chunks.next() orelse return error.MissingImageData;
    const canvas = try first.header();
    const count = try limits.validateDimensions(canvas.width, canvas.height);
    if (count > std.math.maxInt(u32) or count > std.math.maxInt(usize) / 4) return error.PixelBudgetExceeded;
    const extended = first.is("VP8X");
    const flags = if (extended) first.data[0] else 0;
    const animated = flags & 2 != 0;
    const alpha = flags & 0x10 != 0;
    var frame = Frame{ .width = canvas.width, .height = canvas.height };
    if (!extended) try frame.add(first, false);

    var got_anim = false;
    while (try chunks.next()) |chunk| {
        if (!animated) {
            try frame.add(chunk, alpha);
        } else if (chunk.is("ANIM")) {
            if (got_anim or chunk.data.len != 6) return error.InvalidWebp;
            got_anim = true;
        } else if (chunk.is("ANMF")) {
            if (!got_anim) return error.InvalidWebp;
            const next = try Frame.fromAnimation(chunk.data, canvas, &budget, alpha);
            if (frame.image == null) frame = next;
        } else if (chunk.is("ALPH") or chunk.is("VP8 ") or chunk.is("VP8L") or chunk.is("VP8X")) {
            return error.InvalidWebp;
        }
    }
    if (frame.image == null) return error.MissingImageData;
    var result = surface.RgbaSurface{
        .width = canvas.width,
        .height = canvas.height,
        .alpha_mode = .straight,
        .pixels = try allocator.alloc(u8, @intCast(4 * count)),
    };
    errdefer result.deinit(allocator);
    if (frame.width == canvas.width and frame.height == canvas.height) {
        try frame.render(allocator, result.pixels);
    } else {
        // A frame fits within the already validated canvas. Over transparent
        // black, both replace and source-over preserve its straight colors.
        const row = @as(usize, frame.width) * 4;
        const pixels = try allocator.alloc(u8, row * frame.height);
        defer allocator.free(pixels);
        try frame.render(allocator, pixels);
        @memset(result.pixels, 0);
        for (0..frame.height) |y| {
            const dst = (frame.y + y) * result.stride() + frame.x * 4;
            @memcpy(result.pixels[dst..][0..row], pixels[y * row ..][0..row]);
        }
    }
    if (alpha_mode == .premultiplied) result.toPremultipliedInPlace();
    return result;
}
