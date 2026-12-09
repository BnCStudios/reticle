const std = @import("std");
const live = @import("live_form");
const paint = @import("painted_frame");

pub fn main(init: std.process.Init) !void {
    const args = try init.minimal.args.toSlice(init.arena.allocator());
    if (args.len != 2) return error.ExpectedSvgOrGeometry;
    const svg = std.mem.eql(u8, args[1], "svg");
    if (!svg and !std.mem.eql(u8, args[1], "geometry")) return error.ExpectedSvgOrGeometry;

    const engine = try init.gpa.create(live.Engine);
    defer init.gpa.destroy(engine);
    engine.* = .{};
    const frame = try init.gpa.create(paint.Frame);
    defer init.gpa.destroy(frame);
    frame.* = .{};

    var input_buffer: [2048]u8 = undefined;
    var input = std.Io.File.stdin().reader(init.io, &input_buffer);
    const html = try input.interface.allocRemaining(init.gpa, .limited(live.input_cap + 1));
    defer init.gpa.free(html);
    if (html.len > live.input_cap) return error.InputTooLarge;
    @memcpy(engine.staging[0..html.len], html);
    if (engine.load(html.len) != .loaded) return error.DocumentRejected;
    try frame.capture(engine, .{ .width = 450, .height = 240, .outer = 16, .padding = 8, .gap = 8, .cell_width = 10, .line_height = 18 });

    var output_buffer: [8192]u8 = undefined;
    var output = std.Io.File.stdout().writer(init.io, &output_buffer);
    if (svg) try frame.writeSvg(&output.interface) else try frame.writeGeometry(&output.interface);
    try output.interface.flush();
}
