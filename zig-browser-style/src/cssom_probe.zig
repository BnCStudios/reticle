//! Local, bounded CSSOM specified-value probe. stdin: property NUL value.
const std = @import("std");
const cascade = @import("cascade");

pub fn main(init: std.process.Init) u8 {
    run(init) catch return 2;
    return 0;
}

fn run(init: std.process.Init) !void {
    var input_buffer: [512]u8 = undefined;
    var output_buffer: [512]u8 = undefined;
    var input = std.Io.File.stdin().reader(init.io, &input_buffer);
    const payload = try input.interface.allocRemaining(init.arena.allocator(), .limited(2048));
    const separator = std.mem.indexOfScalar(u8, payload, 0) orelse return error.InvalidInput;
    if (std.mem.indexOfScalar(u8, payload[separator + 1 ..], 0) != null) return error.InvalidInput;
    const answer = cascade.specifiedValue(payload[0..separator], payload[separator + 1 ..]);
    var output = std.Io.File.stdout().writer(init.io, &output_buffer);
    switch (answer) {
        .valid => |serialized| {
            const roundtrip = cascade.specifiedValue(payload[0..separator], serialized.slice());
            if (roundtrip != .valid or !std.mem.eql(u8, roundtrip.valid.slice(), serialized.slice())) return error.NonIdempotent;
            try std.json.Stringify.value(.{ .status = "valid", .serialized = serialized.slice() }, .{}, &output.interface);
        },
        .invalid => try std.json.Stringify.value(.{ .status = "invalid", .serialized = "" }, .{}, &output.interface),
        .unsupported => try std.json.Stringify.value(.{ .status = "unsupported", .serialized = "" }, .{}, &output.interface),
    }
    try output.interface.writeByte('\n');
    try output.interface.flush();
}
