const std = @import("std");
const dom_runtime_v2 = @import("dom_runtime_v2");
const js_v2 = @import("js_v2");
const storage_v2 = @import("storage_v2");
const security_mod = @import("security.zig");
const timers_mod = @import("timers.zig");
const devtools_mod = @import("devtools.zig");
const forms_mod = @import("forms.zig");
const guard = @import("guard.zig");

const Value = js_v2.Value;
const Vm = js_v2.vm.Vm;
const JsObject = js_v2.value.JsObject;
const JsPromise = js_v2.value.JsPromise;
const Dom = dom_runtime_v2.Dom;
const NodeId = dom_runtime_v2.NodeId;

pub const max_fetch_routes: usize = 128;
pub const max_fetch_logs: usize = 256;
pub const max_abort_signals: usize = 128;
pub const max_abort_listeners_per_signal: usize = 32;
pub const max_in_flight_fetches: usize = 64;
pub const max_headers_per_object: usize = 64;
pub const max_form_data_entries: usize = 256;

pub const CredentialsMode = enum {
    omit,
    same_origin,
    include,

    pub fn parse(raw: []const u8) CredentialsMode {
        const s = std.mem.trim(u8, raw, " \t\r\n");
        if (std.ascii.eqlIgnoreCase(s, "omit")) return .omit;
        if (std.ascii.eqlIgnoreCase(s, "include")) return .include;
        return .same_origin;
    }

    pub fn name(self: CredentialsMode) []const u8 {
        return switch (self) {
            .omit => "omit",
            .same_origin => "same-origin",
            .include => "include",
        };
    }
};

pub const FetchMode = enum {
    cors,
    no_cors,
    same_origin,

    pub fn parse(raw: []const u8) FetchMode {
        const s = std.mem.trim(u8, raw, " \t\r\n");
        if (std.ascii.eqlIgnoreCase(s, "no-cors")) return .no_cors;
        if (std.ascii.eqlIgnoreCase(s, "same-origin")) return .same_origin;
        return .cors;
    }

    pub fn name(self: FetchMode) []const u8 {
        return switch (self) {
            .cors => "cors",
            .no_cors => "no-cors",
            .same_origin => "same-origin",
        };
    }
};

pub const FetchHeader = struct {
    name: []const u8,
    value: []const u8,
};

pub const OwnedHeader = struct {
    name: []u8,
    value: []u8,

    pub fn deinit(self: *OwnedHeader, allocator: std.mem.Allocator) void {
        allocator.free(self.name);
        allocator.free(self.value);
    }
};

pub const FetchRouteSpec = struct {
    url: []const u8,
    /// Optional HTTP method filter (e.g. "GET", "POST", "OPTIONS"). `null` matches any method.
    method: ?[]const u8 = null,
    status: u16 = 200,
    status_text: []const u8 = "OK",
    body: []const u8 = "",
    headers: []const FetchHeader = &.{},
    set_cookies: []const []const u8 = &.{},
    /// Deterministic virtual-clock delay before the response resolves (allows mid-flight abort/timeout tests).
    delay_ms: u64 = 0,
};

pub const FetchRoute = struct {
    url: []u8,
    method: ?[]u8 = null,
    status: u16 = 200,
    status_text: []u8,
    body: []u8,
    headers: []OwnedHeader,
    set_cookies: [][]u8,
    delay_ms: u64 = 0,

    pub fn deinit(self: *FetchRoute, allocator: std.mem.Allocator) void {
        allocator.free(self.url);
        if (self.method) |m| allocator.free(m);
        allocator.free(self.status_text);
        allocator.free(self.body);
        for (self.headers) |*h| h.deinit(allocator);
        if (self.headers.len > 0) allocator.free(self.headers);
        for (self.set_cookies) |c| allocator.free(c);
        if (self.set_cookies.len > 0) allocator.free(self.set_cookies);
    }

    pub fn getHeader(self: *const FetchRoute, name: []const u8) ?[]const u8 {
        for (self.headers) |h| {
            if (std.ascii.eqlIgnoreCase(h.name, name)) return h.value;
        }
        return null;
    }

    pub fn corsHeaders(self: *const FetchRoute) storage_v2.policy.CorsResponseHeaders {
        return .{
            .allow_origin = self.getHeader("access-control-allow-origin"),
            .allow_credentials = self.getHeader("access-control-allow-credentials"),
            .allow_methods = self.getHeader("access-control-allow-methods"),
            .allow_headers = self.getHeader("access-control-allow-headers"),
            .max_age = self.getHeader("access-control-max-age"),
        };
    }
};

pub const FetchOutcome = enum {
    ok,
    aborted,
    ssrf_blocked,
    csp_blocked,
    cors_blocked,
    network_error,
};

pub const FetchLogEntry = struct {
    request_id: u64,
    url: []u8,
    method: []u8,
    body: []u8,
    cookie_header: []u8,
    content_type: []u8,
    credentials: CredentialsMode,
    is_preflight: bool = false,
    status: u16 = 0,
    outcome: FetchOutcome = .ok,

    pub fn deinit(self: *FetchLogEntry, allocator: std.mem.Allocator) void {
        allocator.free(self.url);
        allocator.free(self.method);
        allocator.free(self.body);
        allocator.free(self.cookie_header);
        allocator.free(self.content_type);
    }
};

pub const AbortSignalEntry = struct {
    id: u32,
    aborted: bool = false,
    reason: Value = .undefined,
    js_obj: *JsObject,
    listeners: [max_abort_listeners_per_signal]Value = @splat(.undefined),
    listener_count: usize = 0,
    timeout_due_ms: ?u64 = null,
    active: bool = true,
};

pub const InFlightFetch = struct {
    id: u32,
    request_id: u64,
    due_ms: u64,
    signal_id: ?u32,
    promise: *JsPromise,
    response_obj: *JsObject,
    url: []u8,
    status: u16,
    status_text: []u8,
    mime_type: []u8,
    body_len: usize,
    set_cookies: [][]u8,
    apply_cookies: bool,
    settled: bool = false,

    pub fn deinit(self: *InFlightFetch, allocator: std.mem.Allocator) void {
        allocator.free(self.url);
        allocator.free(self.status_text);
        allocator.free(self.mime_type);
        for (self.set_cookies) |c| allocator.free(c);
        if (self.set_cookies.len > 0) allocator.free(self.set_cookies);
    }
};

