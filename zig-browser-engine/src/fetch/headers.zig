const std = @import("std");
const js_mod = @import("js");
const guard = @import("../guard.zig");
const host_mod = @import("host.zig");
const state_mod = @import("state.zig");

const Value = js_mod.Value;
const Vm = js_mod.vm.Vm;
const JsObject = js_mod.value.JsObject;
const FetchHost = host_mod.FetchHost;
const addMethod = host_mod.addMethod;
const hostFromCtx = host_mod.hostFromCtx;
const max_headers_per_object = state_mod.max_headers_per_object;
const setCtorProto = host_mod.setCtorProto;
const vmFromOpaque = host_mod.vmFromOpaque;

pub fn install(host: *FetchHost) !void {
    const vm = &host.js.inner;
    const headers_proto = try vm.heap.newObject(vm.object_proto);
    try addMethod(vm, headers_proto, "get", host, jsHeadersGet);
    try addMethod(vm, headers_proto, "set", host, jsHeadersSet);
    try addMethod(vm, headers_proto, "append", host, jsHeadersAppend);
    try addMethod(vm, headers_proto, "has", host, jsHeadersHas);
    try addMethod(vm, headers_proto, "delete", host, jsHeadersDelete);
    try addMethod(vm, headers_proto, "forEach", host, jsHeadersForEach);
    try addMethod(vm, headers_proto, "entries", host, jsHeadersEntries);
    try addMethod(vm, headers_proto, "keys", host, jsHeadersKeys);
    try addMethod(vm, headers_proto, "values", host, jsHeadersValues);
    host.headers_proto = headers_proto;

    const headers_ctor = try vm.heap.newNativeFn("Headers", guard.guarded(FetchHost, jsHeadersCtor), host);
    try setCtorProto(vm, headers_ctor, headers_proto);
    try vm.setGlobal("Headers", .{ .native_fn = headers_ctor });
}

pub fn makeHeadersObj(vm: *Vm, host: *FetchHost) !*JsObject {
    const ha = vm.heap.alloc();
    const obj = try vm.heap.newObject(host.headers_proto);
    const map = try vm.heap.newObject(null);
    try obj.set(ha, "__zbe_headers", .{ .object = map });
    try obj.set(ha, "__zbe_kind", .{ .string = try vm.heap.newString("Headers") });
    return obj;
}

fn lowercaseHeaderKey(allocator: std.mem.Allocator, raw: []const u8) ![]u8 {
    const out = try allocator.alloc(u8, raw.len);
    for (raw, 0..) |c, i| out[i] = std.ascii.toLower(c);
    return out;
}

pub fn headersSetInternal(vm: *Vm, allocator: std.mem.Allocator, headers_obj: *JsObject, name: []const u8, value: []const u8, append_mode: bool) !void {
    const map_val = headers_obj.getOwn("__zbe_headers") orelse return;
    if (map_val != .object) return;
    const map = map_val.object;
    const lower = try lowercaseHeaderKey(allocator, name);
    defer allocator.free(lower);

    const ha = vm.heap.alloc();
    if (append_mode) {
        if (map.getOwn(lower)) |existing| {
            if (existing == .string) {
                const combined = try std.fmt.allocPrint(allocator, "{s}, {s}", .{ existing.string.bytes, value });
                defer allocator.free(combined);
                try map.set(ha, lower, .{ .string = try vm.heap.newString(combined) });
                return;
            }
        }
    }
    if (map.props.items.len >= max_headers_per_object and map.getOwn(lower) == null) return;
    const key_s = try vm.heap.newString(lower);
    const val_s = try vm.heap.newString(value);
    try map.set(ha, key_s.bytes, .{ .string = val_s });
}

pub fn populateHeadersFromValue(vm: *Vm, host: *FetchHost, headers_obj: *JsObject, init_val: Value) !void {
    switch (init_val) {
        .object => |obj| {
            if (obj.getOwn("__zbe_headers")) |inner| {
                if (inner == .object) {
                    // Converting a value can call script that changes the properties.
                    var i: usize = 0;
                    while (i < inner.object.props.items.len) : (i += 1) {
                        const p = inner.object.props.items[i];
                        const vs = try vm.valueToString(p.val);
                        try headersSetInternal(vm, host.allocator, headers_obj, p.key, vs.bytes, true);
                    }
                    return;
                }
            }
            // As above. Properties that script adds meanwhile do not count.
            const count = obj.props.items.len;
            var i: usize = 0;
            while (i < @min(count, obj.props.items.len)) : (i += 1) {
                const p = obj.props.items[i];
                if (std.mem.startsWith(u8, p.key, "__zbe_")) continue;
                const vs = try vm.valueToString(p.val);
                try headersSetInternal(vm, host.allocator, headers_obj, p.key, vs.bytes, true);
            }
        },
        .array => |arr| {
            // Converting an entry can call script that changes the arrays.
            var i: usize = 0;
            while (i < arr.items.items.len) : (i += 1) {
                const entry = arr.items.items[i];
                if (entry == .array and entry.array.items.items.len >= 2) {
                    const name, const val = entry.array.items.items[0..2].*;
                    const ks = try vm.valueToString(name);
                    const vs = try vm.valueToString(val);
                    try headersSetInternal(vm, host.allocator, headers_obj, ks.bytes, vs.bytes, true);
                }
            }
        },
        else => {},
    }
}

