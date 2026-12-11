//! Complete-input WHATWG GBK / gb18030 shared decoder, no locale or runtime dependency.
const data = @import("gb18030_index.zig");
pub const Token = union(enum) { scalar: u21, pair: [2]u21, invalid };

pub fn rangeCodepoint(pointer: u32) ?u21 {
    if ((pointer > 39419 and pointer < 189000) or pointer > 1237575) return null;
    if (pointer == 7457) return 0xe7c7;
    var lo: usize = 0;
    var hi: usize = data.ranges.len;
    while (lo + 1 < hi) {
        const mid = lo + (hi - lo) / 2;
        if (data.ranges[mid].pointer <= pointer) lo = mid else hi = mid;
    }
    const entry = data.ranges[lo];
    return @intCast(@as(u32, entry.scalar) + pointer - entry.pointer);
}

fn isLead(byte: u8) bool {
    return byte >= 0x81 and byte <= 0xfe;
}

fn isDigit(byte: u8) bool {
    return byte >= 0x30 and byte <= 0x39;
}

pub const Cursor = struct {
    pos: usize = 0,

    pub fn next(self: *Cursor, bytes: []const u8) ?Token {
        if (self.pos == bytes.len) return null;
        const lead = bytes[self.pos];
        self.pos += 1;
        if (lead <= 0x7f) return .{ .scalar = lead };
        if (lead == 0x80) return .{ .scalar = 0x20ac };
        if (!isLead(lead) or self.pos == bytes.len) return .invalid;

        const rest = bytes[self.pos..];
        const second = rest[0];
        if (isDigit(second)) {
            if (rest.len == 1) {
                self.pos += 1;
                return .invalid;
            }
            const third = rest[1];
            // The standard restores the second and third bytes on a bad third,
            // or the second through fourth on a bad fourth. With complete
            // immutable input, the same restoration is achieved by not advancing.
            if (!isLead(third)) return .invalid;
            if (rest.len == 2) {
                self.pos += 2;
                return .invalid;
            }
            const fourth = rest[2];
            if (!isDigit(fourth)) return .invalid;
            self.pos += 3;
            const pointer = @as(u32, lead - 0x81) * 12600 + @as(u32, second - 0x30) * 1260 +
                @as(u32, third - 0x81) * 10 + (fourth - 0x30);
            return if (rangeCodepoint(pointer)) |cp| .{ .scalar = cp } else .invalid;
        }

        const trailing: u8 = switch (second) {
            0x40...0x7e => second - 0x40,
            0x80...0xfe => second - 0x41,
            else => {
                if (second > 0x7f) self.pos += 1;
                return .invalid;
            },
        };
        self.pos += 1;
        const idx = @as(usize, lead - 0x81) * 190 + trailing;
        return .{ .scalar = data.pairs[idx] };
    }
};
