const std = @import("std");
const Engine = @import("live_form").Engine;
const ViewNode = @import("live_form").ViewNode;

pub fn main(init: std.process.Init) u8 {
    run(init) catch |err| {
        var error_buffer: [256]u8 = undefined;
        var stderr = std.Io.File.stderr().writer(init.io, &error_buffer);
        stderr.interface.print("zig-live-form: {s}\n", .{@errorName(err)}) catch {};
        stderr.interface.flush() catch {};
        return 1;
    };
    return 0;
}

fn run(init: std.process.Init) !void {
    const args = try init.minimal.args.toSlice(init.arena.allocator());
    if (args.len != 2 or !std.mem.eql(u8, args[1], "snapshot")) return error.ExpectedSnapshotCommand;
    const allocator = init.gpa;
    const engine = try allocator.create(Engine);
    defer allocator.destroy(engine);
    engine.* = .{};
    var read_buffer: [4096]u8 = undefined;
    var stream = std.Io.File.stdin().reader(init.io, &read_buffer);
    const bytes = try stream.interface.allocRemaining(allocator, .limited(engine.staging.len + 1));
    defer allocator.free(bytes);
    if (bytes.len > engine.staging.len) return error.InputTooLarge;
    @memcpy(engine.staging[0..bytes.len], bytes);
    if (engine.load(bytes.len) != .loaded) return error.DocumentRejected;
    const views = try allocator.alloc(ViewNode, engine.displayCount());
    defer allocator.free(views);
    for (views, 0..) |*view, i| view.* = engine.displayNode(i).?;
    var output_buffer: [4096]u8 = undefined;
    var stdout = std.Io.File.stdout().writer(init.io, &output_buffer);
    try std.json.Stringify.value(.{
        .schema = @as(u8, 1),
        .generation = engine.rev,
        .nodes = views,
    }, .{}, &stdout.interface);
    try stdout.interface.writeByte('\n');
    try stdout.interface.flush();
}
