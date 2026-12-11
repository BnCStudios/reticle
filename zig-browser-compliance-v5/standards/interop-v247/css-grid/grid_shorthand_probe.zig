//! Bounded local declaration-state proof for exact Grid shorthand WPT calls.
const std = @import("std");
const css = @import("cssom_declarations.zig");
const values = @import("cssom_values.zig");
const Request = struct {
    property: []const u8,
    raw: []const u8,
    longhands: []const []const u8,
    setup: []const struct { property: []const u8, raw: []const u8, priority: []const u8 = "" } = &.{},
};
pub fn main(init: std.process.Init) u8 {
    run(init) catch return 2;
    return 0;
}
fn run(init: std.process.Init) !void {
    var input_buffer: [1024]u8 = undefined;
    var output_buffer: [1024]u8 = undefined;
    var input = std.Io.File.stdin().reader(init.io, &input_buffer);
    const payload = try input.interface.allocRemaining(init.arena.allocator(), .limited(12_288));
    const request = try std.json.parseFromSliceLeaky(Request, init.arena.allocator(), payload, .{ .max_value_len = 1024 });
    if (request.longhands.len > 8 or request.setup.len > 8) return error.InvalidInput;
    var block: css.Block = .{};
    for (request.setup) |x| try block.set(x.property, x.raw, x.priority);
    var before_storage: [8192]u8 = undefined;
    var after_storage: [8192]u8 = undefined;
    const pre_len = block.len;
    const before = try block.serialize(&before_storage);
    const admitted = blk: {
        block.set(request.property, request.raw, "") catch |err| {
            if (err == error.Unsupported) break :blk false;
            return err;
        };
        break :blk true;
    };
    const set_len = block.len;
    const sh = (try block.get(request.property)).value;
    const accepted = values.specified(request.property, request.raw) == .valid;
    var saved: [8]values.Serial = undefined;
    var rebound: [8]values.Serial = undefined;
    for (request.longhands, 0..) |name, i| {
        saved[i] = (try block.get(name)).value;
        var only = block;
        _ = try only.remove(name);
        try only.set(name, saved[i].slice(), "");
        rebound[i] = (try only.get(name)).value;
    }
    for (request.longhands) |name| _ = try block.remove(name);
    const after = try block.serialize(&after_storage);
    var written: [8][]const u8 = undefined;
    var roundtrips: [8][]const u8 = undefined;
    for (saved[0..request.longhands.len], rebound[0..request.longhands.len], 0..) |*value, *again, i| {
        written[i] = value.slice();
        roundtrips[i] = again.slice();
    }
    var output = std.Io.File.stdout().writer(init.io, &output_buffer);
    try std.json.Stringify.value(.{
        .accepted = accepted,
        .declaration_admitted = admitted,
        .shorthand = sh.slice(),
        .values = written[0..request.longhands.len],
        .roundtrips = roundtrips[0..request.longhands.len],
        .before_count = pre_len,
        .set_count = set_len,
        .after_count = block.len,
        .before_text = before,
        .after_text = after,
    }, .{}, &output.interface);
    try output.interface.writeByte('\n');
    try output.interface.flush();
}
