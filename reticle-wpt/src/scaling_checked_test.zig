//! Loses memory on purpose and expects `Checked` to tell. `zig build test` runs this as a program
//! of its own, since a test in which an error is logged fails.

const std = @import("std");
const checked = @import("scaling_checked.zig");
const Guard = @import("scaling_guard.zig").Guard;

pub const std_options: std.Options = .{ .logFn = checked.log };

const Use = enum { clean, leak, double_free, wrong_size };

pub fn main(init: std.process.Init) !void {
    // A clean use comes last too, as no error may stay for the next one.
    for ([_]Use{ .clean, .leak, .double_free, .wrong_size, .clean }) |use| {
        var memory: checked.Checked = .{};
        var guard: Guard = .init(memory.allocator(), init.io, 1 << 20, std.time.ns_per_min);
        const a = guard.allocator();
        const first = try a.create([16]u8);
        const second = try a.create([16]u8);
        a.destroy(first);
        switch (use) {
            .clean => a.destroy(second),
            .leak => {},
            // The guard counts the same block twice, and so has nothing left.
            .double_free => a.destroy(first),
            .wrong_size => a.free(second[0..15]),
        }
        const live = guard.live;
        const lost = memory.finish();
        if (use == .double_free and live != 0) std.process.fatal("{t}: the guard has {d} bytes", .{ use, live });
        const expected: ?[]const u8 = switch (use) {
            .clean => null,
            .leak => "memory was never freed",
            .double_free, .wrong_size => "memory was freed twice or with another size",
        };
        if (!std.mem.eql(u8, expected orelse "", lost orelse "")) std.process.fatal("{t}: {s}", .{ use, lost orelse "nothing" });
    }
}
