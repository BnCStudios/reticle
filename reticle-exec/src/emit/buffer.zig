//! One fixed-size slot. Only forward branches need fixing up, before verification.
const std = @import("std");
const abi = @import("../abi.zig");

pub const slot_size = 64;
pub const Buffer = struct {
    bytes: []u8,
    len: usize = 0,

    pub fn put(self: *Buffer, bytes: []const u8) error{NoSpace}!void {
        if (bytes.len > self.bytes.len - self.len) return error.NoSpace;
        @memcpy(self.bytes[self.len..][0..bytes.len], bytes);
        self.len += bytes.len;
    }

    pub fn word(self: *Buffer, value: u32) error{NoSpace}!void {
        var bytes: [4]u8 = undefined;
        std.mem.writeInt(u32, &bytes, value, .little);
        try self.put(&bytes);
    }
};

pub fn emit(slot: []u8, target: abi.Target, op: abi.Op) ![]const u8 {
    var out: Buffer = .{ .bytes = slot[0..@min(slot.len, slot_size)] };
    switch (target) {
        .aarch64 => try @import("aarch64.zig").emit(&out, op),
        .sysv, .win64 => try @import("x86_64.zig").emit(&out, op, target == .sysv),
    }
    return out.bytes[0..out.len];
}
