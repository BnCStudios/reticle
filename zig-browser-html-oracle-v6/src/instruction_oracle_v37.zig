// Test-only frontend for the opt-in HTML processing instruction oracle.
const std = @import("std");
const browser = @import("browser_tree.zig");

pub fn main(init: std.process.Init) !void {
    const a = init.arena.allocator();
    const limits: browser.Limits = .{ .nodes = 4096, .depth = 128 };
    var input_buffer: [4096]u8 = undefined;
    var input = std.Io.File.stdin().reader(init.io, &input_buffer);
    const source = try input.interface.allocRemaining(a, .limited(limits.bytes + 1));
    var output_buffer: [4096]u8 = undefined;
    var output = std.Io.File.stdout().writer(init.io, &output_buffer);
    const rows = browser.parseDomIncludingProcessingInstructions(a, source, limits) catch |err| {
        if (err == error.OutOfMemory) return err;
        try std.json.Stringify.value(.{ .schema = 1, .parse_error = @errorName(err) }, .{}, &output.interface);
        try output.interface.writeByte('\n');
        return output.interface.flush();
    };
    try std.json.Stringify.value(.{ .schema = 1, .rows = rows }, .{}, &output.interface);
    try output.interface.writeByte('\n');
    try output.interface.flush();
}