pub const FetchState = struct {
    allocator: std.mem.Allocator,
    routes: std.ArrayList(FetchRoute) = .empty,
    logs: std.ArrayList(FetchLogEntry) = .empty,
    signals: std.ArrayList(AbortSignalEntry) = .empty,
    in_flight: std.ArrayList(InFlightFetch) = .empty,
    next_signal_id: u32 = 1,
    next_flight_id: u32 = 1,

    pub fn init(allocator: std.mem.Allocator) FetchState {
        return .{ .allocator = allocator };
    }

    pub fn deinit(self: *FetchState) void {
        self.clearDocumentState();
        self.signals.deinit(self.allocator);
        self.in_flight.deinit(self.allocator);
        for (self.routes.items) |*r| r.deinit(self.allocator);
        self.routes.deinit(self.allocator);
        for (self.logs.items) |*l| l.deinit(self.allocator);
        self.logs.deinit(self.allocator);
    }

    /// Clears per-document JS objects (AbortSignals and pending fetches) on navigation.
    pub fn clearDocumentState(self: *FetchState) void {
        self.signals.clearRetainingCapacity();
        for (self.in_flight.items) |*f| f.deinit(self.allocator);
        self.in_flight.clearRetainingCapacity();
        self.next_signal_id = 1;
        self.next_flight_id = 1;
    }

    pub fn clearLogs(self: *FetchState) void {
        for (self.logs.items) |*l| l.deinit(self.allocator);
        self.logs.clearRetainingCapacity();
    }

    pub fn addRoute(self: *FetchState, spec: FetchRouteSpec) !void {
        const alloc = self.allocator;
        const url_dup = try alloc.dupe(u8, spec.url);
        errdefer alloc.free(url_dup);
        const method_dup: ?[]u8 = if (spec.method) |m| try alloc.dupe(u8, m) else null;
        errdefer if (method_dup) |m| alloc.free(m);
        const st_dup = try alloc.dupe(u8, spec.status_text);
        errdefer alloc.free(st_dup);
        const body_dup = try alloc.dupe(u8, spec.body);
        errdefer alloc.free(body_dup);

        var hdrs: []OwnedHeader = &.{};
        if (spec.headers.len > 0) {
            hdrs = try alloc.alloc(OwnedHeader, spec.headers.len);
            var filled: usize = 0;
            errdefer {
                for (hdrs[0..filled]) |*h| h.deinit(alloc);
                alloc.free(hdrs);
            }
            for (spec.headers) |h| {
                const n = try alloc.dupe(u8, h.name);
                errdefer alloc.free(n);
                const v = try alloc.dupe(u8, h.value);
                hdrs[filled] = .{ .name = n, .value = v };
                filled += 1;
            }
        }
        errdefer {
            for (hdrs) |*h| h.deinit(alloc);
            if (hdrs.len > 0) alloc.free(hdrs);
        }

        var cks: [][]u8 = &.{};
        if (spec.set_cookies.len > 0) {
            cks = try alloc.alloc([]u8, spec.set_cookies.len);
            var filled: usize = 0;
            errdefer {
                for (cks[0..filled]) |c| alloc.free(c);
                alloc.free(cks);
            }
            for (spec.set_cookies) |c| {
                cks[filled] = try alloc.dupe(u8, c);
                filled += 1;
            }
        }
        errdefer {
            for (cks) |c| alloc.free(c);
            if (cks.len > 0) alloc.free(cks);
        }

        const new_route = FetchRoute{
            .url = url_dup,
            .method = method_dup,
            .status = spec.status,
            .status_text = st_dup,
            .body = body_dup,
            .headers = hdrs,
            .set_cookies = cks,
            .delay_ms = spec.delay_ms,
        };

        // Replace existing route with identical url + method.
        for (self.routes.items) |*r| {
            const same_method = (r.method == null and new_route.method == null) or
                (r.method != null and new_route.method != null and std.ascii.eqlIgnoreCase(r.method.?, new_route.method.?));
            if (same_method and std.mem.eql(u8, r.url, new_route.url)) {
                r.deinit(alloc);
                r.* = new_route;
                return;
            }
        }

        if (self.routes.items.len >= max_fetch_routes) return error.RouteLimitExceeded;
        try self.routes.append(alloc, new_route);
    }

    pub fn findRoute(self: *const FetchState, url: []const u8, method: []const u8) ?*const FetchRoute {
        // Exact method match takes priority over wildcard-method route.
        for (self.routes.items) |*r| {
            if (r.method) |rm| {
                if (std.ascii.eqlIgnoreCase(rm, method) and std.mem.eql(u8, r.url, url)) {
                    return r;
                }
            }
        }
        for (self.routes.items) |*r| {
            if (r.method == null and std.mem.eql(u8, r.url, url)) {
                return r;
            }
        }
        return null;
    }

    pub fn findSignal(self: *FetchState, id: u32) ?*AbortSignalEntry {
        for (self.signals.items) |*s| {
            if (s.active and s.id == id) return s;
        }
        return null;
    }

    pub fn recordLog(
        self: *FetchState,
        request_id: u64,
        url: []const u8,
        method: []const u8,
        body: []const u8,
        cookie_header: []const u8,
        content_type: []const u8,
        credentials: CredentialsMode,
        is_preflight: bool,
        status: u16,
        outcome: FetchOutcome,
    ) !void {
        const alloc = self.allocator;
        const u_d = try alloc.dupe(u8, url);
        errdefer alloc.free(u_d);
        const m_d = try alloc.dupe(u8, method);
        errdefer alloc.free(m_d);
        const b_d = try alloc.dupe(u8, body);
        errdefer alloc.free(b_d);
        const c_d = try alloc.dupe(u8, cookie_header);
        errdefer alloc.free(c_d);
        const ct_d = try alloc.dupe(u8, content_type);
        errdefer alloc.free(ct_d);

        if (self.logs.items.len >= max_fetch_logs) {
            self.logs.items[0].deinit(alloc);
            _ = self.logs.orderedRemove(0);
        }
        try self.logs.append(alloc, .{
            .request_id = request_id,
            .url = u_d,
            .method = m_d,
            .body = b_d,
            .cookie_header = c_d,
            .content_type = ct_d,
            .credentials = credentials,
            .is_preflight = is_preflight,
            .status = status,
            .outcome = outcome,
        });
    }

    /// Returns the earliest due timestamp across pending AbortSignal timeouts and in-flight fetches.
    pub fn nextAsyncDueMs(self: *const FetchState, target_ms: u64) ?u64 {
        var best: ?u64 = null;
        for (self.signals.items) |s| {
            if (!s.active or s.aborted) continue;
            if (s.timeout_due_ms) |due| {
                if (due <= target_ms) {
                    best = if (best) |b| @min(b, due) else due;
                }
            }
        }
        for (self.in_flight.items) |f| {
            if (f.settled) continue;
            if (f.due_ms <= target_ms) {
                best = if (best) |b| @min(b, f.due_ms) else f.due_ms;
            }
        }
        return best;
    }
};

/// Host context bound to Fetch/Abort/FormData native functions.
pub const FetchHost = struct {
    allocator: std.mem.Allocator,
    dom: *Dom,
    js: *js_v2.Engine,
    profile: *storage_v2.ProfileSnapshot,
    current_origin: *storage_v2.Origin,
    current_url: *[]u8,
    epoch_s: *i64,
    timers: *timers_mod.TimerQueue,
    devtools: *devtools_mod.DevToolsBridge,
    fetch_state: *FetchState,
    ssrf_mode: *security_mod.SsrfMode,
    csp: *?storage_v2.policy.CspList,
    refresh_cookie_ctx: ?*anyopaque = null,
    refresh_cookie_fn: ?*const fn (?*anyopaque) anyerror!void = null,
    sync_dom_fn: ?*const fn (?*anyopaque) anyerror!void = null,
    report_exception_fn: ?*const fn (?*anyopaque, anyerror) anyerror!void = null,
    failures: guard.FailureSink = .{},

    headers_proto: ?*JsObject = null,
    request_proto: ?*JsObject = null,
    response_proto: ?*JsObject = null,
    abort_controller_proto: ?*JsObject = null,
    abort_signal_proto: ?*JsObject = null,
    form_data_proto: ?*JsObject = null,

    pub fn clearProtos(self: *FetchHost) void {
        self.headers_proto = null;
        self.request_proto = null;
        self.response_proto = null;
        self.abort_controller_proto = null;
        self.abort_signal_proto = null;
        self.form_data_proto = null;
    }

    pub fn refreshCookies(self: *FetchHost) !void {
        if (self.refresh_cookie_fn) |f| {
            try f(self.refresh_cookie_ctx);
        }
    }

    /// Logs an uncaught exception of the page. Returns every other error.
    fn reportException(self: *FetchHost, err: anyerror) !void {
        const f = self.report_exception_fn orelse return err;
        try f(self.refresh_cookie_ctx, err);
    }

    pub fn syncDom(self: *FetchHost) !void {
        if (self.sync_dom_fn) |f| {
            try f(self.refresh_cookie_ctx);
        }
    }
};

