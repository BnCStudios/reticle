const std = @import("std");
const intake = @import("intake");
var storage: [512 * 1024]u8 = undefined;
var frame: intake.Frame = .{};

export fn inspect(ptr: [*]const u8, len: usize) usize {
    if (len > intake.max_input) return 0;
    var fixed = std.heap.FixedBufferAllocator.init(&storage);
    intake.build(fixed.allocator(), ptr[0..len], .{ .width = 640, .height = 480 }, &frame) catch return 0;
    return if (frame.result.boxes_written == 0) 1 else 1 + frame.boxes[0].geometry.id;
}
