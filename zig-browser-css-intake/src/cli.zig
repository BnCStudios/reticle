const std = @import("std");
const core = @import("intake");

pub fn main(init: std.process.Init) u8 {
    run(init) catch |err| {
        var error_buffer: [256]u8 = undefined;
        var stderr = std.Io.File.stderr().writer(init.io, &error_buffer);
        stderr.interface.print("zig-css-intake: {s}\n", .{@errorName(err)}) catch {};
        stderr.interface.flush() catch {};
        return 1;
    };
    return 0;
}

fn run(init: std.process.Init) !void {
    const args = try init.minimal.args.toSlice(init.arena.allocator());
    if (args.len != 2 or !std.mem.eql(u8, args[1], "snapshot")) return error.ExpectedSnapshotCommand;
    const allocator = init.gpa;
    var read_buffer: [4096]u8 = undefined;
    var stream = std.Io.File.stdin().reader(init.io, &read_buffer);
    const bytes = try stream.interface.allocRemaining(allocator, .limited(core.max_input + 1));
    defer allocator.free(bytes);
    const frame = try allocator.create(core.Frame);
    defer allocator.destroy(frame);
    try core.build(allocator, bytes, .{ .width = 640, .height = 480 }, frame);
    const Out = struct { box: core.StyledBox, text: []const u8 };
    const count = frame.result.boxes_written;
    const items = try allocator.alloc(Out, count);
    defer allocator.free(items);
    for (frame.boxes[0..count], items) |box, *item| item.* = .{ .box = box, .text = frame.label(box.geometry.id).? };
    var output_buffer: [4096]u8 = undefined;
    var stdout = std.Io.File.stdout().writer(init.io, &output_buffer);
    try std.json.Stringify.value(.{
        .schema = "zig-css-intake/1",
        .document_height = frame.result.document_height,
        .boxes = items,
        .lines = frame.lines[0..frame.result.lines_written],
    }, .{}, &stdout.interface);
    try stdout.interface.writeByte('\n');
    try stdout.interface.flush();
}
