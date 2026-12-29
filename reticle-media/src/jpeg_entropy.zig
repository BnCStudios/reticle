//! Huffman codes and the bits between two markers of a JPEG file.

pub const Error = error{ InvalidHuffmanTable, InvalidEntropyData, InvalidRestartMarker, TruncatedData };

pub const HuffmanTable = struct {
    defined: bool = false,
    counts: [16]u8 = @splat(0),
    values: [256]u8 = @splat(0),
    min_code: [17]i32 = @splat(0),
    max_code: [17]i32 = @splat(-1),
    val_ptr: [17]u16 = @splat(0),
    total_values: u16 = 0,

    pub fn build(self: *HuffmanTable, counts: *const [16]u8, values: []const u8) Error!void {
        var total: usize = 0;
        for (counts) |c| total += c;
        if (total > 256 or total != values.len) return error.InvalidHuffmanTable;

        self.counts = counts.*;
        @memset(&self.values, 0);
        @memcpy(self.values[0..total], values);
        self.total_values = @intCast(total);

        var code: u32 = 0;
        var k: u16 = 0;
        for (1..17) |bits| {
            const count: u32 = counts[bits - 1];
            const max_for_len: u32 = @as(u32, 1) << @intCast(bits);
            // The code of ones only is reserved in every length (ITU-T T.81, annex C), so that the
            // bits which pad a byte are no code.
            if (code + count >= max_for_len) return error.InvalidHuffmanTable;
            if (count == 0) {
                self.min_code[bits] = 0;
                self.max_code[bits] = -1;
                self.val_ptr[bits] = k;
            } else {
                self.min_code[bits] = @intCast(code);
                self.max_code[bits] = @intCast(code + count - 1);
                self.val_ptr[bits] = k;
                code += count;
                k += @intCast(count);
            }
            code <<= 1;
        }
        self.defined = true;
    }
};

pub const BitReader = struct {
    data: []const u8,
    pos: usize,
    bit_buf: u32 = 0,
    bit_count: u6 = 0,
    pending_marker: ?u8 = null,

    fn fillByte(self: *BitReader) Error!bool {
        if (self.pending_marker != null) return false;
        if (self.pos >= self.data.len) return false;
        const b = self.data[self.pos];
        self.pos += 1;
        if (b == 0xff) {
            // Skip any fill 0xFF bytes.
            while (self.pos < self.data.len and self.data[self.pos] == 0xff) : (self.pos += 1) {}
            if (self.pos >= self.data.len) return error.TruncatedData;
            const next = self.data[self.pos];
            self.pos += 1;
            if (next == 0x00) {
                self.bit_buf = (self.bit_buf << 8) | 0xff;
                self.bit_count += 8;
                return true;
            }
            self.pending_marker = next;
            return false;
        }
        self.bit_buf = (self.bit_buf << 8) | @as(u32, b);
        self.bit_count += 8;
        return true;
    }

    pub fn readBit(self: *BitReader) Error!u1 {
        if (self.bit_count == 0) {
            if (!try self.fillByte()) return error.TruncatedData;
        }
        self.bit_count -= 1;
        const shift: u5 = @intCast(self.bit_count);
        return @intCast((self.bit_buf >> shift) & 1);
    }

    pub fn readBits(self: *BitReader, n: u5) Error!i32 {
        if (n == 0) return 0;
        while (self.bit_count < n) {
            if (!try self.fillByte()) return error.TruncatedData;
        }
        self.bit_count -= n;
        const shift: u5 = @intCast(self.bit_count);
        const mask: u32 = (@as(u32, 1) << n) - 1;
        return @intCast((self.bit_buf >> shift) & mask);
    }

    pub fn decodeHuffman(self: *BitReader, table: *const HuffmanTable) Error!u8 {
        var code: i32 = 0;
        for (1..17) |bits| {
            const bit = try self.readBit();
            code = (code << 1) | @as(i32, bit);
            if (code <= table.max_code[bits]) {
                const idx_signed = @as(i32, table.val_ptr[bits]) + (code - table.min_code[bits]);
                if (idx_signed < 0 or idx_signed >= table.total_values) return error.InvalidEntropyData;
                return table.values[@intCast(idx_signed)];
            }
        }
        return error.InvalidEntropyData;
    }

    pub fn consumeRestartMarker(self: *BitReader, expected_rst: u8) Error!void {
        // Discard remaining pad bits in current byte.
        self.bit_buf = 0;
        self.bit_count = 0;

        const marker: u8 = if (self.pending_marker) |m| blk: {
            self.pending_marker = null;
            break :blk m;
        } else blk: {
            if (self.pos >= self.data.len) return error.TruncatedData;
            if (self.data[self.pos] != 0xff) return error.InvalidRestartMarker;
            while (self.pos < self.data.len and self.data[self.pos] == 0xff) : (self.pos += 1) {}
            if (self.pos >= self.data.len) return error.TruncatedData;
            const m = self.data[self.pos];
            self.pos += 1;
            break :blk m;
        };

        if (marker != 0xd0 + expected_rst) return error.InvalidRestartMarker;
    }
};

pub fn receiveExtend(br: *BitReader, size: u5) Error!i32 {
    if (size == 0) return 0;
    const bits = try br.readBits(size);
    const half: i32 = @as(i32, 1) << @intCast(size - 1);
    if (bits < half) {
        return bits - (@as(i32, 1) << size) + 1;
    }
    return bits;
}
