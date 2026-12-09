//! Standalone test frontend for bounded source-backed anchor admission.
const std = @import("std");
const anchor = @import("anchor_source.zig");

const Input = struct {
    source: []const u8,
    document_path: []const u8,
    tag: anchor.Span,
};

pub fn main(init: std.process.Init) !void {
    const a = init.arena.allocator();
    var input_buffer: [4096]u8 = undefined;
    var input = std.Io.File.stdin().reader(init.io, &input_buffer);
    const input_json = try input.interface.allocRemaining(a, .limited(128 * 1024));
    const req = try std.json.parseFromSliceLeaky(Input, a, input_json, .{});
    var output_buffer: [4096]u8 = undefined;
    var output = std.Io.File.stdout().writer(init.io, &output_buffer);
    const observed = anchor.admitAt(a, req.source, req.document_path, req.tag) catch |err| {
        if (err == error.OutOfMemory) return err;
        try std.json.Stringify.value(.{ .schema = 1, .status = "refused", .reason = @errorName(err) }, .{}, &output.interface);
        try output.interface.writeByte('\n');
        return output.interface.flush();
    };
    try std.json.Stringify.value(.{
        .schema = 1,
        .status = "admitted",
        .tag = observed.tag,
        .href_name = observed.href_name,
        .href_value = observed.href_value,
        .href = observed.href.slice(),
        .path = observed.path.slice(),
        .source_sha256 = std.fmt.bytesToHex(observed.source_sha256, .lower),
    }, .{}, &output.interface);
    try output.interface.writeByte('\n');
    return output.interface.flush();
}