fn vmFromOpaque(ptr: *anyopaque) *Vm {
    return @ptrCast(@alignCast(ptr));
}

fn hostFromCtx(ctx: ?*anyopaque) *FetchHost {
    return @ptrCast(@alignCast(ctx.?));
}

fn addMethod(vm: *Vm, obj: *JsObject, name: []const u8, host: *FetchHost, comptime func: js_v2.NativeFnPtr) !void {
    const nf = try vm.heap.newNativeFn(name, guard.guarded(FetchHost, func), host);
    try obj.set(vm.heap.alloc(), name, .{ .native_fn = nf });
}

fn setStaticMethod(vm: *Vm, ctor: *js_v2.value.JsNativeFn, name: []const u8, host: *FetchHost, comptime func: js_v2.NativeFnPtr) !void {
    const ha = vm.heap.alloc();
    if (ctor.props == null) {
        ctor.props = try vm.heap.newObject(vm.object_proto);
    }
    const nf = try vm.heap.newNativeFn(name, guard.guarded(FetchHost, func), host);
    try ctor.props.?.set(ha, name, .{ .native_fn = nf });
}

fn setCtorProto(vm: *Vm, ctor: *js_v2.value.JsNativeFn, proto: *JsObject) !void {
    const ha = vm.heap.alloc();
    if (ctor.props == null) {
        ctor.props = try vm.heap.newObject(vm.object_proto);
    }
    try ctor.props.?.set(ha, "prototype", .{ .object = proto });
}

/// Installs `Headers`, `Request`, `Response`, `AbortController`, `AbortSignal`,
/// `FormData`, and `fetch` onto the JS VM global environment.
pub fn installApis(host: *FetchHost) !void {
    const vm = &host.js.inner;

    // 1. Headers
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

    // 2. AbortSignal & AbortController
    const signal_proto = try vm.heap.newObject(vm.object_proto);
    try addMethod(vm, signal_proto, "addEventListener", host, jsSignalAddEventListener);
    try addMethod(vm, signal_proto, "removeEventListener", host, jsSignalRemoveEventListener);
    try addMethod(vm, signal_proto, "throwIfAborted", host, jsSignalThrowIfAborted);
    host.abort_signal_proto = signal_proto;

    const signal_ctor = try vm.heap.newNativeFn("AbortSignal", guard.guarded(FetchHost, jsAbortSignalCtor), host);
    try setCtorProto(vm, signal_ctor, signal_proto);
    try setStaticMethod(vm, signal_ctor, "abort", host, jsAbortSignalStaticAbort);
    try setStaticMethod(vm, signal_ctor, "timeout", host, jsAbortSignalStaticTimeout);
    try vm.setGlobal("AbortSignal", .{ .native_fn = signal_ctor });

    const ctrl_proto = try vm.heap.newObject(vm.object_proto);
    try addMethod(vm, ctrl_proto, "abort", host, jsAbortControllerAbort);
    host.abort_controller_proto = ctrl_proto;

    const ctrl_ctor = try vm.heap.newNativeFn("AbortController", guard.guarded(FetchHost, jsAbortControllerCtor), host);
    try setCtorProto(vm, ctrl_ctor, ctrl_proto);
    try vm.setGlobal("AbortController", .{ .native_fn = ctrl_ctor });

    // 3. FormData
    const fd_proto = try vm.heap.newObject(vm.object_proto);
    try addMethod(vm, fd_proto, "append", host, jsFormDataAppend);
    try addMethod(vm, fd_proto, "set", host, jsFormDataSet);
    try addMethod(vm, fd_proto, "get", host, jsFormDataGet);
    try addMethod(vm, fd_proto, "getAll", host, jsFormDataGetAll);
    try addMethod(vm, fd_proto, "has", host, jsFormDataHas);
    try addMethod(vm, fd_proto, "delete", host, jsFormDataDelete);
    try addMethod(vm, fd_proto, "forEach", host, jsFormDataForEach);
    try addMethod(vm, fd_proto, "entries", host, jsFormDataEntries);
    try addMethod(vm, fd_proto, "keys", host, jsFormDataKeys);
    try addMethod(vm, fd_proto, "values", host, jsFormDataValues);
    host.form_data_proto = fd_proto;

    const fd_ctor = try vm.heap.newNativeFn("FormData", guard.guarded(FetchHost, jsFormDataCtor), host);
    try setCtorProto(vm, fd_ctor, fd_proto);
    try vm.setGlobal("FormData", .{ .native_fn = fd_ctor });

    // 4. Request
    const req_proto = try vm.heap.newObject(vm.object_proto);
    try addMethod(vm, req_proto, "text", host, jsBodyText);
    try addMethod(vm, req_proto, "json", host, jsBodyJson);
    try addMethod(vm, req_proto, "arrayBuffer", host, jsBodyArrayBuffer);
    try addMethod(vm, req_proto, "clone", host, jsRequestClone);
    host.request_proto = req_proto;

    const req_ctor = try vm.heap.newNativeFn("Request", guard.guarded(FetchHost, jsRequestCtor), host);
    try setCtorProto(vm, req_ctor, req_proto);
    try vm.setGlobal("Request", .{ .native_fn = req_ctor });

    // 5. Response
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

    // 6. fetch()
    try vm.defineHostFn("fetch", host, guard.guarded(FetchHost, jsFetch));
}

// ---------------------------------------------------------------------------
// Headers implementation
// ---------------------------------------------------------------------------

