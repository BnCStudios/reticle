const std = @import("std");
const css_mod = @import("css");
const js_mod = @import("js");
const net_mod = @import("net");
const bridge_mod = @import("../bridge.zig");
const computed_style = @import("../computed_style.zig");
const dom_runtime_mod = @import("dom_runtime");
const guard = @import("../guard.zig");
const style_resolver = @import("../style_resolver.zig");
const security_mod = @import("../security.zig");
const used_values = @import("../used_values.zig");
const host_fn_mod = @import("host_fn.zig");

const Value = js_mod.Value;
const Bridge = bridge_mod.Bridge;
const addHostAccessor = host_fn_mod.addHostAccessor;
const addHostMethod = host_fn_mod.addHostMethod;
const bridgeFromCtx = host_fn_mod.bridgeFromCtx;
const extractNodeId = host_fn_mod.extractNodeId;
const vmFromOpaque = host_fn_mod.vmFromOpaque;

fn bridgeMediaContext(bridge: *const Bridge) css_mod.MediaContext {
    const vw: f32 = if (bridge.viewport_width_ptr) |p| @floatFromInt(p.*) else 1280.0;
    const vh: f32 = if (bridge.viewport_height_ptr) |p| @floatFromInt(p.*) else 720.0;
    const scheme: css_mod.ColorScheme = if (bridge.color_scheme_ptr) |p| p.* else .light;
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

/// A computed style has the object of its element, not only its number, which another node can get.
const Styles = js_mod.internal.Slot(struct { element: *js_mod.value.JsObject }, "CSSStyleDeclaration");

pub fn jsWindowGetComputedStyle(vm_p: *anyopaque, ctx: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const bridge = bridgeFromCtx(ctx);
    if (args.len == 0) {
        return vm.throwJsError("TypeError", "Failed to execute 'getComputedStyle' on 'Window': 1 argument required, but only 0 present.");
    }
    const node = extractNodeId(args[0]) orelse dom_runtime_mod.none;
    if (if (bridge.dom.get(node)) |n| n.kind != .element else true) {
        return vm.throwJsError("TypeError", "Failed to execute 'getComputedStyle' on 'Window': parameter 1 is not of type 'Element'.");
    }
    return try Styles.create(vm, try stylePrototype(vm, bridge), .{ .element = args[0].object });
}

/// Accessors for every property under both of its names. Made when a page first asks for a style.
fn stylePrototype(vm: *js_mod.vm.Vm, bridge: *Bridge) !*js_mod.value.JsObject {
    if (bridge.computed_style_proto) |proto| return proto;
    const proto = try vm.heap.newObject(vm.object_proto);
    try addHostMethod(vm, proto, "getPropertyValue", bridge, jsGetPropertyValue);
    try addHostMethod(vm, proto, "getPropertyPriority", bridge, jsGetPropertyPriority);
    try addHostMethod(vm, proto, "item", bridge, jsItem);
    try addHostMethod(vm, proto, "setProperty", bridge, jsReadOnlyMethod);
    try addHostMethod(vm, proto, "removeProperty", bridge, jsReadOnlyMethod);
    try addHostAccessor(vm, proto, "length", bridge, jsLength, null);
    try addHostAccessor(vm, proto, "cssText", bridge, jsCssText, jsReadOnly);
    try addHostAccessor(vm, proto, "cssFloat", bridge, PropertyGetter("float").get, jsReadOnly);
    @setEvalBranchQuota(20_000);
    inline for (css_mod.properties.names) |name| {
        const get = PropertyGetter(name).get;
        try addHostAccessor(vm, proto, name, bridge, get, jsReadOnly);
        const camel = comptime camelCase(name);
        if (comptime !std.mem.eql(u8, &camel, name)) try addHostAccessor(vm, proto, &camel, bridge, get, jsReadOnly);
    }
    const ha = vm.heap.alloc();
    for (css_mod.properties.longhands, 0..) |name, i| {
        var buf: [8]u8 = undefined;
        const key = std.fmt.bufPrint(&buf, "{d}", .{i}) catch unreachable;
        try proto.set(ha, key, .{ .string = try vm.heap.newString(name) });
    }
    bridge.computed_style_proto = proto;
    return proto;
}

fn camelCase(comptime name: []const u8) [name.len - std.mem.countScalar(u8, name, '-')]u8 {
    var out: [name.len - std.mem.countScalar(u8, name, '-')]u8 = undefined;
    _ = computed_style.kebabToCamel(&out, name);
    return out;
}

fn PropertyGetter(comptime name: []const u8) type {
    return struct {
        fn get(vm_p: *anyopaque, ctx: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
            return propertyValue(vmFromOpaque(vm_p), bridgeFromCtx(ctx), this_val, name);
        }
    };
}

/// What it costs to work out one value, and for each node to begin with the styles of a changed document.
const style_cost = 64;
const fresh_styles_cost = 64;

/// The element behind `this`, or null when it is out of the document and so has no style.
fn styledNode(vm: *js_mod.vm.Vm, bridge: *Bridge, this_val: Value) !?dom_runtime_mod.NodeId {
    const style = try guard.receiver(vm, Styles, this_val);
    const node = extractNodeId(.{ .object = style.element }).?;
    return if (bridge.dom.isConnected(node)) node else null;
}

fn propertyValue(vm: *js_mod.vm.Vm, bridge: *Bridge, this_val: Value, name: []const u8) anyerror!Value {
    const empty: Value = .{ .string = try vm.heap.newString("") };
    const node = try styledNode(vm, bridge, this_val) orelse return empty;
    try vm.chargeElements(style_cost);
    if (!bridge.styles.isOf(bridge.dom)) try vm.chargeElements(fresh_styles_cost *| bridge.dom.nodes.items.len);
    var arena = std.heap.ArenaAllocator.init(bridge.allocator);
    defer arena.deinit();
    const text = resolvedValue(arena.allocator(), bridge, node, name) catch |err| return bridge.refused(err, empty);
    return .{ .string = try vm.heap.newString(text) };
}

fn resolvedValue(a: std.mem.Allocator, bridge: *Bridge, node: dom_runtime_mod.NodeId, name: []const u8) anyerror![]const u8 {
    const media = bridgeMediaContext(bridge);
    const input: style_resolver.Input = .{
        .dom = bridge.dom,
        .decisions = if (bridge.host.style_decisions) |f| try f(bridge.host.ctx) else null,
        .external_stylesheets = bridge.external_stylesheets,
        .media = media,
    };
    const property = css_mod.properties.find(name);
    if (property) |p| if (p.longhands.len > 0) {
        const values = try a.alloc([]const u8, p.longhands.len);
        for (values, p.longhands) |*value, longhand| value.* = try resolvedValue(a, bridge, node, longhand);
        return css_mod.properties.joinShorthand(a, try bridge.styles.styleOf(node, input), p, values);
    };
    if (property) |p| if (p.kind == .image) {
        const urls: css_mod.properties.UrlResolver = .{ .ctx = bridge, .resolve = absoluteUrl };
        return css_mod.properties.computedImages(a, try bridge.styles.styleOf(node, input), p.name, media, urls);
    };
    const computed = try css_mod.properties.computedValue(a, try bridge.styles.styleOf(node, input), name, media);
    const longhand = if (property) |p| p.name else return computed;
    if (!used_values.dependsOnBox(try bridge.styles.styleOf(node, input), longhand, computed)) return computed;
    const find = bridge.host.element_box orelse return computed;
    const box = try find(bridge.host.ctx, node) orelse return computed;
    return try used_values.valueOf(a, try bridge.styles.styleOf(node, input), longhand, box) orelse computed;
}

/// The address that a URL of a style sheet stands for. Style sheets do not know their own address,
/// so it is relative to the document.
fn absoluteUrl(ctx: *const anyopaque, a: std.mem.Allocator, url: []const u8) std.mem.Allocator.Error![]const u8 {
    const bridge: *const Bridge = @ptrCast(@alignCast(ctx));
    const resolved = blk: {
        const base = net_mod.url.Url.parse(bridge.current_url.*) catch break :blk null;
        break :blk base.resolve(url) catch null;
    };
    if (resolved) |known| {
        const buf = try a.alloc(u8, 2 * net_mod.url.max_url_bytes);
        if (known.formatHrefWithFragment(buf)) |text| return text else |_| {}
    }
    return security_mod.resolveUrlAlloc(a, bridge.current_url.*, url);
}

fn jsGetPropertyValue(vm_p: *anyopaque, ctx: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    if (args.len == 0) return vm.throwJsError("TypeError", "Failed to execute 'getPropertyValue' on 'CSSStyleDeclaration': 1 argument required, but only 0 present.");
    const name = try vm.valueToString(args[0]);
    return propertyValue(vm, bridgeFromCtx(ctx), this_val, name.bytes);
}

fn jsGetPropertyPriority(vm_p: *anyopaque, _: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    _ = try guard.receiver(vm, Styles, this_val);
    return .{ .string = try vm.heap.newString("") };
}

fn jsCssText(vm_p: *anyopaque, _: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    _ = try guard.receiver(vm, Styles, this_val);
    return .{ .string = try vm.heap.newString("") };
}

fn jsLength(vm_p: *anyopaque, ctx: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
    const node = try styledNode(vmFromOpaque(vm_p), bridgeFromCtx(ctx), this_val);
    return .{ .number = if (node == null) 0 else @floatFromInt(css_mod.properties.longhands.len) };
}

fn jsItem(vm_p: *anyopaque, ctx: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const names = css_mod.properties.longhands;
    const index = if (args.len > 0) try vm.toNumber(args[0]) else 0;
    const known = try styledNode(vm, bridgeFromCtx(ctx), this_val) != null and index >= 0 and index < @as(f64, @floatFromInt(names.len));
    return .{ .string = try vm.heap.newString(if (known) names[@intFromFloat(index)] else "") };
}

fn jsReadOnly(vm_p: *anyopaque, _: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    _ = try guard.receiver(vm, Styles, this_val);
    return vm.throwJsError("NoModificationAllowedError", "These styles are computed, and therefore the property is read-only.");
}

fn jsReadOnlyMethod(vm_p: *anyopaque, _: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    _ = try guard.receiver(vm, Styles, this_val);
    return vm.throwJsError("NoModificationAllowedError", "These styles are computed, and therefore read-only.");
}
