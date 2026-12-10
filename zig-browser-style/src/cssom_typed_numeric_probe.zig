//! Transport for the actual bounded Typed OM numeric objects.
const std = @import("std");
const typed = @import("cssom_typed_numeric.zig");
const parser = @import("cssom_typed_numeric_parser.zig");
const Decl = @import("cssom_declarations.zig");
const Request = struct {
    mode: enum { unit, factory, property, declaration, math, numeric_parse },
    value: f64 = 0,
    unit: []const u8 = "number",
    assign: ?f64 = null,
    to: ?[]const u8 = null,
    to_sum: ?[]const []const u8 = null,
    property: []const u8 = "",
    source: []const u8 = "",
    entries: []const Entry = &.{},
    equals: []const u8 = &.{},
    target: ?u8 = null,
    method: ?typed.Store.Method = null,
    arguments: []const u8 = &.{},
    export_tree: bool = false,
    serialize_math: bool = false,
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
    terms: ?[]const typed.Value = null,
    tree: ?[]const Object = null,
};

const Object = struct {
    op: typed.Op,
    value: ?f64 = null,
    unit: ?typed.Unit = null,
    powers: [7]i8,
    percent_hint: ?typed.Base = null,
    args: [8]u16 = @splat(0),
    len: usize = 0,
};
const Graph = struct {
    objects: [96]Object = undefined,
    len: usize = 0,
    budget: usize = 192,
    fn build(g: *Graph, s: *const typed.Store, at: u8) typed.Fault!u8 {
        if (g.len == g.objects.len or g.budget == 0) return error.Unsupported;
        g.budget -= 1;
        const id: u8 = @intCast(g.len);
        g.len += 1;
        const typ = try s.numericType(at);
        const shape = try s.kind(at);
        var out: Object = .{ .op = shape, .powers = typ.powers, .percent_hint = typ.percent_hint };
        if (shape == .unit) {
            const n = try s.value(at);
            out.value = n.magnitude;
            out.unit = n.unit;
        }
        const children = try s.childIndexes(at);
        for (children, out.args[0..children.len]) |a, *dest| dest.* = try g.build(s, a);
        out.len = children.len;
        g.objects[id] = out;
        return id;
    }
};
pub fn main(init: std.process.Init) u8 {
    run(init) catch return 2;
    return 0;
}

fn result(r: Request, serial: *[256]u8, terms: *typed.ConvertedSum, graph: *Graph) typed.Fault!Response {
    if (r.mode == .math or r.mode == .numeric_parse) {
        if (r.mode == .math and (r.entries.len > 64 or r.entries.len == 0)) return error.Unsupported;
        var s: typed.Store = .{};
        for (r.entries) |node| {
            _ = if (node.op == .unit)
                try s.append(if (node.from_factory) try typed.Value.factory(node.unit, node.value) else try typed.Value.init(node.value, node.unit))
            else if (node.arithmetic)
                try s.arithmetic(node.op, node.args)
            else
                try s.make(node.op, node.args);
        }
        const receiver = if (r.mode == .numeric_parse) try parser.parse(&s, r.source) else r.target orelse @as(u8, @intCast(s.len - 1));
        const chosen = if (r.method) |m| try s.apply(m, receiver, r.arguments) else receiver;
        if (r.to_sum) |order| {
            terms.* = try s.toSum(chosen, order);
            var ty = terms.items[0].numericType();
            for (terms.values()[1..]) |entry| ty = try ty.add(entry.numericType());
            return .{ .op = .sum, .powers = ty.powers, .percent_hint = ty.percent_hint, .terms = terms.values() };
        }
        if (r.to) |unit| {
            const v = try s.to(chosen, unit);
            return .{ .op = .unit, .value = v.magnitude, .unit = @tagName(v.unit), .powers = v.numericType().powers };
        }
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
        if (r.serialize_math) {
            const serialized = try parser.serialize(&s, chosen);
            @memcpy(serial[0..serialized.len], serialized.slice());
            out.serialized = serial[0..serialized.len];
        }
        if (r.export_tree) {
            _ = try graph.build(&s, chosen);
            out.tree = graph.objects[0..graph.len];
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
        .math, .numeric_parse => unreachable,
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
    var terms: typed.ConvertedSum = undefined;
    var graph: Graph = .{};
    const reply = result(json, &scratch, &terms, &graph) catch |err| Response{ .fault = @errorName(err) };
    var output = std.Io.File.stdout().writer(init.io, &output_buffer);
    if (reply.terms != null or reply.tree != null) {
        try std.json.Stringify.value(reply, .{}, &output.interface);
    } else {
        // Preserve the existing probe's exact result schema for old modes.
        try std.json.Stringify.value(.{
            .fault = reply.fault,
            .op = reply.op,
            .value = reply.value,
            .unit = reply.unit,
            .powers = reply.powers,
            .percent_hint = reply.percent_hint,
            .serialized = reply.serialized,
            .equal = reply.equal,
        }, .{}, &output.interface);
    }
    try output.interface.flush();
}