fn makeHeadersObj(vm: *Vm, host: *FetchHost) !*JsObject {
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

fn headersSetInternal(vm: *Vm, allocator: std.mem.Allocator, headers_obj: *JsObject, name: []const u8, value: []const u8, append_mode: bool) !void {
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

fn populateHeadersFromValue(vm: *Vm, host: *FetchHost, headers_obj: *JsObject, init_val: Value) !void {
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

// ---------------------------------------------------------------------------
// AbortController & AbortSignal implementation
// ---------------------------------------------------------------------------

fn createAbortSignal(vm: *Vm, host: *FetchHost, pre_aborted: bool, reason: Value, timeout_due_ms: ?u64) !*JsObject {
    const fs = host.fetch_state;
    if (fs.signals.items.len >= max_abort_signals) {
        return error.HeapLimitExceeded;
    }
    const ha = vm.heap.alloc();
    const sig_obj = try vm.heap.newObject(host.abort_signal_proto);
    const id = fs.next_signal_id;
    fs.next_signal_id += 1;

    try sig_obj.set(ha, "__zbe_signal_id", .{ .number = @floatFromInt(id) });
    try sig_obj.set(ha, "__zbe_kind", .{ .string = try vm.heap.newString("AbortSignal") });
    try sig_obj.set(ha, "aborted", .{ .bool_val = pre_aborted });
    try sig_obj.set(ha, "reason", reason);
    try sig_obj.set(ha, "onabort", .null_val);

    try fs.signals.append(fs.allocator, .{
        .id = id,
        .aborted = pre_aborted,
        .reason = reason,
        .js_obj = sig_obj,
        .timeout_due_ms = timeout_due_ms,
        .active = true,
    });
    return sig_obj;
}

fn extractSignalId(val: Value) ?u32 {
    if (val != .object) return null;
    const id_v = val.object.getOwn("__zbe_signal_id") orelse return null;
    if (id_v != .number) return null;
    const n = id_v.number;
    if (!std.math.isFinite(n) or n < 1 or n > @as(f64, @floatFromInt(std.math.maxInt(u32)))) return null;
    return @intFromFloat(n);
}

fn makeDomException(vm: *Vm, name: []const u8, msg: []const u8) !Value {
    const err_obj = try vm.heap.newError(name, msg);
    return .{ .err = err_obj };
}

pub fn triggerAbortSignal(host: *FetchHost, signal_id: u32, reason_opt: ?Value) !void {
    const vm = &host.js.inner;
    const ha = vm.heap.alloc();
    const sig = host.fetch_state.findSignal(signal_id) orelse return;
    if (sig.aborted) return;

    const reason: Value = if (reason_opt) |r|
        (if (r != .undefined) r else try makeDomException(vm, "AbortError", "The operation was aborted"))
    else
        try makeDomException(vm, "AbortError", "The operation was aborted");

    sig.aborted = true;
    sig.reason = reason;
    sig.timeout_due_ms = null;

    try sig.js_obj.set(ha, "aborted", .{ .bool_val = true });
    try sig.js_obj.set(ha, "reason", reason);

    // Reject any in-flight fetches bound to this signal immediately.
    for (host.fetch_state.in_flight.items) |*flight| {
        if (flight.settled) continue;
        if (flight.signal_id) |fid| {
            if (fid == signal_id) {
                flight.settled = true;
                try host.devtools.noteNetworkLoadingFailed(
                    host.epoch_s.*,
                    host.timers.now_ms,
                    flight.request_id,
                    "Fetch",
                    "net::ERR_ABORTED",
                    true,
                );
                try host.fetch_state.recordLog(
                    flight.request_id,
                    flight.url,
                    "ABORT",
                    "",
                    "",
                    "",
                    .same_origin,
                    false,
                    0,
                    .aborted,
                );
                try vm.settlePromise(flight.promise, false, reason);
            }
        }
    }

    // Build abort event object.
    const ev = try vm.heap.newObject(vm.object_proto);
    try ev.set(ha, "type", .{ .string = try vm.heap.newString("abort") });
    try ev.set(ha, "target", .{ .object = sig.js_obj });
    try ev.set(ha, "currentTarget", .{ .object = sig.js_obj });

    // Invoke onabort handler if set.
    if (sig.js_obj.getOwn("onabort")) |onabort| {
        if (onabort == .function or onabort == .native_fn) {
            _ = vm.callValue(onabort, .{ .object = sig.js_obj }, &.{.{ .object = ev }}) catch |err| try host.reportException(err);
        }
    }

    // Snapshot listeners so callbacks can safely mutate listeners.
    var snap: [max_abort_listeners_per_signal]Value = undefined;
    const count = sig.listener_count;
    for (0..count) |i| snap[i] = sig.listeners[i];

    for (snap[0..count]) |cb| {
        if (cb == .function or cb == .native_fn) {
            _ = vm.callValue(cb, .{ .object = sig.js_obj }, &.{.{ .object = ev }}) catch |err| try host.reportException(err);
        }
    }
}

fn jsAbortControllerCtor(vm_p: *anyopaque, ctx: ?*anyopaque, _: Value, _: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const host = hostFromCtx(ctx);
    const ha = vm.heap.alloc();
    const ctrl = try vm.heap.newObject(host.abort_controller_proto);
    const sig = try createAbortSignal(vm, host, false, .undefined, null);
    try ctrl.set(ha, "signal", .{ .object = sig });
    try ctrl.set(ha, "__zbe_kind", .{ .string = try vm.heap.newString("AbortController") });
    return .{ .object = ctrl };
}

fn jsAbortControllerAbort(_: *anyopaque, ctx: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const host = hostFromCtx(ctx);
    if (this_val != .object) return .undefined;
    const sig_val = this_val.object.getOwn("signal") orelse return .undefined;
    const sig_id = extractSignalId(sig_val) orelse return .undefined;
    const reason_opt: ?Value = if (args.len > 0) args[0] else null;
    try triggerAbortSignal(host, sig_id, reason_opt);
    return .undefined;
}

fn jsAbortSignalCtor(vm_p: *anyopaque, _: ?*anyopaque, _: Value, _: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    return vm.throwJsError("TypeError", "Illegal constructor");
}

fn jsAbortSignalStaticAbort(vm_p: *anyopaque, ctx: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const host = hostFromCtx(ctx);
    const reason: Value = if (args.len > 0 and args[0] != .undefined)
        args[0]
    else
        try makeDomException(vm, "AbortError", "The operation was aborted");
    const sig = try createAbortSignal(vm, host, true, reason, null);
    return .{ .object = sig };
}

fn jsAbortSignalStaticTimeout(vm_p: *anyopaque, ctx: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const host = hostFromCtx(ctx);
    const delay_f = if (args.len > 0) args[0].toNumber() else 0.0;
    const delay_ms: u64 = if (std.math.isFinite(delay_f) and delay_f > 0)
        @intFromFloat(@min(delay_f, 86_400_000.0))
    else
        0;
    const due = host.timers.now_ms +| delay_ms;
    const sig = try createAbortSignal(vm, host, false, .undefined, due);
    return .{ .object = sig };
}

fn jsSignalAddEventListener(vm_p: *anyopaque, ctx: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const host = hostFromCtx(ctx);
    const sig_id = extractSignalId(this_val) orelse return .undefined;
    if (args.len < 2) return .undefined;
    const ev_type = try vm.valueToString(args[0]);
    if (!std.mem.eql(u8, ev_type.bytes, "abort")) return .undefined;
    if (args[1] != .function and args[1] != .native_fn) return .undefined;
    const sig = host.fetch_state.findSignal(sig_id) orelse return .undefined;
    if (sig.listener_count >= max_abort_listeners_per_signal) return .undefined;
    sig.listeners[sig.listener_count] = args[1];
    sig.listener_count += 1;
    return .undefined;
}

fn jsSignalRemoveEventListener(vm_p: *anyopaque, ctx: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const host = hostFromCtx(ctx);
    const sig_id = extractSignalId(this_val) orelse return .undefined;
    if (args.len < 2) return .undefined;
    const ev_type = try vm.valueToString(args[0]);
    if (!std.mem.eql(u8, ev_type.bytes, "abort")) return .undefined;
    const sig = host.fetch_state.findSignal(sig_id) orelse return .undefined;
    var i: usize = 0;
    while (i < sig.listener_count) : (i += 1) {
        if (valuesSameCallable(sig.listeners[i], args[1])) {
            var j = i;
            while (j + 1 < sig.listener_count) : (j += 1) {
                sig.listeners[j] = sig.listeners[j + 1];
            }
            sig.listener_count -= 1;
            sig.listeners[sig.listener_count] = .undefined;
            break;
        }
    }
    return .undefined;
}

fn valuesSameCallable(a: Value, b: Value) bool {
    return switch (a) {
        .function => |fa| b == .function and b.function == fa,
        .native_fn => |na| b == .native_fn and b.native_fn == na,
        else => false,
    };
}

fn jsSignalThrowIfAborted(vm_p: *anyopaque, ctx: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const host = hostFromCtx(ctx);
    const sig_id = extractSignalId(this_val) orelse return .undefined;
    const sig = host.fetch_state.findSignal(sig_id) orelse return .undefined;
    if (sig.aborted) {
        vm.thrown = sig.reason;
        return error.JsException;
    }
    return .undefined;
}

// ---------------------------------------------------------------------------
// FormData implementation
// ---------------------------------------------------------------------------

fn makeFormDataObj(vm: *Vm, host: *FetchHost) !*JsObject {
    const ha = vm.heap.alloc();
    const obj = try vm.heap.newObject(host.form_data_proto);
    const arr = try vm.heap.newArray();
    try obj.set(ha, "__zbe_fd_entries", .{ .array = arr });
    try obj.set(ha, "__zbe_kind", .{ .string = try vm.heap.newString("FormData") });
    return obj;
}

fn getFormDataArray(val: Value) ?*js_v2.value.JsArray {
    if (val != .object) return null;
    const ev = val.object.getOwn("__zbe_fd_entries") orelse return null;
    if (ev != .array) return null;
    return ev.array;
}

fn jsFormDataCtor(vm_p: *anyopaque, ctx: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const host = hostFromCtx(ctx);
    const ha = vm.heap.alloc();
    const obj = try makeFormDataObj(vm, host);
    const arr = getFormDataArray(.{ .object = obj }).?;

    if (args.len > 0 and args[0] == .object) {
        if (args[0].object.getOwn("__zbe_nid")) |nid_v| {
            if (nid_v == .number and std.math.isFinite(nid_v.number) and nid_v.number >= 0) {
                try host.syncDom();
                const form_id: NodeId = @intFromFloat(nid_v.number);
                const entries = try forms_mod.collectFormEntries(host.allocator, host.dom, form_id, null);
                defer forms_mod.freeEntries(host.allocator, entries);
                for (entries) |e| {
                    if (arr.items.items.len >= max_form_data_entries) break;
                    const pair = try vm.heap.newArray();
                    try pair.items.append(ha, .{ .string = try vm.heap.newString(e.name) });
                    try pair.items.append(ha, .{ .string = try vm.heap.newString(e.value) });
                    try arr.items.append(ha, .{ .array = pair });
                }
            }
        }
    }
    return .{ .object = obj };
}

fn jsFormDataAppend(vm_p: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const ha = vm.heap.alloc();
    const arr = getFormDataArray(this_val) orelse return .undefined;
    if (args.len < 2 or arr.items.items.len >= max_form_data_entries) return .undefined;
    const ks = try vm.valueToString(args[0]);
    const vs = try vm.valueToString(args[1]);
    const pair = try vm.heap.newArray();
    try pair.items.append(ha, .{ .string = ks });
    try pair.items.append(ha, .{ .string = vs });
    try arr.items.append(ha, .{ .array = pair });
    return .undefined;
}

fn jsFormDataSet(vm_p: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const ha = vm.heap.alloc();
    const arr = getFormDataArray(this_val) orelse return .undefined;
    if (args.len < 2) return .undefined;
    const ks = try vm.valueToString(args[0]);
    const vs = try vm.valueToString(args[1]);

    var replaced = false;
    var write_idx: usize = 0;
    for (arr.items.items) |item| {
        if (item == .array and item.array.items.items.len >= 2 and item.array.items.items[0] == .string and
            std.mem.eql(u8, item.array.items.items[0].string.bytes, ks.bytes))
        {
            if (!replaced) {
                item.array.items.items[1] = .{ .string = vs };
                arr.items.items[write_idx] = item;
                write_idx += 1;
                replaced = true;
            }
        } else {
            arr.items.items[write_idx] = item;
            write_idx += 1;
        }
    }
    arr.items.items.len = write_idx;
    if (!replaced and arr.items.items.len < max_form_data_entries) {
        const pair = try vm.heap.newArray();
        try pair.items.append(ha, .{ .string = ks });
        try pair.items.append(ha, .{ .string = vs });
        try arr.items.append(ha, .{ .array = pair });
    }
    return .undefined;
}

fn jsFormDataGet(vm_p: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const arr = getFormDataArray(this_val) orelse return .null_val;
    if (args.len == 0) return .null_val;
    const ks = try vm.valueToString(args[0]);
    for (arr.items.items) |item| {
        if (item == .array and item.array.items.items.len >= 2 and item.array.items.items[0] == .string and
            std.mem.eql(u8, item.array.items.items[0].string.bytes, ks.bytes))
        {
            return item.array.items.items[1];
        }
    }
    return .null_val;
}

fn jsFormDataGetAll(vm_p: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const ha = vm.heap.alloc();
    const out = try vm.heap.newArray();
    const arr = getFormDataArray(this_val) orelse return .{ .array = out };
    if (args.len == 0) return .{ .array = out };
    const ks = try vm.valueToString(args[0]);
    for (arr.items.items) |item| {
        if (item == .array and item.array.items.items.len >= 2 and item.array.items.items[0] == .string and
            std.mem.eql(u8, item.array.items.items[0].string.bytes, ks.bytes))
        {
            try out.items.append(ha, item.array.items.items[1]);
        }
    }
    return .{ .array = out };
}

fn jsFormDataHas(vm_p: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const arr = getFormDataArray(this_val) orelse return .{ .bool_val = false };
    if (args.len == 0) return .{ .bool_val = false };
    const ks = try vm.valueToString(args[0]);
    for (arr.items.items) |item| {
        if (item == .array and item.array.items.items.len >= 2 and item.array.items.items[0] == .string and
            std.mem.eql(u8, item.array.items.items[0].string.bytes, ks.bytes))
        {
            return .{ .bool_val = true };
        }
    }
    return .{ .bool_val = false };
}

fn jsFormDataDelete(vm_p: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const arr = getFormDataArray(this_val) orelse return .undefined;
    if (args.len == 0) return .undefined;
    const ks = try vm.valueToString(args[0]);
    var write_idx: usize = 0;
    for (arr.items.items) |item| {
        if (item == .array and item.array.items.items.len >= 2 and item.array.items.items[0] == .string and
            std.mem.eql(u8, item.array.items.items[0].string.bytes, ks.bytes))
        {
            continue;
        }
        arr.items.items[write_idx] = item;
        write_idx += 1;
    }
    arr.items.items.len = write_idx;
    return .undefined;
}

fn jsFormDataForEach(vm_p: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const arr = getFormDataArray(this_val) orelse return .undefined;
    if (args.len == 0) return .undefined;
    const cb = args[0];
    if (cb != .function and cb != .native_fn) return .undefined;
    // The callback may change the form data, and then sees what it adds.
    var i: usize = 0;
    while (i < arr.items.items.len) : (i += 1) {
        const item = arr.items.items[i];
        if (item == .array and item.array.items.items.len >= 2) {
            _ = try vm.callValue(cb, this_val, &.{ item.array.items.items[1], item.array.items.items[0], this_val });
        }
    }
    return .undefined;
}

fn jsFormDataEntries(vm_p: *anyopaque, _: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const ha = vm.heap.alloc();
    const out = try vm.heap.newArray();
    const arr = getFormDataArray(this_val) orelse return .{ .array = out };
    for (arr.items.items) |item| {
        if (item == .array and item.array.items.items.len >= 2) {
            const pair = try vm.heap.newArray();
            try pair.items.append(ha, item.array.items.items[0]);
            try pair.items.append(ha, item.array.items.items[1]);
            try out.items.append(ha, .{ .array = pair });
        }
    }
    return .{ .array = out };
}

fn jsFormDataKeys(vm_p: *anyopaque, _: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const ha = vm.heap.alloc();
    const out = try vm.heap.newArray();
    const arr = getFormDataArray(this_val) orelse return .{ .array = out };
    for (arr.items.items) |item| {
        if (item == .array and item.array.items.items.len >= 2) {
            try out.items.append(ha, item.array.items.items[0]);
        }
    }
    return .{ .array = out };
}

fn jsFormDataValues(vm_p: *anyopaque, _: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const ha = vm.heap.alloc();
    const out = try vm.heap.newArray();
    const arr = getFormDataArray(this_val) orelse return .{ .array = out };
    for (arr.items.items) |item| {
        if (item == .array and item.array.items.items.len >= 2) {
            try out.items.append(ha, item.array.items.items[1]);
        }
    }
    return .{ .array = out };
}

fn serializeFormDataValueAlloc(allocator: std.mem.Allocator, fd_val: Value) !?[]u8 {
    const arr = getFormDataArray(fd_val) orelse return null;
    var entries: std.ArrayList(forms_mod.FormFieldEntry) = .empty;
    defer {
        for (entries.items) |*e| e.deinit(allocator);
        entries.deinit(allocator);
    }
    for (arr.items.items) |item| {
        if (item == .array and item.array.items.items.len >= 2 and
            item.array.items.items[0] == .string and item.array.items.items[1] == .string)
        {
            const n = try allocator.dupe(u8, item.array.items.items[0].string.bytes);
            errdefer allocator.free(n);
            const v = try allocator.dupe(u8, item.array.items.items[1].string.bytes);
            errdefer allocator.free(v);
            try entries.append(allocator, .{ .name = n, .value = v });
        }
    }
    return try forms_mod.encodeMultipartAlloc(allocator, entries.items);
}

// ---------------------------------------------------------------------------
// Request & Response implementation
// ---------------------------------------------------------------------------

fn jsBodyText(vm_p: *anyopaque, _: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const p = try vm.heap.newPromise();
    if (this_val != .object) {
        try vm.settlePromise(p, false, try makeDomException(vm, "TypeError", "Invalid body receiver"));
        return .{ .promise = p };
    }
    if (this_val.object.getOwn("bodyUsed")) |bu| {
        if (bu.isTruthy()) {
            try vm.settlePromise(p, false, try makeDomException(vm, "TypeError", "Body has already been consumed"));
            return .{ .promise = p };
        }
    }
    try this_val.object.set(vm.heap.alloc(), "bodyUsed", .{ .bool_val = true });
    const body_val = this_val.object.getOwn("__zbe_body") orelse Value{ .string = try vm.heap.newString("") };
    const body_s = try vm.valueToString(body_val);
    try vm.resolvePromise(p, .{ .string = body_s });
    return .{ .promise = p };
}

fn jsBodyJson(vm_p: *anyopaque, _: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const p = try vm.heap.newPromise();
    if (this_val != .object) {
        try vm.settlePromise(p, false, try makeDomException(vm, "TypeError", "Invalid body receiver"));
        return .{ .promise = p };
    }
    if (this_val.object.getOwn("bodyUsed")) |bu| {
        if (bu.isTruthy()) {
            try vm.settlePromise(p, false, try makeDomException(vm, "TypeError", "Body has already been consumed"));
            return .{ .promise = p };
        }
    }
    try this_val.object.set(vm.heap.alloc(), "bodyUsed", .{ .bool_val = true });
    const body_val = this_val.object.getOwn("__zbe_body") orelse Value{ .string = try vm.heap.newString("") };
    const body_s = try vm.valueToString(body_val);

    // Invoke built-in JSON.parse(body)
    if (vm.global_env.get("JSON")) |json_val| {
        if (json_val == .object) {
            if (json_val.object.get("parse")) |parse_fn| {
                const parsed = vm.callValue(parse_fn, json_val, &.{.{ .string = body_s }}) catch |err| switch (err) {
                    else => return err,
                    error.JsException => {
                        const rej = vm.thrown orelse try makeDomException(vm, "SyntaxError", "Invalid JSON");
                        vm.thrown = null;
                        try vm.settlePromise(p, false, rej);
                        return .{ .promise = p };
                    },
                };
                try vm.resolvePromise(p, parsed);
                return .{ .promise = p };
            }
        }
    }
    try vm.settlePromise(p, false, try makeDomException(vm, "SyntaxError", "JSON.parse unavailable"));
    return .{ .promise = p };
}

fn jsBodyArrayBuffer(vm_p: *anyopaque, _: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const ha = vm.heap.alloc();
    const p = try vm.heap.newPromise();
    if (this_val != .object) {
        try vm.settlePromise(p, false, try makeDomException(vm, "TypeError", "Invalid body receiver"));
        return .{ .promise = p };
    }
    if (this_val.object.getOwn("bodyUsed")) |bu| {
        if (bu.isTruthy()) {
            try vm.settlePromise(p, false, try makeDomException(vm, "TypeError", "Body has already been consumed"));
            return .{ .promise = p };
        }
    }
    try this_val.object.set(ha, "bodyUsed", .{ .bool_val = true });
    const body_val = this_val.object.getOwn("__zbe_body") orelse Value{ .string = try vm.heap.newString("") };
    const body_s = try vm.valueToString(body_val);

    // Build ArrayBuffer-like object with byteLength and bytes array (Uint8-compatible).
    const ab = try vm.heap.newObject(vm.object_proto);
    const bytes_arr = try vm.heap.newArray();
    for (body_s.bytes) |b| {
        try bytes_arr.items.append(ha, .{ .number = @floatFromInt(b) });
    }
    try ab.set(ha, "byteLength", .{ .number = @floatFromInt(body_s.bytes.len) });
    try ab.set(ha, "bytes", .{ .array = bytes_arr });
    try vm.resolvePromise(p, .{ .object = ab });
    return .{ .promise = p };
}

fn makeResponseObj(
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

fn makeRequestObj(vm: *Vm, host: *FetchHost, args: []const Value) !*JsObject {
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

// ---------------------------------------------------------------------------
// fetch() execution pipeline
// ---------------------------------------------------------------------------

fn rejectFetchWithError(
    vm: *Vm,
    host: *FetchHost,
    promise: *JsPromise,
    request_id: u64,
    url: []const u8,
    method: []const u8,
    body: []const u8,
    cookie_hdr: []const u8,
    content_type: []const u8,
    creds: CredentialsMode,
    err_name: []const u8,
    err_msg: []const u8,
    cdp_err: []const u8,
    canceled: bool,
    outcome: FetchOutcome,
) !Value {
    try host.devtools.noteNetworkLoadingFailed(
        host.epoch_s.*,
        host.timers.now_ms,
        request_id,
        "Fetch",
        cdp_err,
        canceled,
    );
    try host.fetch_state.recordLog(
        request_id,
        url,
        method,
        body,
        cookie_hdr,
        content_type,
        creds,
        false,
        0,
        outcome,
    );
    const err_val = try makeDomException(vm, err_name, err_msg);
    try vm.settlePromise(promise, false, err_val);
    return .{ .promise = promise };
}

fn jsFetch(vm_p: *anyopaque, ctx: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const host = hostFromCtx(ctx);
    const alloc = host.allocator;
    const promise = try vm.heap.newPromise();

    if (args.len == 0) {
        try vm.settlePromise(promise, false, try makeDomException(vm, "TypeError", "fetch requires a URL"));
        return .{ .promise = promise };
    }

    const req_obj = try makeRequestObj(vm, host, args);
    const url_str = (req_obj.getOwn("url").?.string).bytes;
    const method_str = (req_obj.getOwn("method").?.string).bytes;
    const body_str = (req_obj.getOwn("__zbe_body").?.string).bytes;
    const creds = CredentialsMode.parse((req_obj.getOwn("credentials").?.string).bytes);
    const mode = FetchMode.parse((req_obj.getOwn("mode").?.string).bytes);
    const signal_val = req_obj.getOwn("signal") orelse .undefined;
    const signal_id = extractSignalId(signal_val);

    // Extract request headers for CORS & logging.
    var req_hdr_pairs: std.ArrayList(storage_v2.policy.HeaderPair) = .empty;
    defer req_hdr_pairs.deinit(alloc);
    var req_content_type: []const u8 = "";
    if (req_obj.getOwn("headers")) |hv| {
        if (hv == .object) {
            if (hv.object.getOwn("__zbe_headers")) |mv| {
                if (mv == .object) {
                    for (mv.object.props.items) |p| {
                        if (p.val == .string) {
                            try req_hdr_pairs.append(alloc, .{ .name = p.key, .value = p.val.string.bytes });
                            if (std.ascii.eqlIgnoreCase(p.key, "content-type")) {
                                req_content_type = p.val.string.bytes;
                            }
                        }
                    }
                }
            }
        }
    }

    const request_id = host.devtools.nextRequestId();

    // 1. Pre-aborted AbortSignal check
    if (signal_id) |sid| {
        if (host.fetch_state.findSignal(sid)) |sig| {
            if (sig.aborted) {
                try host.devtools.noteNetworkRequestWillBeSent(host.epoch_s.*, host.timers.now_ms, request_id, url_str, method_str, "Fetch");
                try host.devtools.noteNetworkLoadingFailed(host.epoch_s.*, host.timers.now_ms, request_id, "Fetch", "net::ERR_ABORTED", true);
                try host.fetch_state.recordLog(request_id, url_str, method_str, body_str, "", req_content_type, creds, false, 0, .aborted);
                const reason = if (sig.reason != .undefined) sig.reason else try makeDomException(vm, "AbortError", "The operation was aborted");
                try vm.settlePromise(promise, false, reason);
                return .{ .promise = promise };
            }
        }
    }

    try host.devtools.noteNetworkRequestWillBeSent(host.epoch_s.*, host.timers.now_ms, request_id, url_str, method_str, "Fetch");

    // 2. SSRF check
    security_mod.checkUrl(alloc, host.ssrf_mode.*, url_str) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.SsrfBlocked => {
            try host.devtools.noteSsrfBlock(host.epoch_s.*, host.timers.now_ms, url_str);
            return rejectFetchWithError(vm, host, promise, request_id, url_str, method_str, body_str, "", req_content_type, creds, "TypeError", "Failed to fetch: blocked by SSRF policy", "net::ERR_BLOCKED_BY_CLIENT", false, .ssrf_blocked);
        },
        error.InvalidUrl => {
            return rejectFetchWithError(vm, host, promise, request_id, url_str, method_str, body_str, "", req_content_type, creds, "TypeError", "Failed to fetch: invalid URL", "net::ERR_INVALID_URL", false, .network_error);
        },
    };

    // 3. CSP connect-src enforcement
    if (host.csp.*) |*csp| {
        const allowed = try csp.enforce(.connect_src, host.current_origin, url_str, null, null);
        if (!allowed) {
            try host.devtools.noteCspViolation(host.epoch_s.*, host.timers.now_ms, .connect_src, url_str);
            return rejectFetchWithError(vm, host, promise, request_id, url_str, method_str, body_str, "", req_content_type, creds, "TypeError", "Failed to fetch: blocked by Content Security Policy (connect-src)", "net::ERR_BLOCKED_BY_CSP", false, .csp_blocked);
        }
    }

    // 4. Determine target origin & credentials
    var target_origin = storage_v2.Origin.fromUrl(alloc, url_str) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => return rejectFetchWithError(vm, host, promise, request_id, url_str, method_str, body_str, "", req_content_type, creds, "TypeError", "Failed to fetch: invalid target origin", "net::ERR_INVALID_URL", false, .network_error),
    };
    defer target_origin.deinit(alloc);

    const is_same_origin = host.current_origin.isSameOrigin(&target_origin);
    if (mode == .same_origin and !is_same_origin) {
        return rejectFetchWithError(vm, host, promise, request_id, url_str, method_str, body_str, "", req_content_type, creds, "TypeError", "Failed to fetch: cross-origin request forbidden in same-origin mode", "net::ERR_FAILED", false, .cors_blocked);
    }

    const send_credentials = switch (creds) {
        .omit => false,
        .same_origin => is_same_origin,
        .include => true,
    };

    const cookie_hdr = if (send_credentials)
        try host.profile.cookies.cookieHeaderAlloc(alloc, url_str, host.epoch_s.*, .{
            .is_http_api = true,
            .is_same_site = is_same_origin,
        })
    else
        try alloc.dupe(u8, "");
    defer alloc.free(cookie_hdr);

    // 5. CORS preflight check when cross-origin and mode == .cors
    const cors_req = storage_v2.policy.CorsRequest{
        .request_origin = host.current_origin,
        .target_origin = &target_origin,
        .method = method_str,
        .credentials = send_credentials,
        .headers = req_hdr_pairs.items,
    };

    if (!is_same_origin and mode == .cors and storage_v2.policy.needsPreflight(cors_req)) {
        const preflight_req_id = host.devtools.nextRequestId();
        try host.devtools.noteNetworkRequestWillBeSent(host.epoch_s.*, host.timers.now_ms, preflight_req_id, url_str, "OPTIONS", "Preflight");
        const opt_route = host.fetch_state.findRoute(url_str, "OPTIONS") orelse {
            try host.devtools.noteNetworkLoadingFailed(host.epoch_s.*, host.timers.now_ms, preflight_req_id, "Preflight", "net::ERR_FAILED", false);
            try host.fetch_state.recordLog(preflight_req_id, url_str, "OPTIONS", "", "", "", creds, true, 0, .cors_blocked);
            return rejectFetchWithError(vm, host, promise, request_id, url_str, method_str, body_str, cookie_hdr, req_content_type, creds, "TypeError", "Failed to fetch: CORS preflight failed", "net::ERR_FAILED", false, .cors_blocked);
        };
        const pf_decision = try storage_v2.policy.validatePreflightResponse(alloc, cors_req, opt_route.corsHeaders());
        const pf_ok = opt_route.status >= 200 and opt_route.status <= 299 and pf_decision.allowed;
        try host.fetch_state.recordLog(preflight_req_id, url_str, "OPTIONS", "", "", "", creds, true, opt_route.status, if (pf_ok) .ok else .cors_blocked);
        if (!pf_ok) {
            try host.devtools.noteNetworkLoadingFailed(host.epoch_s.*, host.timers.now_ms, preflight_req_id, "Preflight", "net::ERR_FAILED", false);
            return rejectFetchWithError(vm, host, promise, request_id, url_str, method_str, body_str, cookie_hdr, req_content_type, creds, "TypeError", "Failed to fetch: CORS preflight rejected", "net::ERR_FAILED", false, .cors_blocked);
        }
        try host.devtools.noteNetworkResponseReceived(host.epoch_s.*, host.timers.now_ms, preflight_req_id, url_str, opt_route.status, opt_route.status_text, "text/plain", &.{}, "Preflight");
        try host.devtools.noteNetworkLoadingFinished(host.epoch_s.*, host.timers.now_ms, preflight_req_id, 0);
    }

    // 6. Lookup actual route
    const route = host.fetch_state.findRoute(url_str, method_str) orelse {
        return rejectFetchWithError(vm, host, promise, request_id, url_str, method_str, body_str, cookie_hdr, req_content_type, creds, "TypeError", "Failed to fetch: network error (no matching route)", "net::ERR_NAME_NOT_RESOLVED", false, .network_error);
    };

    // 7. CORS actual response check
    if (!is_same_origin and mode == .cors) {
        const decision = try storage_v2.policy.validateActualResponse(alloc, cors_req, route.corsHeaders());
        if (!decision.allowed) {
            return rejectFetchWithError(vm, host, promise, request_id, url_str, method_str, body_str, cookie_hdr, req_content_type, creds, "TypeError", "Failed to fetch: blocked by CORS policy", "net::ERR_FAILED", false, .cors_blocked);
        }
    }

    const resp_type: []const u8 = if (is_same_origin)
        "basic"
    else if (mode == .no_cors)
        "opaque"
    else
        "cors";

    const resp_status: u16 = if (mode == .no_cors and !is_same_origin) 0 else route.status;
    const resp_status_text: []const u8 = if (mode == .no_cors and !is_same_origin) "" else route.status_text;
    const resp_body: []const u8 = if (mode == .no_cors and !is_same_origin) "" else route.body;
    const resp_hdrs: []const OwnedHeader = if (mode == .no_cors and !is_same_origin) &.{} else route.headers;
    const mime_type = route.getHeader("content-type") orelse "text/plain";

    const resp_obj = try makeResponseObj(vm, host, url_str, resp_status, resp_status_text, resp_type, resp_body, resp_hdrs);

    // 8. Deferred virtual-clock delivery when delay_ms > 0
    if (route.delay_ms > 0) {
        if (host.fetch_state.in_flight.items.len >= max_in_flight_fetches) {
            return rejectFetchWithError(vm, host, promise, request_id, url_str, method_str, body_str, cookie_hdr, req_content_type, creds, "TypeError", "Failed to fetch: too many concurrent requests", "net::ERR_INSUFFICIENT_RESOURCES", false, .network_error);
        }
        const url_d = try alloc.dupe(u8, url_str);
        errdefer alloc.free(url_d);
        const st_d = try alloc.dupe(u8, resp_status_text);
        errdefer alloc.free(st_d);
        const mt_d = try alloc.dupe(u8, mime_type);
        errdefer alloc.free(mt_d);

        var cks: [][]u8 = &.{};
        if (route.set_cookies.len > 0) {
            cks = try alloc.alloc([]u8, route.set_cookies.len);
            var filled: usize = 0;
            errdefer {
                for (cks[0..filled]) |c| alloc.free(c);
                alloc.free(cks);
            }
            for (route.set_cookies) |c| {
                cks[filled] = try alloc.dupe(u8, c);
                filled += 1;
            }
        }

        const fid = host.fetch_state.next_flight_id;
        host.fetch_state.next_flight_id += 1;

        try host.fetch_state.recordLog(request_id, url_str, method_str, body_str, cookie_hdr, req_content_type, creds, false, resp_status, .ok);
        try host.fetch_state.in_flight.append(alloc, .{
            .id = fid,
            .request_id = request_id,
            .due_ms = host.timers.now_ms +| route.delay_ms,
            .signal_id = signal_id,
            .promise = promise,
            .response_obj = resp_obj,
            .url = url_d,
            .status = resp_status,
            .status_text = st_d,
            .mime_type = mt_d,
            .body_len = resp_body.len,
            .set_cookies = cks,
            .apply_cookies = send_credentials,
            .settled = false,
        });
        return .{ .promise = promise };
    }

    // 9. Immediate delivery: apply Set-Cookie, emit CDP Network events, resolve Promise
    if (send_credentials and route.set_cookies.len > 0) {
        for (route.set_cookies) |sc| {
            _ = try host.profile.cookies.setCookie(url_str, sc, host.epoch_s.*, true);
        }
        try host.refreshCookies();
    }

    const net_hdrs = try alloc.alloc(devtools_mod.NetworkHeader, resp_hdrs.len);
    defer alloc.free(net_hdrs);
    for (resp_hdrs, 0..) |h, i| {
        net_hdrs[i] = .{ .name = h.name, .value = h.value };
    }

    try host.devtools.noteNetworkResponseReceived(
        host.epoch_s.*,
        host.timers.now_ms,
        request_id,
        url_str,
        resp_status,
        resp_status_text,
        mime_type,
        net_hdrs,
        "Fetch",
    );
    try host.devtools.noteNetworkLoadingFinished(host.epoch_s.*, host.timers.now_ms, request_id, resp_body.len);
    try host.fetch_state.recordLog(request_id, url_str, method_str, body_str, cookie_hdr, req_content_type, creds, false, resp_status, .ok);

    try vm.resolvePromise(promise, .{ .object = resp_obj });
    return .{ .promise = promise };
}

/// Processes all due AbortSignal.timeout expirations and in-flight fetch completions at `due_ms`.
/// Returns the number of async events fired.
pub fn processAsyncAt(host: *FetchHost, due_ms: u64) !usize {
    const vm = &host.js.inner;
    var fired: usize = 0;

    // 1. Fire any AbortSignal.timeout(ms) due at or before due_ms first,
    // so a timeout racing a fetch at the same timestamp deterministically aborts it.
    for (host.fetch_state.signals.items) |*sig| {
        if (!sig.active or sig.aborted) continue;
        if (sig.timeout_due_ms) |tdue| {
            if (tdue <= due_ms) {
                const reason = try makeDomException(vm, "TimeoutError", "signal timed out");
                try triggerAbortSignal(host, sig.id, reason);
                fired += 1;
            }
        }
    }

    // 2. Resolve any non-aborted in-flight fetches due at or before due_ms.
    for (host.fetch_state.in_flight.items) |*flight| {
        if (flight.settled or flight.due_ms > due_ms) continue;
        flight.settled = true;

        if (flight.apply_cookies and flight.set_cookies.len > 0) {
            for (flight.set_cookies) |sc| {
                _ = try host.profile.cookies.setCookie(flight.url, sc, host.epoch_s.*, true);
            }
            try host.refreshCookies();
        }

        try host.devtools.noteNetworkResponseReceived(
            host.epoch_s.*,
            due_ms,
            flight.request_id,
            flight.url,
            flight.status,
            flight.status_text,
            flight.mime_type,
            &.{},
            "Fetch",
        );
        try host.devtools.noteNetworkLoadingFinished(host.epoch_s.*, due_ms, flight.request_id, flight.body_len);
        try vm.resolvePromise(flight.promise, .{ .object = flight.response_obj });
        fired += 1;
    }

    return fired;
}
