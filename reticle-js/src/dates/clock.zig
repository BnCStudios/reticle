//! Real time, for an embedder that has any.

const std = @import("std");

pub const Clock = struct {
    ctx: *anyopaque,
    /// Microseconds since some moment. They never run backwards.
    steady_us: *const fn (ctx: *anyopaque) u64,
    /// Milliseconds since 1970, as the computer is set.
    epoch_ms: *const fn (ctx: *anyopaque) i64,

    /// The time of the computer. `io` must outlive every engine that gets this.
    pub fn ofComputer(io: *const std.Io) Clock {
        const Computer = struct {
            fn steadyUs(ctx: *anyopaque) u64 {
                const own: *const std.Io = @ptrCast(@alignCast(ctx));
                return std.math.lossyCast(u64, @divFloor(std.Io.Timestamp.now(own.*, .awake).nanoseconds, std.time.ns_per_us));
            }

            fn epochMs(ctx: *anyopaque) i64 {
                const own: *const std.Io = @ptrCast(@alignCast(ctx));
                return std.Io.Timestamp.now(own.*, .real).toMilliseconds();
            }
        };
        return .{ .ctx = @constCast(io), .steady_us = Computer.steadyUs, .epoch_ms = Computer.epochMs };
    }

    pub fn epochMs(self: Clock) i64 {
        return self.epoch_ms(self.ctx);
    }
};

/// What has passed since a moment. Nothing ever does without a clock.
pub const Since = struct {
    clock: ?Clock = null,
    from_us: u64 = 0,

    pub fn start(clock: ?Clock) Since {
        return .{ .clock = clock, .from_us = if (clock) |c| c.steady_us(c.ctx) else 0 };
    }

    pub fn us(self: Since) u64 {
        const c = self.clock orelse return 0;
        return c.steady_us(c.ctx) -| self.from_us;
    }

    pub fn ms(self: Since) u64 {
        return self.us() / std.time.us_per_ms;
    }

    /// The whole milliseconds, which do not count from then on.
    pub fn takeMs(self: *Since) u64 {
        const passed = self.ms();
        self.from_us += passed * std.time.us_per_ms;
        return passed;
    }
};
