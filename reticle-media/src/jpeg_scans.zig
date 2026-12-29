//! JPEG files with more than one scan: progressive ones, and sequential ones that have their components
//! one after the other. The coefficients of the whole picture are kept until the last scan (ITU-T T.81,
//! annex G).
//!
//! What a file can cost has three limits. `Limits` bounds the pixels, and with them the blocks. A scan
//! must bring bits that were missing, so no coefficient is worked on more than fourteen times. And
//! there are at most `max_scans` scans, each of which visits the blocks of its components once.

const std = @import("std");
const jpeg = @import("jpeg.zig");
const entropy = @import("jpeg_entropy.zig");

const JpegError = jpeg.JpegError;
const BitReader = entropy.BitReader;
const HuffmanTable = entropy.HuffmanTable;

/// Encoders write ten or so.
const max_scans = 100;

/// In zigzag order, before they are multiplied with the quantization table.
const Block = [64]i16;

const Plane = struct {
    blocks: []Block = &.{},
    /// Blocks in a row, those included that only fill up the last MCU.
    stride: usize = 0,
    /// The blocks of a scan that has this component alone.
    width: usize = 0,
    height: usize = 0,
    /// The low bits that each coefficient still lacks. Null before its first scan.
    lacking: [64]?u4 = @splat(null),
};

/// Reads the scan that `headers` is at and all that follow. Returns the pixels, straight alpha.
pub fn decode(allocator: std.mem.Allocator, headers: *jpeg.Headers) JpegError![]u8 {
    const frame = &headers.frame;
    var planes: [3]Plane = @splat(.{});
    var total: usize = 0;
    for (planes[0..frame.num_comp], frame.components[0..frame.num_comp]) |*plane, comp| {
        plane.stride = @as(usize, frame.mcusX()) * comp.h_samp;
        plane.width = blocksFor(frame.width, comp.h_samp, frame.max_h);
        plane.height = blocksFor(frame.height, comp.v_samp, frame.max_v);
        total += plane.stride * frame.mcusY() * comp.v_samp;
    }
    const blocks = try allocator.alloc(Block, total);
    defer allocator.free(blocks);
    @memset(blocks, @splat(0));
    var rest = blocks;
    for (planes[0..frame.num_comp], frame.components[0..frame.num_comp]) |*plane, comp| {
        const count = plane.stride * frame.mcusY() * comp.v_samp;
        plane.blocks = rest[0..count];
        rest = rest[count..];
    }

    var scans: usize = 0;
    while (true) {
        scans += 1;
        if (scans > max_scans) return error.TooManyScans;
        try expectNew(&frame.scan, &planes);
        try readScan(headers, &planes);
        if (!try headers.next()) break;
    }

    const rgba = try allocator.alloc(u8, frame.rgba_len);
    writePicture(frame, &planes, rgba);
    return rgba;
}

fn blocksFor(pixels: u32, samp: u8, most: u8) usize {
    const samples = std.math.divCeil(u32, pixels * samp, most) catch unreachable;
    return std.math.divCeil(u32, samples, 8) catch unreachable;
}

/// Every scan must bring bits that were missing: the first ones, or the next one.
fn expectNew(scan: *const jpeg.Scan, planes: *[3]Plane) JpegError!void {
    for (scan.parts[0..scan.count]) |part| {
        for (planes[part.component].lacking[scan.first..][0 .. scan.last - scan.first + 1]) |*lacking| {
            if (scan.before == 0) {
                if (lacking.* != null) return error.InvalidScan;
            } else if (lacking.* != scan.before) return error.InvalidScan;
            lacking.* = scan.after;
        }
    }
}

