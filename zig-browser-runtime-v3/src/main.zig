const std = @import("std");
const live = @import("live_form");
const paint = @import("painted_frame");
const transport = @import("transport.zig");

pub fn main(init: std.process.Init) u8 {
    run(init) catch |err| {
        var buffer: [256]u8 = undefined;
        var stderr = std.Io.File.stderr().writer(init.io, &buffer);
        if (err == error.InvalidPort) {
            stderr.interface.writeAll("usage: zig-browser-runtime PORT (IPv4 loopback /fixture only)\n") catch {};
        } else {
            stderr.interface.print("zig-browser-runtime: {s}\n", .{@errorName(err)}) catch {};
        }
        stderr.interface.flush() catch {};
        return if (err == error.InvalidPort) 2 else 1;
    };
    return 0;
}

fn run(init: std.process.Init) !void {
    const args = try init.minimal.args.toSlice(init.arena.allocator());
    if (args.len != 2) return error.InvalidPort;
    for (args[1]) |byte| if (byte < '0' or byte > '9') return error.InvalidPort;
    const port = std.fmt.parseInt(u16, args[1], 10) catch return error.InvalidPort;
    var scratch: transport.Scratch = undefined;
    const html = try transport.fetch(init.io, port, &scratch);
    if (html.len > live.input_cap) return error.InputLimit;

    const engine = try init.gpa.create(live.Engine);
    defer init.gpa.destroy(engine);
    engine.* = .{};
    @memcpy(engine.staging[0..html.len], html);
    if (engine.load(html.len) != .loaded) return error.DocumentRejected;
    const frame = try init.gpa.create(paint.Frame);
    defer init.gpa.destroy(frame);
    frame.* = .{};
    try frame.capture(engine, .{ .width = 450, .height = 240, .outer = 16, .padding = 8, .gap = 8, .cell_width = 10, .line_height = 18 });

    // Prepare the entire immutable snapshot before writing its first byte.
    var svg = std.Io.Writer.Allocating.init(init.gpa);
    defer svg.deinit();
    try frame.writeSvg(&svg.writer);
    const Action = struct { id: u32, name: []const u8, rect: @FieldType(paint.ActionGeometry, "rect") };
    var actions: [frame.actions.len]Action = undefined;
    for (frame.actions[0..frame.action_count], 0..) |action, index| {
        const node = engine.displayNode(action.id - 1) orelse return error.InvalidProjection;
        if (node.action != action.id) return error.InvalidProjection;
        actions[index] = .{ .id = action.id, .name = node.text, .rect = action.rect };
    }
    var snapshot = std.Io.Writer.Allocating.init(init.gpa);
    defer snapshot.deinit();
    try std.json.Stringify.value(.{
        .schema = @as(u8, 1),
        .generation = frame.generation,
        .viewport = .{ .width = frame.options.width, .height = frame.options.height },
        .actions = actions[0..frame.action_count],
        .svg = svg.written(),
    }, .{}, &snapshot.writer);
    var buffer: [8192]u8 = undefined;
    var stdout = std.Io.File.stdout().writer(init.io, &buffer);
    try stdout.interface.writeAll(snapshot.written());
    try stdout.interface.writeByte('\n');
    try stdout.interface.flush();
}
