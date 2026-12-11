//! Local bounded declaration/CSSOM proof protocol for gap-rule state.
const std = @import("std");
const declaration = @import("cssom_declarations.zig");
const values = @import("cssom_values.zig");
const computed = @import("cssom_computed.zig");
const Requests = struct {
    rule: enum { row, column, both },
    parts: ?[3][]const u8 = null,
};
pub fn main(init: std.process.Init) u8 {
    run(init) catch return 2;
    return 0;
}
fn run(init: std.process.Init) !void {
    var input_buffer: [1024]u8 = undefined;
    var output_buffer: [1024]u8 = undefined;
    var input = std.Io.File.stdin().reader(init.io, &input_buffer);
    const payload = try input.interface.allocRemaining(init.arena.allocator(), .limited(4096));
    const request = try std.json.parseFromSliceLeaky(Requests, init.arena.allocator(), payload, .{ .max_value_len = 1024 });
    var block: declaration.Block = .{};
    const property = switch (request.rule) {
        .row => "row-rule",
        .column => "column-rule",
        .both => "rule",
    };
    const native = if (request.parts) |parts| blk: {
        const members: [3][]const u8 = switch (request.rule) {
            .row => .{ "row-rule-width", "row-rule-style", "row-rule-color" },
            .column => .{ "column-rule-width", "column-rule-style", "column-rule-color" },
            .both => .{ "rule-width", "rule-style", "rule-color" },
        };
        for (members, parts) |member, part| {
            try block.set(member, part, "");
            if ((try block.get(member)).value.slice().len == 0) return error.InvalidInput;
        }
        break :blk (try values.gapShorthandFromLonghands(parts, .{ .current_color = "rgb(0, 0, 0)" })) orelse values.Serial{};
    } else blk: {
        const result = computed.computed(property, "initial", .{});
        if (result.status != .valid) return error.InvalidInput;
        try block.set(property, result.computed.slice(), "");
        break :blk result.computed;
    };
    const specified = (try block.get(property)).value;
    var output = std.Io.File.stdout().writer(init.io, &output_buffer);
    try std.json.Stringify.value(.{ .computed = native.slice(), .specified = specified.slice() }, .{}, &output.interface);
    try output.interface.writeByte('\n');
    try output.interface.flush();
}