const Reader = struct {
    bits: BitReader,
    scan: *const jpeg.Scan,
    progressive: bool,
    /// The first coefficient of the last block of each component.
    dc: [3]i32 = @splat(0),
    /// How many blocks to come have nothing new in this scan.
    empty_blocks: u32 = 0,

    fn block(self: *Reader, frame: *const jpeg.ParsedFrame, part: jpeg.Scan.Part, out: *Block) JpegError!void {
        const dc_table = &frame.dc_tables[part.dc_table];
        const ac_table = &frame.ac_tables[part.ac_table];
        if (!self.progressive) {
            try self.firstDc(dc_table, part.component, out);
            return self.firstAc(ac_table, 1, out);
        }
        if (self.scan.first == 0) {
            if (self.scan.before == 0) return self.firstDc(dc_table, part.component, out);
            if (try self.bits.readBit() == 1) out[0] |= self.bit();
            return;
        }
        return if (self.scan.before == 0) self.firstAc(ac_table, self.scan.first, out) else self.moreAc(ac_table, out);
    }

    /// The bit that this scan ends with.
    fn bit(self: *const Reader) i16 {
        return @as(i16, 1) << self.scan.after;
    }

    fn scaled(self: *const Reader, value: i32) i16 {
        return std.math.lossyCast(i16, value << self.scan.after);
    }

    fn firstDc(self: *Reader, table: *const HuffmanTable, component: u8, out: *Block) JpegError!void {
        const size = try self.bits.decodeHuffman(table);
        if (size > 11) return error.InvalidEntropyData;
        const dc = &self.dc[component];
        dc.* = std.math.clamp(dc.* + try entropy.receiveExtend(&self.bits, @intCast(size)), -32768, 32767);
        out[0] = self.scaled(dc.*);
    }

    fn firstAc(self: *Reader, table: *const HuffmanTable, first: usize, out: *Block) JpegError!void {
        if (self.empty_blocks > 0) {
            self.empty_blocks -= 1;
            return;
        }
        var k = first;
        const end = @as(usize, self.scan.last) + 1;
        while (k < end) {
            const code = try self.bits.decodeHuffman(table);
            const run: u5 = @intCast(code >> 4);
            const size: u5 = @intCast(code & 15);
            if (size == 0) {
                if (run < 15) {
                    self.empty_blocks = try self.emptyBlocks(run) - 1;
                    return;
                }
                k += 16;
                if (k > end) return error.InvalidEntropyData;
                continue;
            }
            k += run;
            if (k >= end or size > 10) return error.InvalidEntropyData;
            out[k] = self.scaled(try entropy.receiveExtend(&self.bits, size));
            k += 1;
        }
    }

    /// How many blocks, this one included, end here.
    fn emptyBlocks(self: *Reader, run: u5) JpegError!u32 {
        // Only the scans of a progressive file have codes for more than one.
        if (run > 0 and !self.progressive) return error.InvalidEntropyData;
        return (@as(u32, 1) << run) + @as(u32, @intCast(try self.bits.readBits(run)));
    }

    /// One more bit for coefficients that are known, and new ones between them.
    fn moreAc(self: *Reader, table: *const HuffmanTable, out: *Block) JpegError!void {
        var k: usize = self.scan.first;
        const end = @as(usize, self.scan.last) + 1;
        while (self.empty_blocks == 0 and k < end) {
            const code = try self.bits.decodeHuffman(table);
            const run: u5 = @intCast(code >> 4);
            var new: i16 = 0;
            switch (code & 15) {
                0 => if (run < 15) {
                    self.empty_blocks = try self.emptyBlocks(run);
                    break;
                },
                1 => new = if (try self.bits.readBit() == 1) self.bit() else -self.bit(),
                else => return error.InvalidEntropyData,
            }
            // Only coefficients that are still zero count.
            var left = run;
            while (k < end) : (k += 1) {
                if (out[k] != 0) {
                    try self.refine(&out[k]);
                } else if (left == 0) {
                    break;
                } else left -= 1;
            }
            if (new != 0) {
                if (k >= end) return error.InvalidEntropyData;
                out[k] = new;
            }
            k += 1;
        }
        if (self.empty_blocks == 0) return;
        for (out[@min(k, end)..end]) |*c| if (c.* != 0) try self.refine(c);
        self.empty_blocks -= 1;
    }

    fn refine(self: *Reader, c: *i16) JpegError!void {
        if (try self.bits.readBit() == 1) c.* +|= if (c.* > 0) self.bit() else -self.bit();
    }

    fn restart(self: *Reader, number: usize) JpegError!void {
        try self.bits.consumeRestartMarker(@intCast(number & 7));
        self.dc = @splat(0);
        self.empty_blocks = 0;
    }
};

fn readScan(headers: *jpeg.Headers, planes: *const [3]Plane) JpegError!void {
    const frame = &headers.frame;
    const scan = &frame.scan;
    var reader: Reader = .{ .bits = .{ .data = headers.input, .pos = frame.scan_data_offset }, .scan = scan, .progressive = frame.progressive };
    // One component alone is not interleaved: each of its blocks is an MCU.
    const alone = scan.count == 1;
    const lone = &planes[scan.parts[0].component];
    const columns = if (alone) lone.width else frame.mcusX();
    const rows = if (alone) lone.height else frame.mcusY();
    const interval: usize = frame.restart_interval;
    var mcu: usize = 0;
    for (0..rows) |my| for (0..columns) |mx| {
        if (interval > 0 and mcu > 0 and mcu % interval == 0) try reader.restart(mcu / interval - 1);
        mcu += 1;
        if (alone) {
            try reader.block(frame, scan.parts[0], &lone.blocks[my * lone.stride + mx]);
            continue;
        }
        for (scan.parts[0..scan.count]) |part| {
            const comp = &frame.components[part.component];
            const plane = &planes[part.component];
            for (0..comp.v_samp) |y| for (0..comp.h_samp) |x| {
                try reader.block(frame, part, &plane.blocks[(my * comp.v_samp + y) * plane.stride + mx * comp.h_samp + x]);
            };
        }
    };
    headers.pos = nextMarker(headers.input, &reader.bits);
}

/// Where the next marker begins. What a scan has left over is skipped.
fn nextMarker(input: []const u8, bits: *const BitReader) usize {
    if (bits.pending_marker != null) return bits.pos - 2;
    var at = bits.pos;
    while (std.mem.findScalarPos(u8, input, at, 0xff)) |mark| {
        if (mark + 1 >= input.len) break;
        switch (input[mark + 1]) {
            0x00, 0xd0...0xd7 => at = mark + 2,
            else => return mark,
        }
    }
    return input.len;
}

fn writePicture(frame: *const jpeg.ParsedFrame, planes: *const [3]Plane, rgba: []u8) void {
    var blocks: jpeg.McuBlocks = .init(frame);
    for (0..frame.mcusY()) |my| for (0..frame.mcusX()) |mx| {
        for (frame.components[0..frame.num_comp], planes[0..frame.num_comp], blocks.first[0..frame.num_comp]) |*comp, *plane, first| {
            for (0..comp.v_samp) |y| for (0..comp.h_samp) |x| {
                const from = &plane.blocks[(my * comp.v_samp + y) * plane.stride + mx * comp.h_samp + x];
                var coeffs: [64]i32 = undefined;
                for (from, comp.quant, jpeg.zigzag_to_natural) |c, q, to| coeffs[to] = std.math.clamp(@as(i32, c) * q, -32768, 32767);
                jpeg.idct8x8(&coeffs, &blocks.samples[first + y * comp.h_samp + x]);
            };
        }
        blocks.write(frame, mx, my, rgba);
    };
}
