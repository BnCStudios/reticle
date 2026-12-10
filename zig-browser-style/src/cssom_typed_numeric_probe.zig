//! Transport for the actual bounded Typed OM numeric objects.
const std = @import("std");
const typed = @import("cssom_typed_numeric.zig");
const Decl = @import("cssom_declarations.zig");
const Request = struct {
    mode: enum { unit, factory, property, declaration, math },
    value: f64 = 0,
    unit: []const u8 = "number",
    assign: ?f64 = null,
    to: ?[]const u8 = null,
    property: []const u8 = "",
    source: []const u8 = "",
    entries: []const Entry = &.{},
    equals: []const u8 = &.{},
    target: ?u8 = null,
};
const Entry = struct {
    op: typed.Op,
    unit: []const u8 = "number",
    value: f64 = 0,
    from_factory: bool = false,
    arithmetic: bool = false,
    args: []const u8 = &.{},
};
const Response = struct {
    fault: ?[]const u8 = null,
    op: ?typed.Op = null,
    value: ?f64 = null,
    unit: ?[]const u8 = null,
    powers: ?[7]i8 = null,
    percent_hint: ?typed.Base = null,
    serialized: ?[]const u8 = null,
    equal: ?bool = null,
};

pub fn main(init: std.process.Init) u8 {
    run(init) catch return 2;
    return 0;
}

fn result(r: Request, serial: *[256]u8) typed.Fault!Response {
    if (r.mode == .math) {
        if (r.entries.len > 64 or r.entries.len == 0) return error.Unsupported;
        var s: typed.Store = .{};
        for (r.entries) |node| {
            _ = if (node.op == .unit)
                try s.append(if (node.from_factory) try typed.Value.factory(node.unit, node.value) else try typed.Value.init(node.value, node.unit))
            else if (node.arithmetic)
                try s.arithmetic(node.op, node.args)
            else
                try s.make(node.op, node.args);
        }
        const chosen = r.target orelse @as(u8, @intCast(s.len - 1));
        const op = try s.kind(chosen);
        const numeric_type = try s.numericType(chosen);
        var out: Response = .{ .op = op, .powers = numeric_type.powers, .percent_hint = numeric_type.percent_hint };
        if (op == .unit) {
            const v = try s.value(chosen);
            out.value = v.magnitude;
            out.unit = @tagName(v.unit);
        }
        if (r.equals.len > 0) {
            out.equal = true;
            for (r.equals) |other| out.equal = out.equal.? and s.equals(chosen, other);
        }
        return out;
    }
    var v = switch (r.mode) {
        .unit => try typed.Value.init(r.value, r.unit),
        .factory => try typed.Value.factory(r.unit, r.value),
        .property => try typed.parseProperty(r.property, r.source),
        .declaration => value: {
            var block: Decl.Block = .{};
            block.setText(r.source) catch return error.Unsupported;
            break :value try typed.fromDeclaration(&block, r.property);
        },
        .math => unreachable,
    };
    if (r.assign) |next| try v.set(next);
    if (r.to) |u| v = try v.to(u);
    const text = try v.serialize();
    @memcpy(serial[0..text.len], text.slice());
    return .{ .op = .unit, .value = v.magnitude, .unit = @tagName(v.unit), .powers = v.numericType().powers, .serialized = serial[0..text.len] };
}
fn run(init: std.process.Init) !void {
    var input_buffer: [1024]u8 = undefined;
    var output_buffer: [1024]u8 = undefined;
    var input = std.Io.File.stdin().reader(init.io, &input_buffer);
    const bytes = try input.interface.allocRemaining(init.arena.allocator(), .limited(32768));
    const json = try std.json.parseFromSliceLeaky(Request, init.arena.allocator(), bytes, .{ .max_value_len = 4096, .allocate = .alloc_always });
    var scratch: [256]u8 = undefined;
    const reply = result(json, &scratch) catch |err| Response{ .fault = @errorName(err) };
    var output = std.Io.File.stdout().writer(init.io, &output_buffer);
    try std.json.Stringify.value(reply, .{}, &output.interface);
    try output.interface.flush();
}
