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
const makeHeadersObj = headers_mod.makeHeadersObj;
const populateHeadersFromValue = headers_mod.populateHeadersFromValue;
const setCtorProto = host_mod.setCtorProto;
const setStaticMethod = host_mod.setStaticMethod;
const vmFromOpaque = host_mod.vmFromOpaque;

pub fn install(host: *FetchHost) !void {
    const vm = &host.js.inner;
    const resp_proto = try vm.heap.newObject(vm.realm.object_proto);
    try addMethod(vm, resp_proto, "text", host, body_mod.reader(.response, .text));
    try addMethod(vm, resp_proto, "json", host, body_mod.reader(.response, .json));
    try addMethod(vm, resp_proto, "arrayBuffer", host, body_mod.reader(.response, .array_buffer));
    try addMethod(vm, resp_proto, "bytes", host, body_mod.reader(.response, .bytes));
    try addMethod(vm, resp_proto, "clone", host, jsResponseClone);
    _ = try resp_proto.defineProperty(vm.heap.alloc(), "bodyUsed", .{
        .has_get = true,
        .getter = .{ .native_fn = try vm.heap.newNativeFn("get bodyUsed", guard.guarded(FetchHost, jsBodyUsed), host) },
        .has_enumerable = true,
        .enumerable = true,
        .has_configurable = true,
        .configurable = true,
    });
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
    body: Value,
    headers: []const OwnedHeader,
) !*JsObject {
    const ha = vm.heap.alloc();
    const is_null = body == .null_val or status == 101 or status == 103 or status == 204 or status == 205 or status == 304;
    const obj = (try body_mod.create(vm, host.response_proto.?, .{
        .of = .response,
        .is_null = is_null,
        .bytes = if (is_null) try body_mod.makeBody(vm, "") else body,
    })).object;
    if (is_null) try obj.set(ha, "body", .null_val);
    const hdr_obj = try makeHeadersObj(vm, host);
    for (headers) |h| {
        try headersSetInternal(vm, host.allocator, hdr_obj, h.name, h.value, true);
    }
    try obj.set(ha, "url", .{ .string = try vm.heap.newString(url) });
    try obj.set(ha, "status", .{ .number = @floatFromInt(status) });
    try obj.set(ha, "statusText", .{ .string = try vm.heap.newString(status_text) });
    try obj.set(ha, "ok", .{ .bool_val = status >= 200 and status <= 299 });
    try obj.set(ha, "type", .{ .string = try vm.heap.newString(resp_type) });
    try obj.set(ha, "redirected", .{ .bool_val = false });
    try obj.set(ha, "headers", .{ .object = hdr_obj });
    return obj;
}

fn jsResponseCtor(vm_p: *anyopaque, ctx: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const host = hostFromCtx(ctx);

    const body: Value = if (args.len > 0 and args[0] != .undefined and args[0] != .null_val)
        try body_mod.extractBody(vm, args[0])
    else
        .null_val;
    return initialized(vm, host, body, args, if (body == .string) "text/plain;charset=UTF-8" else null);
}

fn jsResponseStaticJson(vm_p: *anyopaque, ctx: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const json = try js_mod.json.textOf(vm, if (args.len == 0) .undefined else args[0]);
    if (json == .undefined) return vm.throwJsError("TypeError", "Value cannot be serialized to JSON");
    return initialized(vm, hostFromCtx(ctx), json, args, "application/json");
}

/// The constructor and Response.json use the same status and body rules.
fn initialized(vm: *Vm, host: *FetchHost, body: Value, args: []const Value, content_type: ?[]const u8) !Value {
    var status: u16 = 200;
    var status_text: []const u8 = "";
    var init_headers: Value = .undefined;
    if (args.len > 1 and args[1] == .object) {
        const init = args[1].object;
        if (init.get("status")) |sv| if (sv != .undefined) {
            status = @truncate(@as(u32, @bitCast((Value{ .number = try vm.toNumber(sv) }).toInt32())));
        };
        if (init.get("statusText")) |stv| if (stv != .undefined) {
            status_text = (try vm.valueToString(stv)).bytes;
            const text = std.unicode.Utf8View.init(status_text) catch return vm.throwJsError("TypeError", "Invalid status text");
            var it = text.iterator();
            while (it.nextCodepoint()) |cp| {
                if ((cp < 32 and cp != '\t') or cp == 127 or cp > 255) return vm.throwJsError("TypeError", "Invalid status text");
            }
        };
        if (init.get("headers")) |hv| init_headers = hv;
    }
    if (status < 200 or status > 599) return vm.throwJsError("RangeError", "Invalid response status");
    if (body != .null_val and (status == 204 or status == 205 or status == 304)) return vm.throwJsError("TypeError", "Response status does not allow a body");
    const resp = try makeResponseObj(vm, host, "", status, status_text, "default", body, &.{});
    const headers = resp.getOwn("headers").?;
    if (!init_headers.isNullish()) try populateHeadersFromValue(vm, host, headers.object, init_headers);
    if (content_type) |mime| {
        const map = try headers_mod.receiver(vm, headers);
        if (map.getOwn("content-type") == null) try headersSetInternal(vm, host.allocator, headers.object, "content-type", mime, false);
    }
    return .{ .object = resp };
}

fn jsResponseStaticError(vm_p: *anyopaque, ctx: ?*anyopaque, _: Value, _: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const host = hostFromCtx(ctx);
    const resp = try makeResponseObj(vm, host, "", 0, "", "error", .null_val, &.{});
    return .{ .object = resp };
}

fn jsBodyUsed(vm_p: *anyopaque, _: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
    const state = try body_mod.response(vmFromOpaque(vm_p), this_val);
    return .{ .bool_val = state.disturbed };
}

fn jsResponseClone(vm_p: *anyopaque, ctx: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const host = hostFromCtx(ctx);
    const state = try body_mod.response(vm, this_val);
    if (state.disturbed) return vm.throwJsError("TypeError", "Body has already been consumed");
    const body = state.bytes;
    const obj = this_val.object;
    const url_s = if (obj.getOwn("url")) |v| (try vm.valueToString(v)).bytes else "";
    const status_n: u16 = if (obj.getOwn("status")) |v| @intFromFloat(@max(0.0, @min(v.toNumber(), 599.0))) else 200;
    const st_s = if (obj.getOwn("statusText")) |v| (try vm.valueToString(v)).bytes else "";
    const type_s = if (obj.getOwn("type")) |v| (try vm.valueToString(v)).bytes else "default";
    const clone_obj = try makeResponseObj(vm, host, url_s, status_n, st_s, type_s, if (state.is_null) .null_val else try body_mod.extractBody(vm, body), &.{});
    if (obj.getOwn("headers")) |src_hdrs| {
        if (clone_obj.getOwn("headers")) |dst_hdrs| {
            if (dst_hdrs == .object) {
                try populateHeadersFromValue(vm, host, dst_hdrs.object, src_hdrs);
            }
        }
    }
    return .{ .object = clone_obj };
}