fn jsHeadersCtor(vm_p: *anyopaque, ctx: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const host = hostFromCtx(ctx);
    const obj = try makeHeadersObj(vm, host);
    if (args.len > 0 and args[0] != .undefined and args[0] != .null_val) {
        try populateHeadersFromValue(vm, host, obj, args[0]);
    }
    return .{ .object = obj };
}

fn jsHeadersGet(vm_p: *anyopaque, ctx: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const host = hostFromCtx(ctx);
    if (this_val != .object or args.len == 0) return .null_val;
    const map_val = this_val.object.getOwn("__zbe_headers") orelse return .null_val;
    if (map_val != .object) return .null_val;
    const ks = try vm.valueToString(args[0]);
    const lower = try lowercaseHeaderKey(host.allocator, ks.bytes);
    defer host.allocator.free(lower);
    return map_val.object.getOwn(lower) orelse .null_val;
}

fn jsHeadersSet(vm_p: *anyopaque, ctx: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const host = hostFromCtx(ctx);
    if (this_val != .object or args.len < 2) return .undefined;
    const ks = try vm.valueToString(args[0]);
    const vs = try vm.valueToString(args[1]);
    try headersSetInternal(vm, host.allocator, this_val.object, ks.bytes, vs.bytes, false);
    return .undefined;
}

fn jsHeadersAppend(vm_p: *anyopaque, ctx: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const host = hostFromCtx(ctx);
    if (this_val != .object or args.len < 2) return .undefined;
    const ks = try vm.valueToString(args[0]);
    const vs = try vm.valueToString(args[1]);
    try headersSetInternal(vm, host.allocator, this_val.object, ks.bytes, vs.bytes, true);
    return .undefined;
}

fn jsHeadersHas(vm_p: *anyopaque, ctx: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const host = hostFromCtx(ctx);
    if (this_val != .object or args.len == 0) return .{ .bool_val = false };
    const map_val = this_val.object.getOwn("__zbe_headers") orelse return .{ .bool_val = false };
    if (map_val != .object) return .{ .bool_val = false };
    const ks = try vm.valueToString(args[0]);
    const lower = try lowercaseHeaderKey(host.allocator, ks.bytes);
    defer host.allocator.free(lower);
    return .{ .bool_val = map_val.object.getOwn(lower) != null };
}

fn jsHeadersDelete(vm_p: *anyopaque, ctx: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const host = hostFromCtx(ctx);
    if (this_val != .object or args.len == 0) return .undefined;
    const map_val = this_val.object.getOwn("__zbe_headers") orelse return .undefined;
    if (map_val != .object) return .undefined;
    const ks = try vm.valueToString(args[0]);
    const lower = try lowercaseHeaderKey(host.allocator, ks.bytes);
    defer host.allocator.free(lower);
    _ = map_val.object.delete(lower);
    return .undefined;
}

fn jsHeadersForEach(vm_p: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    if (this_val != .object or args.len == 0) return .undefined;
    const cb = args[0];
    if (cb != .function and cb != .native_fn) return .undefined;
    const map_val = this_val.object.getOwn("__zbe_headers") orelse return .undefined;
    if (map_val != .object) return .undefined;
    // The callback may change the headers, and then sees those it adds.
    var i: usize = 0;
    while (i < map_val.object.props.items.len) : (i += 1) {
        const p = map_val.object.props.items[i];
        const k_val = Value{ .string = try vm.heap.newString(p.key) };
        _ = try vm.callValue(cb, this_val, &.{ p.val, k_val, this_val });
    }
    return .undefined;
}

fn jsHeadersEntries(vm_p: *anyopaque, _: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const ha = vm.heap.alloc();
    const out = try vm.heap.newArray();
    if (this_val != .object) return .{ .array = out };
    const map_val = this_val.object.getOwn("__zbe_headers") orelse return .{ .array = out };
    if (map_val != .object) return .{ .array = out };
    for (map_val.object.props.items) |p| {
        const pair = try vm.heap.newArray();
        try pair.items.append(ha, .{ .string = try vm.heap.newString(p.key) });
        try pair.items.append(ha, p.val);
        try out.items.append(ha, .{ .array = pair });
    }
    return .{ .array = out };
}

fn jsHeadersKeys(vm_p: *anyopaque, _: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const ha = vm.heap.alloc();
    const out = try vm.heap.newArray();
    if (this_val != .object) return .{ .array = out };
    const map_val = this_val.object.getOwn("__zbe_headers") orelse return .{ .array = out };
    if (map_val != .object) return .{ .array = out };
    for (map_val.object.props.items) |p| {
        try out.items.append(ha, .{ .string = try vm.heap.newString(p.key) });
    }
    return .{ .array = out };
}

fn jsHeadersValues(vm_p: *anyopaque, _: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const ha = vm.heap.alloc();
    const out = try vm.heap.newArray();
    if (this_val != .object) return .{ .array = out };
    const map_val = this_val.object.getOwn("__zbe_headers") orelse return .{ .array = out };
    if (map_val != .object) return .{ .array = out };
    for (map_val.object.props.items) |p| {
        try out.items.append(ha, p.val);
    }
    return .{ .array = out };
}
