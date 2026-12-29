const std = @import("std");
const storage_mod = @import("storage");
const js_mod = @import("js");
const devtools_mod = @import("../devtools.zig");
const guard = @import("../guard.zig");
const security_mod = @import("../security.zig");
const abort_mod = @import("abort.zig");
const body_mod = @import("body.zig");
const headers_mod = @import("headers.zig");
const host_mod = @import("host.zig");
const hosted_mod = @import("hosted.zig");
const request_mod = @import("request.zig");
const response_mod = @import("response.zig");
const state_mod = @import("state.zig");

const Value = js_mod.Value;
const Vm = js_mod.vm.Vm;
const JsPromise = js_mod.value.JsPromise;
const CredentialsMode = state_mod.CredentialsMode;
const FetchHost = host_mod.FetchHost;
const FetchMode = state_mod.FetchMode;
const FetchOutcome = state_mod.FetchOutcome;
const OwnedHeader = state_mod.OwnedHeader;
const hostFromCtx = host_mod.hostFromCtx;
const makeDomException = abort_mod.makeDomException;
const makeRequestObj = request_mod.makeRequestObj;
const makeResponseObj = response_mod.makeResponseObj;
const triggerAbortSignal = abort_mod.triggerAbortSignal;
const vmFromOpaque = host_mod.vmFromOpaque;

pub const max_in_flight_fetches: usize = 64;

