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
const RedirectMode = @import("hosted.zig").RedirectMode;
const addMethod = host_mod.addMethod;
const headersSetInternal = headers_mod.headersSetInternal;
const hostFromCtx = host_mod.hostFromCtx;
const makeHeadersObj = headers_mod.makeHeadersObj;
const populateHeadersFromValue = headers_mod.populateHeadersFromValue;
const serializeFormDataValueAlloc = form_data_mod.serializeFormDataValueAlloc;
const setCtorProto = host_mod.setCtorProto;
const vmFromOpaque = host_mod.vmFromOpaque;

pub fn install(host: *FetchHost) !void {
    const vm = &host.js.inner;
    const req_proto = try vm.heap.newObject(vm.realm.object_proto);
    try addMethod(vm, req_proto, "text", host, body_mod.reader(.request, .text));
    try addMethod(vm, req_proto, "json", host, body_mod.reader(.request, .json));
    try addMethod(vm, req_proto, "arrayBuffer", host, body_mod.reader(.request, .array_buffer));
    try addMethod(vm, req_proto, "bytes", host, body_mod.reader(.request, .bytes));
    try addMethod(vm, req_proto, "clone", host, jsRequestClone);
    host.request_proto = req_proto;

    const req_ctor = try vm.heap.newNativeFn("Request", guard.guarded(FetchHost, jsRequestCtor), host);
    try setCtorProto(vm, req_ctor, req_proto);
    try vm.setGlobal("Request", .{ .native_fn = req_ctor });
}

/// `caller` starts the messages of what it throws.
pub fn makeRequestObj(vm: *Vm, host: *FetchHost, args: []const Value, caller: []const u8) !*JsObject {
    const ha = vm.heap.alloc();
    const hdr_obj = try makeHeadersObj(vm, host);

    var raw_url: []const u8 = "";
    var method_raw: []const u8 = "GET";
    var body_val: Value = .undefined;
    var is_body_given = false;
    var creds = CredentialsMode.same_origin;
    var mode = FetchMode.cors;
    var redirect: RedirectMode = .follow;
    var signal_val: Value = .undefined;
    // What the kind of a body says about it, if the page does not.
    var body_type: ?[]const u8 = null;

    if (args.len > 0) {
        if (body_mod.of(args[0], .request)) |body| {
            const src = args[0].object;
            if (src.getOwn("url")) |u| raw_url = (try vm.toUsvString(u)).bytes;
            if (src.getOwn("method")) |m| method_raw = (try vm.valueToString(m)).bytes;
            body_val = body;
            if (src.getOwn("credentials")) |c| creds = CredentialsMode.parse((try vm.valueToString(c)).bytes);
            if (src.getOwn("mode")) |md| mode = FetchMode.parse((try vm.valueToString(md)).bytes);
            if (src.getOwn("redirect")) |r| redirect = RedirectMode.parse((try vm.valueToString(r)).bytes) orelse .follow;
            if (src.getOwn("signal")) |sg| signal_val = sg;
            if (src.getOwn("headers")) |sh| try populateHeadersFromValue(vm, host, hdr_obj, sh);
        } else {
            raw_url = (try vm.toUsvString(args[0])).bytes;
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
            if (bv != .undefined and bv != .null_val) {
                body_val = bv;
                is_body_given = true;
                body_type = switch (bv) {
                    .string => "text/plain;charset=UTF-8",
                    .url_search_params => "application/x-www-form-urlencoded;charset=UTF-8",
                    else => null,
                };
            }
        }
        if (init.get("credentials")) |cv| {
            if (cv != .undefined) creds = CredentialsMode.parse((try vm.valueToString(cv)).bytes);
        }
        if (init.get("mode")) |mdv| {
            if (mdv != .undefined) mode = FetchMode.parse((try vm.valueToString(mdv)).bytes);
        }
        if (init.get("redirect")) |rv| {
            if (rv != .undefined) redirect = RedirectMode.parse((try vm.valueToString(rv)).bytes) orelse
                return vm.throwJsError("TypeError", "The provided value is not a valid enum value of type RequestRedirect.");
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

    // Of an empty body that comes from another request it is not known whether it was given.
    const has_body = switch (body_val) {
        .undefined, .null_val => false,
        .string => |text| is_body_given or text.bytes.len > 0,
        else => true,
    };
    if (has_body and (std.mem.eql(u8, method_upper[0..mlen], "GET") or std.mem.eql(u8, method_upper[0..mlen], "HEAD")))
        return vm.throwNamedError("TypeError", "{s}: Request with GET/HEAD method cannot have body.", caller);

    // Serialize FormData body if passed directly
    var body_str_val: Value = .{ .string = try vm.heap.newString("") };
    if (body_val != .undefined and body_val != .null_val) {
        if (try serializeFormDataValueAlloc(host.allocator, body_val)) |mp| {
            defer host.allocator.free(mp);
            body_str_val = .{ .string = try vm.heap.newString(mp) };
            // Set multipart content-type if not explicitly provided
            if (headers_mod.mapOf(.{ .object = hdr_obj }).?.getOwn("content-type") == null) {
                try headersSetInternal(vm, host.allocator, hdr_obj, "content-type", forms_mod.FormEnctype.multipart.mimeType(), false);
            }
        } else {
            body_str_val = try body_mod.extractBody(vm, body_val);
            if (body_type) |kind| if (headers_mod.mapOf(.{ .object = hdr_obj }).?.getOwn("content-type") == null) {
                try headersSetInternal(vm, host.allocator, hdr_obj, "content-type", kind, false);
            };
        }
    }

    const obj = (try body_mod.create(vm, host.request_proto.?, .{ .of = .request, .bytes = body_str_val })).object;
    try obj.set(ha, "url", .{ .string = try vm.heap.newString(resolved_url) });
    try obj.set(ha, "method", .{ .string = try vm.heap.newString(method_upper[0..mlen]) });
    try obj.set(ha, "headers", .{ .object = hdr_obj });
    try obj.set(ha, "credentials", .{ .string = try vm.heap.newString(creds.name()) });
    try obj.set(ha, "mode", .{ .string = try vm.heap.newString(mode.name()) });
    try obj.set(ha, "redirect", .{ .string = try vm.heap.newString(@tagName(redirect)) });
    try obj.set(ha, "signal", signal_val);
    try obj.set(ha, "bodyUsed", .{ .bool_val = false });
    return obj;
}

fn jsRequestCtor(vm_p: *anyopaque, ctx: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const host = hostFromCtx(ctx);
    if (args.len == 0) return vm.throwJsError("TypeError", "Request requires at least 1 argument");
    const obj = try makeRequestObj(vm, host, args, "Failed to construct 'Request'");
    return .{ .object = obj };
}

fn jsRequestClone(vm_p: *anyopaque, ctx: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const host = hostFromCtx(ctx);
    if (body_mod.of(this_val, .request) == null) return vm.throwJsError("TypeError", "Illegal invocation");
    const obj = try makeRequestObj(vm, host, &.{this_val}, "Failed to execute 'clone' on 'Request'");
    return .{ .object = obj };
}
