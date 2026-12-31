const std = @import("std");
const abi = @import("../abi.zig");
const buffer = @import("../emit/buffer.zig");
const verify = @import("../verify.zig").verify;

test "golden instruction vectors and exact buffer limits" {
    for (std.enums.values(abi.Target)) |target| {
        for (std.enums.values(abi.Op)) |op| {
            var bytes: [buffer.slot_size]u8 = undefined;
            const code = try buffer.emit(&bytes, target, op);
            try verify(target, op, code);
            const size = code.len;
            _ = try buffer.emit(bytes[0..size], target, op);
            try std.testing.expectError(error.NoSpace, buffer.emit(bytes[0 .. size - 1], target, op));
        }
    }
}
