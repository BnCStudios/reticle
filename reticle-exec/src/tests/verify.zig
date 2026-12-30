const std = @import("std");
const abi = @import("../abi.zig");
const buffer = @import("../emit/buffer.zig");
const verify = @import("../verify.zig").verify;

test "reject every bit flip and malformed length" {
    for (std.enums.values(abi.Target)) |target| {
        for (std.enums.values(abi.Op)) |op| {
            var bytes: [buffer.slot_size]u8 = @splat(0);
            const code = try buffer.emit(&bytes, target, op);
            try verify(target, op, code);
            for (bytes[0..code.len]) |*byte| {
                for (0..8) |bit| {
                    const mask = @as(u8, 1) << @intCast(bit);
                    byte.* ^= mask;
                    try std.testing.expectError(error.InvalidCode, verify(target, op, code));
                    byte.* ^= mask;
                }
            }
            for (0..code.len) |n| try std.testing.expectError(error.InvalidCode, verify(target, op, code[0..n]));
            try std.testing.expectError(error.InvalidCode, verify(target, op, bytes[0 .. code.len + 1]));
            for (std.enums.values(abi.Op)) |other| {
                if (other != op) try std.testing.expectError(error.InvalidCode, verify(target, other, code));
            }
        }
    }
}
