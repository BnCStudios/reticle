const std = @import("std");
const js_mod = @import("js");
const guard = @import("../guard.zig");
const body_mod = @import("body.zig");
const headers_mod = @import("headers.zig");
const host_mod = @import("host.zig");
const state_mod = @import("state.zig");

const Value = js_mod.Value;
const Vm = js_mod.vm.Vm;
const JsObject = js_mod.value.JsObject;
const FetchHost = host_mod.FetchHost;
const OwnedHeader = state_mod.OwnedHeader;
const addMethod = host_mod.addMethod;
const headersSetInternal = headers_mod.headersSetInternal;
const hostFromCtx = host_mod.hostFromCtx;
const jsBodyArrayBuffer = body_mod.jsBodyArrayBuffer;
const jsBodyJson = body_mod.jsBodyJson;
const jsBodyText = body_mod.jsBodyText;
const makeHeadersObj = headers_mod.makeHeadersObj;
const populateHeadersFromValue = headers_mod.populateHeadersFromValue;
const setCtorProto = host_mod.setCtorProto;
const setStaticMethod = host_mod.setStaticMethod;
const vmFromOpaque = host_mod.vmFromOpaque;

pub fn install(host: *FetchHost) !void {
    const vm = &host.js.inner;
    const resp_proto = try vm.heap.newObject(vm.object_proto);
    try addMethod(vm, resp_proto, "text", host, jsBodyText);
    try addMethod(vm, resp_proto, "json", host, jsBodyJson);
    try addMethod(vm, resp_proto, "arrayBuffer", host, jsBodyArrayBuffer);
    try addMethod(vm, resp_proto, "clone", host, jsResponseClone);
    host.response_proto = resp_proto;

    const resp_ctor = try vm.heap.newNativeFn("Response", guard.guarded(FetchHost, jsResponseCtor), host);
    try setCtorProto(vm, resp_ctor, resp_proto);
    try setStaticMethod(vm, resp_ctor, "json", host, jsResponseStaticJson);
    try setStaticMethod(vm, resp_ctor, "error", host, jsResponseStaticError);
    try vm.setGlobal("Response", .{ .native_fn = resp_ctor });
}

pub fn makeResponseObj(
    vm: *Vm,
    host: *FetchHost,
    url: []const u8,
    status: u16,
    status_text: []const u8,
    resp_type: []const u8,
    body: []const u8,
    headers: []const OwnedHeader,
) !*JsObject {
    const ha = vm.heap.alloc();
    const obj = try vm.heap.newObject(host.response_proto);
    const hdr_obj = try makeHeadersObj(vm, host);
    for (headers) |h| {
        try headersSetInternal(vm, host.allocator, hdr_obj, h.name, h.value, true);
    }
    try obj.set(ha, "__zbe_kind", .{ .string = try vm.heap.newString("Response") });
    try obj.set(ha, "__zbe_body", .{ .string = try vm.heap.newString(body) });
    try obj.set(ha, "url", .{ .string = try vm.heap.newString(url) });
    try obj.set(ha, "status", .{ .number = @floatFromInt(status) });
    try obj.set(ha, "statusText", .{ .string = try vm.heap.newString(status_text) });
    try obj.set(ha, "ok", .{ .bool_val = status >= 200 and status <= 299 });
    try obj.set(ha, "type", .{ .string = try vm.heap.newString(resp_type) });
    try obj.set(ha, "redirected", .{ .bool_val = false });
    try obj.set(ha, "bodyUsed", .{ .bool_val = false });
    try obj.set(ha, "headers", .{ .object = hdr_obj });
    return obj;
}

