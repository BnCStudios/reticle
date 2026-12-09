//! Bounded local stdin protocol: property NUL specified NUL explicit JSON context.
const std = @import("std");
const css = @import("cssom_computed.zig");
pub fn main(init: std.process.Init) u8 {
    run(init) catch return 2;
    return 0;
}
fn run(init: std.process.Init) !void {
    var input_buffer: [1024]u8 = undefined;
    var output_buffer: [1024]u8 = undefined;
    var input = std.Io.File.stdin().reader(init.io, &input_buffer);
    const payload = try input.interface.allocRemaining(init.arena.allocator(), .limited(16384));
    var sections = std.mem.splitScalar(u8, payload, 0);
    const property = sections.next() orelse return error.InvalidInput;
    const source = sections.next() orelse return error.InvalidInput;
    const context_raw = sections.next() orelse return error.InvalidInput;
    if (sections.next() != null or property.len > 96) return error.InvalidInput;
    const context = try std.json.parseFromSliceLeaky(css.Context, init.arena.allocator(), context_raw, .{ .max_value_len = 1024 });
    const r = css.computed(property, source, context);
    var output = std.Io.File.stdout().writer(init.io, &output_buffer);
    try std.json.Stringify.value(.{
        .status = @tagName(r.status),
        .supported = r.supported,
        .computed_property_exposed = r.computed_property_exposed,
        .computed = r.computed.slice(),
        .computed_roundtrip = r.computed_roundtrip.slice(),
    }, .{}, &output.interface);
    try output.interface.writeByte('\n');
    try output.interface.flush();
}
