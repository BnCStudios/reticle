//! Optional diagnostic output for archive proofs. The pure intake boundary
//! must not depend on a host kernel, global I/O backend or stderr.
const builtin = @import("builtin");
const std = @import("std");

pub fn log(comptime format: []const u8, args: anytype) void {
    if (comptime builtin.os.tag != .freestanding) std.debug.print(format, args);
}