fn jsResponseCtor(vm_p: *anyopaque, ctx: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const host = hostFromCtx(ctx);
    const ha = vm.heap.alloc();

    var body_str: []const u8 = "";
    if (args.len > 0 and args[0] != .undefined and args[0] != .null_val) {
        body_str = (try vm.valueToString(args[0])).bytes;
    }
    var status: u16 = 200;
    var status_text: []const u8 = "OK";
    var init_headers: Value = .undefined;

    if (args.len > 1 and args[1] == .object) {
        const init = args[1].object;
        if (init.get("status")) |sv| {
            const n = sv.toNumber();
            if (std.math.isFinite(n) and n >= 100 and n <= 599) status = @intFromFloat(n);
        }
        if (init.get("statusText")) |stv| {
            if (stv != .undefined) status_text = (try vm.valueToString(stv)).bytes;
        }
        if (init.get("headers")) |hv| init_headers = hv;
    }

    const resp = try makeResponseObj(vm, host, "", status, status_text, "default", body_str, &.{});
    if (init_headers != .undefined and init_headers != .null_val) {
        if (resp.getOwn("headers")) |hv| {
            if (hv == .object) {
                try populateHeadersFromValue(vm, host, hv.object, init_headers);
            }
        }
    }
    _ = ha;
    return .{ .object = resp };
}

fn jsResponseStaticJson(vm_p: *anyopaque, ctx: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const host = hostFromCtx(ctx);
    var json_str: []const u8 = "null";
    if (args.len > 0) {
        if (vm.global_env.get("JSON")) |json_val| {
            if (json_val == .object) {
                if (json_val.object.get("stringify")) |str_fn| {
                    const res = try vm.callValue(str_fn, json_val, &.{args[0]});
                    json_str = (try vm.valueToString(res)).bytes;
                }
            }
        }
    }
    var status: u16 = 200;
    var status_text: []const u8 = "OK";
    if (args.len > 1 and args[1] == .object) {
        if (args[1].object.get("status")) |sv| {
            const n = sv.toNumber();
            if (std.math.isFinite(n) and n >= 100 and n <= 599) status = @intFromFloat(n);
        }
        if (args[1].object.get("statusText")) |stv| {
            if (stv != .undefined) status_text = (try vm.valueToString(stv)).bytes;
        }
    }
    const resp = try makeResponseObj(vm, host, "", status, status_text, "default", json_str, &.{});
    if (resp.getOwn("headers")) |hv| {
        if (hv == .object) {
            try headersSetInternal(vm, host.allocator, hv.object, "content-type", "application/json", false);
        }
    }
    return .{ .object = resp };
}

fn jsResponseStaticError(vm_p: *anyopaque, ctx: ?*anyopaque, _: Value, _: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const host = hostFromCtx(ctx);
    const resp = try makeResponseObj(vm, host, "", 0, "", "error", "", &.{});
    return .{ .object = resp };
}

fn jsResponseClone(vm_p: *anyopaque, ctx: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const host = hostFromCtx(ctx);
    if (this_val != .object) return vm.throwJsError("TypeError", "Invalid Response");
    const obj = this_val.object;
    const url_s = if (obj.getOwn("url")) |v| (try vm.valueToString(v)).bytes else "";
    const status_n: u16 = if (obj.getOwn("status")) |v| @intFromFloat(@max(0.0, @min(v.toNumber(), 599.0))) else 200;
    const st_s = if (obj.getOwn("statusText")) |v| (try vm.valueToString(v)).bytes else "";
    const type_s = if (obj.getOwn("type")) |v| (try vm.valueToString(v)).bytes else "default";
    const body_s = if (obj.getOwn("__zbe_body")) |v| (try vm.valueToString(v)).bytes else "";
    const clone_obj = try makeResponseObj(vm, host, url_s, status_n, st_s, type_s, body_s, &.{});
    if (obj.getOwn("headers")) |src_hdrs| {
        if (clone_obj.getOwn("headers")) |dst_hdrs| {
            if (dst_hdrs == .object) {
                try populateHeadersFromValue(vm, host, dst_hdrs.object, src_hdrs);
            }
        }
    }
    return .{ .object = clone_obj };
}
