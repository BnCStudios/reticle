const std = @import("std");
const js_mod = @import("js");
const forms_mod = @import("../forms.zig");
const guard = @import("../guard.zig");
const security_mod = @import("../security.zig");
const body_mod = @import("body.zig");
const form_data_mod = @import("form_data.zig");
const headers_mod = @import("headers.zig");
const host_mod = @import("host.zig");
const state_mod = @import("state.zig");

const Value = js_mod.Value;
const Vm = js_mod.vm.Vm;
const JsObject = js_mod.value.JsObject;
const CredentialsMode = state_mod.CredentialsMode;
const FetchHost = host_mod.FetchHost;
const FetchMode = state_mod.FetchMode;
const addMethod = host_mod.addMethod;
const headersSetInternal = headers_mod.headersSetInternal;
const hostFromCtx = host_mod.hostFromCtx;
const jsBodyArrayBuffer = body_mod.jsBodyArrayBuffer;
const jsBodyJson = body_mod.jsBodyJson;
const jsBodyText = body_mod.jsBodyText;
const makeHeadersObj = headers_mod.makeHeadersObj;
const populateHeadersFromValue = headers_mod.populateHeadersFromValue;
const serializeFormDataValueAlloc = form_data_mod.serializeFormDataValueAlloc;
const setCtorProto = host_mod.setCtorProto;
const vmFromOpaque = host_mod.vmFromOpaque;

pub fn install(host: *FetchHost) !void {
    const vm = &host.js.inner;
    const req_proto = try vm.heap.newObject(vm.object_proto);
    try addMethod(vm, req_proto, "text", host, jsBodyText);
    try addMethod(vm, req_proto, "json", host, jsBodyJson);
    try addMethod(vm, req_proto, "arrayBuffer", host, jsBodyArrayBuffer);
    try addMethod(vm, req_proto, "clone", host, jsRequestClone);
    host.request_proto = req_proto;

    const req_ctor = try vm.heap.newNativeFn("Request", guard.guarded(FetchHost, jsRequestCtor), host);
    try setCtorProto(vm, req_ctor, req_proto);
    try vm.setGlobal("Request", .{ .native_fn = req_ctor });
}

pub fn makeRequestObj(vm: *Vm, host: *FetchHost, args: []const Value) !*JsObject {
    const ha = vm.heap.alloc();
    const obj = try vm.heap.newObject(host.request_proto);
    const hdr_obj = try makeHeadersObj(vm, host);

    var raw_url: []const u8 = "";
    var method_raw: []const u8 = "GET";
    var body_val: Value = .undefined;
    var creds = CredentialsMode.same_origin;
    var mode = FetchMode.cors;
    var signal_val: Value = .undefined;

    if (args.len > 0) {
        if (args[0] == .object and args[0].object.getOwn("__zbe_kind") != null and
            args[0].object.getOwn("__zbe_kind").? == .string and
            std.mem.eql(u8, args[0].object.getOwn("__zbe_kind").?.string.bytes, "Request"))
        {
            const src = args[0].object;
            if (src.getOwn("url")) |u| raw_url = (try vm.valueToString(u)).bytes;
            if (src.getOwn("method")) |m| method_raw = (try vm.valueToString(m)).bytes;
            if (src.getOwn("__zbe_body")) |b| body_val = b;
            if (src.getOwn("credentials")) |c| creds = CredentialsMode.parse((try vm.valueToString(c)).bytes);
            if (src.getOwn("mode")) |md| mode = FetchMode.parse((try vm.valueToString(md)).bytes);
            if (src.getOwn("signal")) |sg| signal_val = sg;
            if (src.getOwn("headers")) |sh| try populateHeadersFromValue(vm, host, hdr_obj, sh);
        } else {
            raw_url = (try vm.valueToString(args[0])).bytes;
        }
    }

    if (args.len > 1 and args[1] == .object) {
        const init = args[1].object;
        if (init.get("method")) |mv| {
            if (mv != .undefined) method_raw = (try vm.valueToString(mv)).bytes;
        }
        if (init.get("headers")) |hv| {
            if (hv != .undefined and hv != .null_val) try populateHeadersFromValue(vm, host, hdr_obj, hv);
        }
        if (init.get("body")) |bv| {
            if (bv != .undefined and bv != .null_val) body_val = bv;
        }
        if (init.get("credentials")) |cv| {
            if (cv != .undefined) creds = CredentialsMode.parse((try vm.valueToString(cv)).bytes);
        }
        if (init.get("mode")) |mdv| {
            if (mdv != .undefined) mode = FetchMode.parse((try vm.valueToString(mdv)).bytes);
        }
        if (init.get("signal")) |sv| {
            if (sv != .undefined and sv != .null_val) signal_val = sv;
        }
    }

    const resolved_url = try security_mod.resolveUrlAlloc(host.allocator, host.current_url.*, raw_url);
    defer host.allocator.free(resolved_url);

    // Uppercase HTTP method
    var method_upper: [32]u8 = undefined;
    const mlen = @min(method_raw.len, method_upper.len);
    for (method_raw[0..mlen], 0..) |c, i| method_upper[i] = std.ascii.toUpper(c);

    // Serialize FormData body if passed directly
    var body_str_val: Value = .{ .string = try vm.heap.newString("") };
    if (body_val != .undefined and body_val != .null_val) {
        if (try serializeFormDataValueAlloc(host.allocator, body_val)) |mp| {
            defer host.allocator.free(mp);
            body_str_val = .{ .string = try vm.heap.newString(mp) };
            // Set multipart content-type if not explicitly provided
            const map_val = hdr_obj.getOwn("__zbe_headers");
            if (map_val == null or map_val.? != .object or map_val.?.object.getOwn("content-type") == null) {
                try headersSetInternal(vm, host.allocator, hdr_obj, "content-type", forms_mod.FormEnctype.multipart.mimeType(), false);
            }
        } else {
            body_str_val = .{ .string = try vm.valueToString(body_val) };
        }
    }

    try obj.set(ha, "__zbe_kind", .{ .string = try vm.heap.newString("Request") });
    try obj.set(ha, "url", .{ .string = try vm.heap.newString(resolved_url) });
    try obj.set(ha, "method", .{ .string = try vm.heap.newString(method_upper[0..mlen]) });
    try obj.set(ha, "headers", .{ .object = hdr_obj });
    try obj.set(ha, "__zbe_body", body_str_val);
    try obj.set(ha, "credentials", .{ .string = try vm.heap.newString(creds.name()) });
    try obj.set(ha, "mode", .{ .string = try vm.heap.newString(mode.name()) });
    try obj.set(ha, "signal", signal_val);
    try obj.set(ha, "bodyUsed", .{ .bool_val = false });
    return obj;
}

fn jsRequestCtor(vm_p: *anyopaque, ctx: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const host = hostFromCtx(ctx);
    if (args.len == 0) return vm.throwJsError("TypeError", "Request requires at least 1 argument");
    const obj = try makeRequestObj(vm, host, args);
    return .{ .object = obj };
}

fn jsRequestClone(vm_p: *anyopaque, ctx: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const host = hostFromCtx(ctx);
    if (this_val != .object) return vm.throwJsError("TypeError", "Invalid Request");
    const obj = try makeRequestObj(vm, host, &.{this_val});
    return .{ .object = obj };
}
