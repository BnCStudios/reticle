const std = @import("std");
const css_v2 = @import("css_v2");
const js_v2 = @import("js_v2");
const bridge_mod = @import("../bridge.zig");
const computed_style = @import("../computed_style.zig");
const host_fn_mod = @import("host_fn.zig");

const Value = js_v2.Value;
const Bridge = bridge_mod.Bridge;
const addHostMethod = host_fn_mod.addHostMethod;
const bridgeFromCtx = host_fn_mod.bridgeFromCtx;
const extractNodeId = host_fn_mod.extractNodeId;
const vmFromOpaque = host_fn_mod.vmFromOpaque;

fn bridgeMediaContext(bridge: *const Bridge) css_v2.MediaContext {
    const vw: f32 = if (bridge.viewport_width_ptr) |p| @floatFromInt(p.*) else 1280.0;
    const vh: f32 = if (bridge.viewport_height_ptr) |p| @floatFromInt(p.*) else 720.0;
    const scheme: css_v2.ColorScheme = if (bridge.color_scheme_ptr) |p| p.* else .light;
    return .{
        .viewport_width = vw,
        .viewport_height = vh,
        .color_scheme = scheme,
    };
}

pub fn jsWindowMatchMedia(vm_p: *anyopaque, ctx: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const bridge = bridgeFromCtx(ctx);
    const query: []const u8 = if (args.len > 0) (try vm.valueToString(args[0])).bytes else "";
    const mctx = bridgeMediaContext(bridge);
    const matched = try computed_style.evalMatchMedia(bridge.allocator, query, mctx);

    const ha = vm.heap.alloc();
    const mql = try vm.heap.newObject(vm.object_proto);
    try mql.set(ha, "media", .{ .string = try vm.heap.newString(query) });
    try mql.set(ha, "matches", .{ .bool_val = matched });
    return .{ .object = mql };
}

fn jsStyleGetPropertyValue(vm_p: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    if (args.len == 0) return .{ .string = try vm.heap.newString("") };
    const prop_s = try vm.valueToString(args[0]);
    const obj = switch (this_val) {
        .object => |o| o,
        else => return .{ .string = try vm.heap.newString("") },
    };
    if (obj.getOwn(prop_s.bytes)) |v| return v;
    var kebab_buf: [128]u8 = undefined;
    const kebab = computed_style.camelToKebab(&kebab_buf, prop_s.bytes);
    if (obj.getOwn(kebab)) |v| return v;
    var camel_buf: [128]u8 = undefined;
    const camel = computed_style.kebabToCamel(&camel_buf, prop_s.bytes);
    if (obj.getOwn(camel)) |v| return v;
    return .{ .string = try vm.heap.newString("") };
}

pub fn jsWindowGetComputedStyle(vm_p: *anyopaque, ctx: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const bridge = bridgeFromCtx(ctx);
    try bridge.syncWrappersToDom();

    const ha = vm.heap.alloc();
    const style_obj = try vm.heap.newObject(vm.object_proto);
    try addHostMethod(vm, style_obj, "getPropertyValue", bridge, jsStyleGetPropertyValue);

    if (args.len == 0) return .{ .object = style_obj };
    const nid = extractNodeId(args[0]) orelse return .{ .object = style_obj };

    const mctx = bridgeMediaContext(bridge);
    const styles = if (bridge.host.style_decisions) |f| try f(bridge.host.ctx) else null;
    var cs = computed_style.computeElementStyleForDom(
        bridge.allocator,
        bridge.dom,
        nid,
        styles,
        bridge.external_stylesheets,
        mctx,
        .{},
    ) catch |err| return bridge.refused(err, .{ .object = style_obj });
    defer cs.deinit();

    var it = cs.properties.iterator();
    while (it.next()) |entry| {
        const prop_name = entry.key_ptr.*;
        const formatted = try computed_style.formatComputedPropertyAlloc(
            bridge.allocator,
            &cs,
            prop_name,
            mctx.color_scheme,
        );
        defer bridge.allocator.free(formatted);

        const js_val: Value = .{ .string = try vm.heap.newString(formatted) };
        try style_obj.set(ha, prop_name, js_val);
        var camel_buf: [128]u8 = undefined;
        const camel = computed_style.kebabToCamel(&camel_buf, prop_name);
        if (!std.mem.eql(u8, camel, prop_name)) {
            try style_obj.set(ha, camel, js_val);
        }
    }

    var custom_it = cs.custom_props.iterator();
    while (custom_it.next()) |entry| {
        const js_val: Value = .{ .string = try vm.heap.newString(entry.value_ptr.*) };
        try style_obj.set(ha, entry.key_ptr.*, js_val);
    }

    return .{ .object = style_obj };
}
