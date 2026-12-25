const std = @import("std");
const net_mod = @import("net");
const js_mod = @import("js");
const bridge_mod = @import("../bridge.zig");
const host_fn_mod = @import("host_fn.zig");

const Value = js_mod.Value;
const Bridge = bridge_mod.Bridge;
const addHostAccessor = host_fn_mod.addHostAccessor;
const addHostMethod = host_fn_mod.addHostMethod;
const bridgeFromCtx = host_fn_mod.bridgeFromCtx;
const vmFromOpaque = host_fn_mod.vmFromOpaque;

pub fn refreshLocationObject(self: *Bridge) !void {
    const loc_obj = self.location_obj orelse return;
    const vm = &self.js.inner;
    const ha = vm.heap.alloc();
    const raw = self.current_url.*;

    try self.location_href.write(vm, loc_obj, "href", raw);
    const origin_str = try self.current_origin.serialize(self.allocator);
    defer self.allocator.free(origin_str);
    try loc_obj.set(ha, "origin", .{ .string = try vm.heap.newString(origin_str) });

    if (net_mod.url.Url.parse(raw)) |u| {
        const proto = if (u.scheme == .https) "https:" else "http:";
        try loc_obj.set(ha, "protocol", .{ .string = try vm.heap.newString(proto) });
        try loc_obj.set(ha, "hostname", .{ .string = try vm.heap.newString(u.host()) });
        var port_buf: [8]u8 = undefined;
        const port_s: []const u8 = if (u.port == u.scheme.defaultPort())
            ""
        else
            std.fmt.bufPrint(&port_buf, "{d}", .{u.port}) catch "";
        try loc_obj.set(ha, "port", .{ .string = try vm.heap.newString(port_s) });
        if (port_s.len > 0) {
            const host_s = try std.fmt.allocPrint(self.allocator, "{s}:{s}", .{ u.host(), port_s });
            defer self.allocator.free(host_s);
            try loc_obj.set(ha, "host", .{ .string = try vm.heap.newString(host_s) });
        } else {
            try loc_obj.set(ha, "host", .{ .string = try vm.heap.newString(u.host()) });
        }
        try loc_obj.set(ha, "pathname", .{ .string = try vm.heap.newString(u.path()) });
        if (u.query()) |q| {
            const search_s = try std.fmt.allocPrint(self.allocator, "?{s}", .{q});
            defer self.allocator.free(search_s);
            try loc_obj.set(ha, "search", .{ .string = try vm.heap.newString(search_s) });
        } else {
            try loc_obj.set(ha, "search", .{ .string = try vm.heap.newString("") });
        }
        // An empty fragment is left out, although the URL keeps its "#".
        const frag = u.fragment() orelse "";
        if (frag.len > 0) {
            const hash_s = try std.fmt.allocPrint(self.allocator, "#{s}", .{frag});
            defer self.allocator.free(hash_s);
            try self.location_hash.write(vm, loc_obj, "hash", hash_s);
        } else {
            try self.location_hash.write(vm, loc_obj, "hash", "");
        }
    } else |_| {
        try loc_obj.set(ha, "protocol", .{ .string = try vm.heap.newString("about:") });
        try loc_obj.set(ha, "host", .{ .string = try vm.heap.newString("") });
        try loc_obj.set(ha, "hostname", .{ .string = try vm.heap.newString("") });
        try loc_obj.set(ha, "port", .{ .string = try vm.heap.newString("") });
        try loc_obj.set(ha, "pathname", .{ .string = try vm.heap.newString(if (std.mem.startsWith(u8, raw, "about:")) raw[6..] else raw) });
        try loc_obj.set(ha, "search", .{ .string = try vm.heap.newString("") });
        try self.location_hash.write(vm, loc_obj, "hash", "");
    }
}

pub fn install(self: *Bridge) !void {
    const vm = &self.js.inner;
    const loc_obj = try vm.heap.newObject(vm.object_proto);
    try addHostMethod(vm, loc_obj, "assign", self, jsLocationAssign);
    try addHostMethod(vm, loc_obj, "replace", self, jsLocationReplace);
    try addHostMethod(vm, loc_obj, "reload", self, jsLocationReload);
    try addHostMethod(vm, loc_obj, "toString", self, jsLocationToString);
    self.location_obj = loc_obj;
    try self.refreshLocationObject();
    try addHostAccessor(vm, vm.global_object, "location", self, jsWindowLocation, jsLocationAssign);
    _ = try vm.global_object.defineProperty(vm.heap.alloc(), "location", .{ .has_configurable = true });
}

fn jsWindowLocation(_: *anyopaque, ctx: ?*anyopaque, _: Value, _: []const Value) anyerror!Value {
    return .{ .object = bridgeFromCtx(ctx).location_obj.? };
}

fn jsLocationAssign(vm_p: *anyopaque, ctx: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const bridge = bridgeFromCtx(ctx);
    if (args.len == 0) return .undefined;
    const url_s = try vm.toUsvString(args[0]);
    const copy = try bridge.allocator.dupe(u8, url_s.bytes);
    defer bridge.allocator.free(copy);
    if (bridge.host.location_assign) |f| {
        f(bridge.host.ctx, copy, false) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            else => return vm.throwJsError("SecurityError", "Navigation blocked or failed"),
        };
    }
    return .undefined;
}

fn jsLocationReplace(vm_p: *anyopaque, ctx: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const bridge = bridgeFromCtx(ctx);
    if (args.len == 0) return .undefined;
    const url_s = try vm.toUsvString(args[0]);
    const copy = try bridge.allocator.dupe(u8, url_s.bytes);
    defer bridge.allocator.free(copy);
    if (bridge.host.location_assign) |f| {
        f(bridge.host.ctx, copy, true) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            else => return vm.throwJsError("SecurityError", "Navigation blocked or failed"),
        };
    }
    return .undefined;
}

fn jsLocationReload(_: *anyopaque, ctx: ?*anyopaque, _: Value, _: []const Value) anyerror!Value {
    const bridge = bridgeFromCtx(ctx);
    if (bridge.host.location_reload) |f| {
        f(bridge.host.ctx) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            else => {},
        };
    }
    return .undefined;
}

fn jsLocationToString(vm_p: *anyopaque, ctx: ?*anyopaque, _: Value, _: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const bridge = bridgeFromCtx(ctx);
    return .{ .string = try vm.heap.newString(bridge.current_url.*) };
}
