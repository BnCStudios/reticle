//! Read-only standards snapshot geometry evidence for an exact WPT fixture.
const std = @import("std");
const intake = @import("intake");
const layout = @import("layout");
const dom = @import("dom");

pub fn main(init: std.process.Init) u8 {
    run(init) catch |err| {
        var buf: [256]u8 = undefined;
        var errout = std.Io.File.stderr().writer(init.io, &buf);
        errout.interface.print("physical-geometry-probe: {s}\n", .{@errorName(err)}) catch {};
        errout.interface.flush() catch {};
        return 1;
    };
    return 0;
}

fn run(init: std.process.Init) !void {
    var arena: std.heap.ArenaAllocator = .init(init.gpa);
    defer arena.deinit();
    const a = arena.allocator();
    var input_buffer: [4096]u8 = undefined;
    var input = std.Io.File.stdin().reader(init.io, &input_buffer);
    const source = try input.interface.allocRemaining(a, .limited(intake.max_input));
    const parsed = try dom.parse(a, source, .{ .bytes = intake.max_input, .nodes = intake.max_snapshot_nodes, .depth = 64 });
    const frame = try a.create(intake.Frame);
    frame.* = .{};
    var receipt: intake.Certification = .{};
    try intake.buildWithPreferences(a, source, .{ .width = 800, .height = 600, .outer = 0, .padding = 0, .gap = 0 }, .{ .body_geometry = .standards_block_fixture }, null, &receipt, frame);
    const Item = struct { source_name_offset: usize, rect: layout.Rect, fraction: ?layout.VerticalGeometry };
    const rows = try a.alloc(Item, frame.result.boxes_written);
    for (frame.boxes[0..frame.result.boxes_written], rows) |box, *row| {
        const id = box.geometry.id;
        if (id == 0 or id > parsed.nodes.len) return error.UnmappedBox;
        const node = parsed.nodes[id - 1];
        if (node.kind != .element) return error.UnmappedBox;
        const pos = @intFromPtr(node.value.ptr);
        const begin = @intFromPtr(source.ptr);
        if (pos < begin or pos - begin >= source.len) return error.UnmappedBox;
        row.* = .{
            .source_name_offset = pos - begin,
            .rect = box.geometry.rect,
            .fraction = box.geometry.precise,
        };
    }
    var out_buf: [4096]u8 = undefined;
    var out = std.Io.File.stdout().writer(init.io, &out_buf);
    try std.json.Stringify.value(.{ .document_sha256 = receipt.document_sha256, .geometry = rows }, .{}, &out.interface);
    try out.interface.flush();
}