pub fn install(host: *FetchHost) !void {
    const vm = &host.js.inner;
    try vm.defineHostFn("fetch", host, guard.guarded(FetchHost, jsFetch));
}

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

    const req_obj = makeRequestObj(vm, host, args, "Failed to execute 'fetch' on 'Window'") catch |err| {
        if (err != error.JsException) return err;
        const reason = vm.thrown orelse .undefined;
        vm.thrown = null;
        try vm.settlePromise(promise, false, reason);
        return .{ .promise = promise };
    };
    const url_str = (req_obj.getOwn("url").?.string).bytes;
    const method_str = (req_obj.getOwn("method").?.string).bytes;
    const body_str = try body_mod.bodyBytes(vm, body_mod.of(.{ .object = req_obj }, .request).?);
    const creds = CredentialsMode.parse((req_obj.getOwn("credentials").?.string).bytes);
    const mode = FetchMode.parse((req_obj.getOwn("mode").?.string).bytes);
    const signal_val = req_obj.getOwn("signal") orelse .undefined;
    const signal = abort_mod.signalOf(signal_val);

    // Extract request headers for CORS & logging.
    var req_hdr_pairs: std.ArrayList(storage_mod.policy.HeaderPair) = .empty;
    defer req_hdr_pairs.deinit(alloc);
    var req_content_type: []const u8 = "";
    if (headers_mod.mapOf(req_obj.getOwn("headers") orelse .undefined)) |map| {
        for (map.props.items) |p| {
            if (p.val != .string) continue;
            try req_hdr_pairs.append(alloc, .{ .name = p.key, .value = p.val.string.bytes });
            if (std.ascii.eqlIgnoreCase(p.key, "content-type")) req_content_type = p.val.string.bytes;
        }
    }

    const request_id = host.devtools.nextRequestId();

    // 1. Pre-aborted AbortSignal check
    if (signal) |sig| {
        if (sig.aborted) {
            try host.devtools.noteSent(host.epoch_s.*, host.timers.now_ms, .{ .id = request_id, .place = host.place.*, .document_url = host.current_url.*, .url = url_str, .method = method_str, .kind = "Fetch" });
            try host.devtools.noteNetworkLoadingFailed(host.epoch_s.*, host.timers.now_ms, request_id, "Fetch", "net::ERR_ABORTED", true);
            try host.fetch_state.recordLog(request_id, url_str, method_str, body_str, "", req_content_type, creds, false, 0, .aborted);
            const reason = if (sig.reason != .undefined) sig.reason else try makeDomException(vm, "AbortError", "The operation was aborted");
            try vm.settlePromise(promise, false, reason);
            return .{ .promise = promise };
        }
    }

    const shown = try alloc.alloc(devtools_mod.NetworkHeader, req_hdr_pairs.items.len);
    defer alloc.free(shown);
    for (req_hdr_pairs.items, shown) |from, *to| to.* = .{ .name = from.name, .value = from.value };
    try host.devtools.noteSent(host.epoch_s.*, host.timers.now_ms, .{ .id = request_id, .place = host.place.*, .document_url = host.current_url.*, .url = url_str, .method = method_str, .kind = "Fetch", .headers = shown, .body = body_str });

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
    var target_origin = storage_mod.Origin.fromUrl(alloc, url_str) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => return rejectFetchWithError(vm, host, promise, request_id, url_str, method_str, body_str, "", req_content_type, creds, "TypeError", "Failed to fetch: invalid target origin", "net::ERR_INVALID_URL", false, .network_error),
    };
    defer target_origin.deinit(alloc);

    if (security_mod.isMixed(host.current_origin, &target_origin)) {
        return rejectFetchWithError(vm, host, promise, request_id, url_str, method_str, body_str, "", req_content_type, creds, "TypeError", "Failed to fetch", "net::ERR_BLOCKED_BY_CLIENT", false, .network_error);
    }
    const is_same_origin = host.current_origin.isSameOrigin(&target_origin);
    if (mode == .same_origin and !is_same_origin) {
        return rejectFetchWithError(vm, host, promise, request_id, url_str, method_str, body_str, "", req_content_type, creds, "TypeError", "Failed to fetch: cross-origin request forbidden in same-origin mode", "net::ERR_FAILED", false, .cors_blocked);
    }

    if (host.fetcher.* != null and host.fetch_state.findRoute(url_str, method_str) == null) {
        try hosted_mod.begin(host, .{
            .request_id = request_id,
            .waiter = .{ .promise = promise },
            .signal = if (signal != null) signal_val.object else null,
            .url = url_str,
            .method = method_str,
            .headers = req_hdr_pairs.items,
            .body = body_str,
            .mode = mode,
            .credentials = creds,
            .redirect = hosted_mod.RedirectMode.parse(req_obj.getOwn("redirect").?.string.bytes).?,
        });
        return .{ .promise = promise };
    }

    const send_credentials = switch (creds) {
        .omit => false,
        .same_origin => is_same_origin,
        .include => true,
    };

    const cookie_hdr = if (send_credentials)
        try host.cookies.cookieHeaderAlloc(alloc, url_str, host.epoch_s.*, .{
            .is_http_api = true,
            .is_same_site = is_same_origin and !host.is_cross_site.*,
        })
    else
        try alloc.dupe(u8, "");
    defer alloc.free(cookie_hdr);

    // 5. CORS preflight check when cross-origin and mode == .cors
    const cors_req = storage_mod.policy.CorsRequest{
        .request_origin = host.current_origin,
        .target_origin = &target_origin,
        .method = method_str,
        .credentials = send_credentials,
        .headers = req_hdr_pairs.items,
    };

    if (!is_same_origin and mode == .cors and storage_mod.policy.needsPreflight(cors_req)) {
        const preflight_req_id = host.devtools.nextRequestId();
        try host.devtools.noteSent(host.epoch_s.*, host.timers.now_ms, .{ .id = preflight_req_id, .place = host.place.*, .document_url = host.current_url.*, .url = url_str, .method = "OPTIONS", .kind = "Preflight" });
        const opt_route = host.fetch_state.findRoute(url_str, "OPTIONS") orelse {
            try host.devtools.noteNetworkLoadingFailed(host.epoch_s.*, host.timers.now_ms, preflight_req_id, "Preflight", "net::ERR_FAILED", false);
            try host.fetch_state.recordLog(preflight_req_id, url_str, "OPTIONS", "", "", "", creds, true, 0, .cors_blocked);
            return rejectFetchWithError(vm, host, promise, request_id, url_str, method_str, body_str, cookie_hdr, req_content_type, creds, "TypeError", "Failed to fetch: CORS preflight failed", "net::ERR_FAILED", false, .cors_blocked);
        };
        const pf_decision = try storage_mod.policy.validatePreflightResponse(alloc, cors_req, opt_route.corsHeaders());
        const pf_ok = opt_route.status >= 200 and opt_route.status <= 299 and pf_decision.allowed;
        try host.fetch_state.recordLog(preflight_req_id, url_str, "OPTIONS", "", "", "", creds, true, opt_route.status, if (pf_ok) .ok else .cors_blocked);
        if (!pf_ok) {
            try host.devtools.noteNetworkLoadingFailed(host.epoch_s.*, host.timers.now_ms, preflight_req_id, "Preflight", "net::ERR_FAILED", false);
            return rejectFetchWithError(vm, host, promise, request_id, url_str, method_str, body_str, cookie_hdr, req_content_type, creds, "TypeError", "Failed to fetch: CORS preflight rejected", "net::ERR_FAILED", false, .cors_blocked);
        }
        try host.devtools.noteNetworkResponseReceived(host.epoch_s.*, host.timers.now_ms, preflight_req_id, url_str, opt_route.status, opt_route.status_text, "text/plain", &.{}, "Preflight", host.place.*);
        try host.devtools.noteNetworkLoadingFinished(host.epoch_s.*, host.timers.now_ms, preflight_req_id, 0);
    }

    // 6. Lookup actual route
    const route = host.fetch_state.findRoute(url_str, method_str) orelse {
        return rejectFetchWithError(vm, host, promise, request_id, url_str, method_str, body_str, cookie_hdr, req_content_type, creds, "TypeError", "Failed to fetch: network error (no matching route)", "net::ERR_NAME_NOT_RESOLVED", false, .network_error);
    };

    // 7. CORS actual response check
    if (!is_same_origin and mode == .cors) {
        const decision = try storage_mod.policy.validateActualResponse(alloc, cors_req, route.corsHeaders());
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

    const resp_obj = try makeResponseObj(vm, host, url_str, resp_status, resp_status_text, resp_type, try body_mod.makeBody(vm, resp_body), resp_hdrs);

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
            .due_ms = host.timers.nowMs() +| route.delay_ms,
            .signal = if (signal != null) signal_val.object else null,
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
            _ = try host.cookies.setCookieFrom(url_str, sc, host.epoch_s.*, .{ .is_http_api = true, .is_same_site = !host.is_cross_site.* });
        }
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
        host.place.*,
    );
    try host.devtools.noteNetworkLoadingFinished(host.epoch_s.*, host.timers.now_ms, request_id, resp_body.len);
    try host.fetch_state.recordLog(request_id, url_str, method_str, body_str, cookie_hdr, req_content_type, creds, false, resp_status, .ok);

    try vm.resolvePromise(promise, .{ .object = resp_obj });
    return .{ .promise = promise };
}

