//! GIF87a / GIF89a. Decode the first image onto its logical screen. Check
//! framing through the trailer, but skip later frames without expanding them.
//! The only heap allocation is the RGBA screen.

const std = @import("std");
const surface = @import("surface.zig");

pub const DecodeError = surface.Limits.DimensionError || error{
    InputTooLarge,
    InvalidSignature,
    InvalidGif,
    InvalidLzw,
    TruncatedInput,
    TooManyChunks,
    MissingPalette,
    PaletteIndexOutOfBounds,
    MissingImageData,
    DecompressionOverflow,
    OutOfMemory,
};

const Reader = struct {
    rest: []const u8,

    fn take(self: *Reader, n: usize) DecodeError![]const u8 {
        if (n > self.rest.len) return error.TruncatedInput;
        const bytes = self.rest[0..n];
        self.rest = self.rest[n..];
        return bytes;
    }

    fn byte(self: *Reader) DecodeError!u8 {
        return (try self.take(1))[0];
    }

    fn colorTable(self: *Reader, flags: u8) DecodeError![]const u8 {
        if (flags & 0x80 == 0) return &.{};
        return self.take(@as(usize, 6) << @intCast(flags & 7));
    }

    // Include the length bytes and terminator so the bit reader can traverse
    // sub-blocks directly, including codes split across a block boundary.
    fn subBlocks(self: *Reader) DecodeError![]const u8 {
        const start = self.rest;
        while (true) {
            const n = try self.byte();
            if (n == 0) return start[0 .. start.len - self.rest.len];
            _ = try self.take(n);
        }
    }
};

const Frame = struct {
    left: usize,
    top: usize,
    width: usize,
    height: usize,
    interlaced: bool,
    table: []const u8,
    transparent: ?u8,
    min_bits: u8,
    data: []const u8,
};

fn readFrame(r: *Reader, width: u32, height: u32, global: []const u8, transparent: ?u8) DecodeError!Frame {
    const descriptor = try r.take(9);
    const left: usize = std.mem.readInt(u16, descriptor[0..2], .little);
    const top: usize = std.mem.readInt(u16, descriptor[2..4], .little);
    const w: usize = std.mem.readInt(u16, descriptor[4..6], .little);
    const h: usize = std.mem.readInt(u16, descriptor[6..8], .little);
    if (w == 0 or h == 0 or left + w > width or top + h > height) return error.InvalidDimensions;
    const flags = descriptor[8];
    if (flags & 0x18 != 0) return error.InvalidGif;
    const local = try r.colorTable(flags);
    const table = if (local.len != 0) local else global;
    if (table.len == 0) return error.MissingPalette;
    if (transparent) |index| {
        if (index >= table.len / 3) return error.PaletteIndexOutOfBounds;
    }
    const min_bits = try r.byte();
    if (min_bits < 2 or min_bits > 8) return error.InvalidLzw;
    const data = try r.subBlocks();
    if (data.len == 1) return error.MissingImageData;
    return .{
        .left = left,
        .top = top,
        .width = w,
        .height = h,
        .interlaced = flags & 0x40 != 0,
        .table = table,
        .transparent = transparent,
        .min_bits = min_bits,
        .data = data,
    };
}

pub fn decode(
    allocator: std.mem.Allocator,
    bytes: []const u8,
    limits: surface.Limits,
    alpha_mode: surface.AlphaMode,
) DecodeError!surface.RgbaSurface {
    if (bytes.len > limits.max_compressed_bytes) return error.InputTooLarge;
    var r: Reader = .{ .rest = bytes };
    const signature = try r.take(6);
    if (!std.mem.eql(u8, signature, "GIF87a") and !std.mem.eql(u8, signature, "GIF89a")) return error.InvalidSignature;
    const screen = try r.take(7);
    const width: u32 = std.mem.readInt(u16, screen[0..2], .little);
    const height: u32 = std.mem.readInt(u16, screen[2..4], .little);
    const count = try limits.validateDimensions(width, height);
    if (count > std.math.maxInt(usize) / 4) return error.PixelBudgetExceeded;
    const global = try r.colorTable(screen[4]);
    const background: usize = screen[5];
    if (global.len != 0 and background >= global.len / 3) return error.PaletteIndexOutOfBounds;

    var first: ?Frame = null;
    var have_control = false;
    var transparent: ?u8 = null;
    // Count top-level blocks. The 255-byte fragments within each block are
    // bounded by max_compressed_bytes and require no individual allocation.
    var remaining = limits.max_chunks;
    while (true) {
        if (remaining == 0) return error.TooManyChunks;
        remaining -= 1;
        switch (try r.byte()) {
            0x3b => {
                if (have_control or r.rest.len != 0) return error.InvalidGif;
                break;
            },
            0x2c => {
                const frame = try readFrame(&r, width, height, global, transparent);
                if (first == null) first = frame;
                have_control = false;
                transparent = null;
            },
            0x21 => switch (try r.byte()) {
                0xf9 => {
                    const gce = try r.take(6);
                    if (have_control or gce[0] != 4 or gce[5] != 0 or gce[1] & 0xf0 != 0) return error.InvalidGif;
                    have_control = true;
                    if (gce[1] & 1 != 0) transparent = gce[4];
                },
                0x01, 0xff => |label| {
                    const size = try r.byte();
                    if (size != @as(u8, if (label == 0x01) 12 else 11)) return error.InvalidGif;
                    _ = try r.take(size);
                    _ = try r.subBlocks();
                    // Plain text is a graphic rendering block, so it consumes
                    // a pending graphic control even when we skip the text.
                    if (label == 0x01) {
                        have_control = false;
                        transparent = null;
                    }
                },
                else => _ = try r.subBlocks(), // comment or unknown extension
            },
            else => return error.InvalidGif,
        }
    }

    const frame = first orelse return error.MissingImageData;
    const pixels = try allocator.alloc(u8, @as(usize, @intCast(count)) * 4);
    errdefer allocator.free(pixels);
    // A transparent GIF exposes the page behind it. Otherwise, fill the
    // uncovered part of a partial image with the global background color.
    var bg: [4]u8 = @splat(0);
    if (frame.transparent == null and global.len != 0) {
        bg[0..3].* = global[3 * background ..][0..3].*;
        bg[3] = 255;
    }
    @memset(std.mem.bytesAsSlice([4]u8, pixels), bg);
    var raster: Raster = .{ .frame = frame, .pixels = pixels, .stride = width };
    try decodeLzw(&raster);
    // Only transparent black and opaque pixels occur, so both alpha modes
    // use exactly the same bytes.
    return .{ .width = width, .height = height, .pixels = pixels, .alpha_mode = alpha_mode };
}

