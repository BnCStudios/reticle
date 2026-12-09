//! Local Testharness cascade adapter for closed exact author-layer fixtures.
const std = @import("std");
const cascade = @import("cascade");
const media = @import("media.zig");
const layer = @import("layer_plan.zig");

pub fn main(init: std.process.Init) u8 {
    run(init) catch |err| {
        std.debug.print("layer probe: {s}\n", .{@errorName(err)});
        return 2;
    };
    return 0;
}

fn cssColor(c: ?cascade.Color, dest: []u8) !?[]const u8 {
    const v = c orelse return null;
    if (v.a != 255) return error.NonOpaqueColor;
    return try std.fmt.bufPrint(dest, "rgb({d}, {d}, {d})", .{ v.r, v.g, v.b });
}

fn run(init: std.process.Init) !void {
    const a = init.arena.allocator();
    var in_buffer: [1024]u8 = undefined;
    var stdout_buffer: [512]u8 = undefined;
    var input = std.Io.File.stdin().reader(init.io, &in_buffer);
    const payload = try input.interface.allocRemaining(a, .limited(8192));
    var items = std.mem.splitScalar(u8, payload, 0);
    const text = items.next() orelse return error.InvalidInput;
    const tag = items.next() orelse return error.InvalidInput;
    const class = items.next() orelse return error.InvalidInput;
    const id = items.next() orelse return error.InvalidInput;
    const inline_style = items.next() orelse return error.InvalidInput;
    if (items.next() != null or text.len == 0 or tag.len == 0) return error.InvalidInput;
    if (std.ascii.findIgnoreCase(text, "revert-layer") != null or
        std.ascii.findIgnoreCase(inline_style, "revert-layer") != null or
        std.mem.indexOfScalar(u8, text, '\\') != null) return error.UnsupportedProbe;
    const flat = try a.alloc(u8, text.len);
    const marks = try a.alloc(layer.Mark, layer.max_layered_rules);
    var plan = layer.Plan.init(marks);
    const n = try media.flattenCertifiedWithLayers(text, 1280, 800, flat, supported, .no_preference, .light, .{}, &plan, 0);
    const program = try a.create(cascade.Program);
    if (plan.count == 0) {
        try cascade.parseCompactInto(flat[0..n], .inline_only, program, a);
    } else {
        const compiled = try a.alloc(cascade.RuleLayer, @min(plan.marked, cascade.max_rules));
        const ranks = plan.ranks();
        for (marks[0..compiled.len], compiled) |mark, *dest| dest.* = .{ .offset = mark.offset, .rank = ranks[mark.id] };
        try cascade.parseCompactLayeredInto(flat[0..n], .inline_only, program, a, compiled);
    }
    program.certify_values = true;
    const computed = try program.computeResolved(.{
        .tag = tag,
        .id = if (id.len == 0) null else id,
        .classes = if (class.len == 0) &.{} else &.{class},
    }, &.{}, if (inline_style.len == 0) null else inline_style, .{ .font_px = 16 }, a);
    var color_buf: [48]u8 = undefined;
    var fill_buf: [48]u8 = undefined;
    var size_buf: [48]u8 = undefined;
    var output = std.Io.File.stdout().writer(init.io, &stdout_buffer);
    try std.json.Stringify.value(.{
        .color = try cssColor(computed.style.color, &color_buf),
        .backgroundColor = try cssColor(computed.style.background_color, &fill_buf),
        .fontSize = try std.fmt.bufPrint(&size_buf, "{d}px", .{computed.font_px}),
    }, .{}, &output.interface);
    try output.interface.writeByte('\n');
    try output.interface.flush();
}

fn supported(raw: []const u8) media.FeatureState {
    return switch (cascade.declarationEvidence(raw)) {
        .supported => .supported,
        .rejected => .rejected,
        .unproven => .unproven,
    };
}