/// Fires one `AbortSignal.timeout` or ends one fetch that is due by `due_ms`. A task of its own each,
/// as script runs for it.
pub fn processNext(host: *FetchHost, due_ms: u64) !void {
    const vm = &host.js.inner;
    // Signals first, so that a timeout always wins against a fetch that is due at the same time.
    for (host.fetch_state.signal_timeouts.items, 0..) |timeout, i| {
        if (timeout.due_ms > due_ms) continue;
        // Whatever fails now does not come back.
        _ = host.fetch_state.signal_timeouts.orderedRemove(i);
        return triggerAbortSignal(host, timeout.signal, try makeDomException(vm, "TimeoutError", "signal timed out"));
    }
    if (try hosted_mod.processNext(host, due_ms)) return;
    for (host.fetch_state.in_flight.items) |*flight| {
        if (flight.settled or flight.due_ms > due_ms) continue;
        flight.settled = true;
        if (flight.apply_cookies) for (flight.set_cookies) |line| {
            _ = try host.cookies.setCookieFrom(flight.url, line, host.epoch_s.*, .{ .is_http_api = true, .is_same_site = !host.is_cross_site.* });
        };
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
            host.place.*,
        );
        try host.devtools.noteNetworkLoadingFinished(host.epoch_s.*, due_ms, flight.request_id, flight.body_len);
        // A getter for `then` can start other fetches, which moves the list.
        return vm.resolvePromise(flight.promise, .{ .object = flight.response_obj });
    }
}