const Raster = struct {
    frame: Frame,
    pixels: []u8,
    stride: usize,
    x: usize = 0,
    y: usize = 0,
    pass: usize = 0,

    fn put(self: *Raster, index: u8) DecodeError!void {
        const frame = &self.frame;
        if (self.y >= frame.height) return error.DecompressionOverflow;
        if (index >= frame.table.len / 3) return error.PaletteIndexOutOfBounds;
        if (index != frame.transparent) {
            const pos = (frame.top + self.y) * self.stride + frame.left + self.x;
            const out = self.pixels[pos * 4 ..][0..4];
            out[0..3].* = frame.table[@as(usize, index) * 3 ..][0..3].*;
            out[3] = 255;
        }
        self.x += 1;
        if (self.x != frame.width) return;
        self.x = 0;
        if (!frame.interlaced) {
            self.y += 1;
            return;
        }
        const start = [_]usize{ 0, 4, 2, 1 };
        const step = [_]usize{ 8, 8, 4, 2 };
        self.y += step[self.pass];
        while (self.y >= frame.height and self.pass < 3) {
            self.pass += 1;
            self.y = start[self.pass];
        }
    }
};

const Codes = struct {
    blocks: Reader,
    block: []const u8 = &.{},
    bits: u32 = 0,
    have: u5 = 0,

    fn read(self: *Codes, width: u5) DecodeError!u16 {
        while (self.have < width) {
            if (self.block.len == 0) {
                const n = try self.blocks.byte();
                if (n == 0) return error.TruncatedInput;
                self.block = try self.blocks.take(n);
            }
            self.bits |= @as(u32, self.block[0]) << self.have;
            self.have += 8;
            self.block = self.block[1..];
        }
        const code: u16 = @intCast(self.bits & ((@as(u32, 1) << width) - 1));
        self.bits >>= width;
        self.have -= width;
        return code;
    }
};

fn decodeLzw(raster: *Raster) DecodeError!void {
    var codes: Codes = .{ .blocks = .{ .rest = raster.frame.data } };
    const min_bits = raster.frame.min_bits;
    const clear = @as(u16, 1) << @intCast(min_bits);
    const end = clear + 1;
    const initial: u5 = @intCast(min_bits + 1);
    var width = initial;
    var next = end + 1;
    var prev: ?u16 = null;
    var first: u8 = undefined;
    var prefix: [4096]u16 = undefined;
    var suffix: [4096]u8 = undefined;
    var stack: [4096]u8 = undefined;

    if (try codes.read(width) != clear) return error.InvalidLzw;
    while (true) {
        const code = try codes.read(width);
        if (code == clear) {
            width = initial;
            next = end + 1;
            prev = null;
            continue;
        }
        if (code == end) {
            if (raster.y < raster.frame.height) return error.TruncatedInput;
            // EOI can leave padding bits in its last byte, but no more data.
            if (codes.block.len != 0 or codes.blocks.rest.len != 1) return error.InvalidLzw;
            return;
        }
        if (code > next) return error.InvalidLzw;
        var entry = code;
        var len: usize = 0;
        if (entry == next) {
            // The encoder just added previous + its own first byte.
            entry = prev orelse return error.InvalidLzw;
            stack[len] = first;
            len += 1;
        }
        // Each live prefix points to a smaller code. Clearing the table
        // makes old entries inaccessible without having to zero the arrays.
        while (entry > end) {
            if (len == stack.len) return error.InvalidLzw;
            stack[len] = suffix[entry];
            len += 1;
            entry = prefix[entry];
        }
        first = @intCast(entry);
        try raster.put(first);
        while (len != 0) {
            len -= 1;
            try raster.put(stack[len]);
        }
        if (prev) |p| {
            // A full table remains usable until an explicit clear.
            if (next < prefix.len) {
                prefix[next] = p;
                suffix[next] = first;
                next += 1;
                if (width < 12 and next == @as(u16, 1) << @intCast(width)) width += 1;
            }
        }
        prev = code;
    }
}
