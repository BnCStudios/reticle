//! The numbers of `Math.random`, and unpredictable bytes from an embedder that has any.

const std = @import("std");

pub const Entropy = struct {
    ctx: *anyopaque,
    /// Fills all of `out` with bytes that nobody can predict, or fails.
    fill: *const fn (ctx: *anyopaque, out: []u8) anyerror!void,

    /// That of the computer. `io` must outlive every engine that gets this.
    pub fn ofComputer(io: *const std.Io) Entropy {
        const Computer = struct {
            fn fill(ctx: *anyopaque, out: []u8) anyerror!void {
                const own: *const std.Io = @ptrCast(@alignCast(ctx));
                try own.randomSecure(out);
            }
        };
        return .{ .ctx = @constCast(io), .fill = Computer.fill };
    }
};

/// What `Math.random` goes through. Nobody must be able to tell from it what else `Entropy` gave.
pub const Numbers = struct {
    generator: std.Random.Xoshiro256,

    /// The same numbers for the same `seed`, unless there is entropy.
    pub fn start(entropy: ?Entropy, seed: u64) Numbers {
        var bytes: [8]u8 = undefined;
        const source = entropy orelse return .{ .generator = .init(seed) };
        source.fill(source.ctx, &bytes) catch return .{ .generator = .init(seed) };
        return .{ .generator = .init(std.mem.readInt(u64, &bytes, .little)) };
    }

    /// From 0 to below 1, in steps of 2^-53.
    pub fn next(self: *Numbers) f64 {
        return @as(f64, @floatFromInt(self.generator.next() >> 11)) * 0x1p-53;
    }
};
