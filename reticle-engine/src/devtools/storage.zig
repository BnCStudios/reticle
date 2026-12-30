const std = @import("std");
const storage_mod = @import("storage");
const devtools_mod = @import("devtools");

const storageOf = @import("../engine/profile.zig").storageOf;
const json_rpc = devtools_mod.json_rpc;

fn cookieMatchesParsedUrl(
    c: *const storage_mod.cookie.Cookie,
    parsed_url: *const storage_mod.ParsedUrl,
    now_epoch_s: i64,
    include_http_only: bool,
) bool {
    if (c.isExpired(now_epoch_s)) return false;
    if (!include_http_only and c.http_only) return false;
    if (c.secure and !parsed_url.isSecureScheme()) return false;
    if (parsed_url.host.len == 0) return false;
    if (c.host_only) {
        if (!std.mem.eql(u8, parsed_url.host, c.domain)) return false;
    } else {
        if (!storage_mod.cookie.domainMatches(parsed_url.host, c.domain)) return false;
    }
    return storage_mod.cookie.pathMatches(parsed_url.path, c.path);
}

fn cookieMatchesOrigin(
    c: *const storage_mod.cookie.Cookie,
    origin: *const storage_mod.Origin,
    now_epoch_s: i64,
) bool {
    if (c.isExpired(now_epoch_s)) return false;
    if (origin.is_opaque or origin.host.len == 0) return false;
    const is_secure = std.ascii.eqlIgnoreCase(origin.scheme, "https") or std.ascii.eqlIgnoreCase(origin.scheme, "wss");
    if (c.secure and !is_secure) return false;
    if (c.host_only) {
        return std.mem.eql(u8, origin.host, c.domain);
    }
    return storage_mod.cookie.domainMatches(origin.host, c.domain);
}

fn writeCookieJson(w: *json_rpc.JsonWriter, c: *const storage_mod.cookie.Cookie) !void {
    try w.raw("{\"name\":");
    try w.string(c.name);
    try w.raw(",\"value\":");
    try w.string(c.value);
    try w.raw(",\"domain\":");
    // Chrome's sign for a cookie that other hosts get too.
    if (c.host_only) try w.string(c.domain) else {
        const shown = try std.mem.concat(w.allocator, u8, &.{ ".", c.domain });
        defer w.allocator.free(shown);
        try w.string(shown);
    }
    try w.raw(",\"path\":");
    try w.string(c.path);
    try w.raw(",\"secure\":");
    try w.boolean(c.secure);
    try w.raw(",\"httpOnly\":");
    try w.boolean(c.http_only);
    try w.raw(",\"sameSite\":");
    try w.string(switch (c.same_site) {
        .strict => "Strict",
        .lax => "Lax",
        .none => "None",
    });
    try w.raw(",\"session\":");
    try w.boolean(c.expires_epoch_s == null);
    try w.raw(",\"expires\":");
    try w.int(c.expires_epoch_s orelse -1);
    try w.byte('}');
}

pub fn handleStorageGetCookies(
    engine: anytype,
    allocator: std.mem.Allocator,
    req_id: ?i64,
    params: ?std.json.ObjectMap,
) ![]u8 {
    const st = engine.state;
    const include_http_only = json_rpc.getBoolParam(params, "includeHttpOnly") orelse true;

    var w = json_rpc.JsonWriter.init(allocator);
    defer w.deinit();
    try w.raw("{\"cookies\":[");
    var first = true;
    for (st.cookies.cookies.items) |*c| {
        if (c.isExpired(st.epoch_s)) continue;
        if (!include_http_only and c.http_only) continue;
        if (!first) try w.byte(',');
        first = false;
        try writeCookieJson(&w, c);
    }
    try w.raw("]}");
    return json_rpc.formatResponse(allocator, req_id, w.buf.items);
}

pub fn handleNetworkGetCookies(
    engine: anytype,
    allocator: std.mem.Allocator,
    req_id: ?i64,
    params: ?std.json.ObjectMap,
) ![]u8 {
    const st = engine.state;
    const include_http_only = json_rpc.getBoolParam(params, "includeHttpOnly") orelse true;

    var parsed_urls: std.ArrayList(storage_mod.ParsedUrl) = .empty;
    defer {
        for (parsed_urls.items) |*pu| pu.deinit(allocator);
        parsed_urls.deinit(allocator);
    }

    if (params) |p| {
        if (p.get("urls")) |urls_val| {
            const arr = switch (urls_val) {
                .array => |a| a,
                else => return json_rpc.formatError(allocator, req_id, json_rpc.ErrorCode.invalid_params, "urls must be an array of strings"),
            };
            for (arr.items) |item| {
                const u_str = switch (item) {
                    .string => |s| s,
                    else => return json_rpc.formatError(allocator, req_id, json_rpc.ErrorCode.invalid_params, "urls entries must be strings"),
                };
                var pu = storage_mod.ParsedUrl.parse(allocator, u_str) catch |err| switch (err) {
                    error.OutOfMemory => return error.OutOfMemory,
                    else => return json_rpc.formatError(allocator, req_id, json_rpc.ErrorCode.invalid_params, "Invalid URL in urls"),
                };
                errdefer pu.deinit(allocator);
                try parsed_urls.append(allocator, pu);
            }
        } else if (p.get("url")) |url_val| {
            const u_str = switch (url_val) {
                .string => |s| s,
                else => return json_rpc.formatError(allocator, req_id, json_rpc.ErrorCode.invalid_params, "url must be a string"),
            };
            var pu = storage_mod.ParsedUrl.parse(allocator, u_str) catch |err| switch (err) {
                error.OutOfMemory => return error.OutOfMemory,
                else => return json_rpc.formatError(allocator, req_id, json_rpc.ErrorCode.invalid_params, "Invalid URL"),
            };
            errdefer pu.deinit(allocator);
            try parsed_urls.append(allocator, pu);
        } else {
            if (storage_mod.ParsedUrl.parse(allocator, st.current_url)) |pu_ok| {
                var pu = pu_ok;
                errdefer pu.deinit(allocator);
                try parsed_urls.append(allocator, pu);
            } else |err| switch (err) {
                error.OutOfMemory => return error.OutOfMemory,
                else => {},
            }
        }
    } else {
        if (storage_mod.ParsedUrl.parse(allocator, st.current_url)) |pu_ok| {
            var pu = pu_ok;
            errdefer pu.deinit(allocator);
            try parsed_urls.append(allocator, pu);
        } else |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            else => {},
        }
    }

    var w = json_rpc.JsonWriter.init(allocator);
    defer w.deinit();
    try w.raw("{\"cookies\":[");
    var first = true;
    for (st.cookies.cookies.items) |*c| {
        var matched = false;
        for (parsed_urls.items) |*pu| {
            if (cookieMatchesParsedUrl(c, pu, st.epoch_s, include_http_only)) {
                matched = true;
                break;
            }
        }
        if (!matched) continue;
        if (!first) try w.byte(',');
        first = false;
        try writeCookieJson(&w, c);
    }
    try w.raw("]}");
    return json_rpc.formatResponse(allocator, req_id, w.buf.items);
}

fn parseTargetOrigin(
    allocator: std.mem.Allocator,
    params: ?std.json.ObjectMap,
    fallback: *const storage_mod.Origin,
    owned_out: *?storage_mod.Origin,
) error{ OutOfMemory, InvalidOrigin }!*const storage_mod.Origin {
    if (params) |p| {
        if (p.get("origin")) |ov| {
            const origin_str = switch (ov) {
                .string => |s| s,
                else => return error.InvalidOrigin,
            };
            const parsed_origin = storage_mod.Origin.fromUrl(allocator, origin_str) catch |err| switch (err) {
                error.OutOfMemory => return error.OutOfMemory,
                else => return error.InvalidOrigin,
            };
            owned_out.* = parsed_origin;
            if (owned_out.*.?.is_opaque) {
                return error.InvalidOrigin;
            }
            return &owned_out.*.?;
        }
    }
    return fallback;
}

pub fn handleStorageUsage(
    engine: anytype,
    allocator: std.mem.Allocator,
    req_id: ?i64,
    params: ?std.json.ObjectMap,
) ![]u8 {
    const st = engine.state;
    var target_origin_owned: ?storage_mod.Origin = null;
    defer if (target_origin_owned) |*o| o.deinit(allocator);

    const target_origin = parseTargetOrigin(allocator, params, &st.current_origin, &target_origin_owned) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.InvalidOrigin => return json_rpc.formatError(allocator, req_id, json_rpc.ErrorCode.invalid_params, "Invalid origin"),
    };

    const origin_str = try target_origin.serialize(allocator);
    defer allocator.free(origin_str);

    const local_bytes = storageOf(st, .local).usedBytes(.local, target_origin) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => 0,
    };
    const session_bytes = storageOf(st, .session).usedBytes(.session, target_origin) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => 0,
    };
    const local_len = storageOf(st, .local).length(.local, target_origin) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => 0,
    };
    const session_len = storageOf(st, .session).length(.session, target_origin) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => 0,
    };

    var cookie_count: usize = 0;
    for (st.cookies.cookies.items) |*c| {
        if (cookieMatchesOrigin(c, target_origin, st.epoch_s)) {
            cookie_count += 1;
        }
    }

    var w = json_rpc.JsonWriter.init(allocator);
    defer w.deinit();
    try w.raw("{\"origin\":");
    try w.string(origin_str);
    try w.raw(",\"localStorageBytes\":");
    try w.int(local_bytes);
    try w.raw(",\"localStorageLength\":");
    try w.int(local_len);
    try w.raw(",\"sessionStorageBytes\":");
    try w.int(session_bytes);
    try w.raw(",\"sessionStorageLength\":");
    try w.int(session_len);
    try w.raw(",\"cookieCount\":");
    try w.int(cookie_count);
    try w.byte('}');
    return json_rpc.formatResponse(allocator, req_id, w.buf.items);
}

pub fn handleStorageClearDataForOrigin(
    engine: anytype,
    allocator: std.mem.Allocator,
    req_id: ?i64,
    params: ?std.json.ObjectMap,
) ![]u8 {
    const st = engine.state;
    var target_origin_owned: ?storage_mod.Origin = null;
    defer if (target_origin_owned) |*o| o.deinit(allocator);

    const target_origin = parseTargetOrigin(allocator, params, &st.current_origin, &target_origin_owned) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.InvalidOrigin => return json_rpc.formatError(allocator, req_id, json_rpc.ErrorCode.invalid_params, "Invalid origin"),
    };

    var clear_local = false;
    var clear_session = false;
    var clear_cookies = false;

    if (params != null and params.?.get("storageTypes") != null) {
        const st_val = params.?.get("storageTypes").?;
        const types_str = switch (st_val) {
            .string => |s| s,
            else => return json_rpc.formatError(allocator, req_id, json_rpc.ErrorCode.invalid_params, "storageTypes must be a string"),
        };
        var any_tok = false;
        var it = std.mem.splitScalar(u8, types_str, ',');
        while (it.next()) |raw_tok| {
            const tok = std.mem.trim(u8, raw_tok, " \t\r\n");
            if (tok.len == 0) continue;
            any_tok = true;
            if (std.mem.eql(u8, tok, "all")) {
                clear_local = true;
                clear_session = true;
                clear_cookies = true;
            } else if (std.mem.eql(u8, tok, "local_storage")) {
                clear_local = true;
            } else if (std.mem.eql(u8, tok, "session_storage")) {
                clear_session = true;
            } else if (std.mem.eql(u8, tok, "cookies")) {
                clear_cookies = true;
            } else if (std.mem.eql(u8, tok, "appcache") or
                std.mem.eql(u8, tok, "file_systems") or
                std.mem.eql(u8, tok, "indexeddb") or
                std.mem.eql(u8, tok, "shader_cache") or
                std.mem.eql(u8, tok, "websql") or
                std.mem.eql(u8, tok, "service_workers") or
                std.mem.eql(u8, tok, "cache_storage") or
                std.mem.eql(u8, tok, "interest_groups") or
                std.mem.eql(u8, tok, "shared_storage") or
                std.mem.eql(u8, tok, "storage_buckets") or
                std.mem.eql(u8, tok, "other"))
            {
                // Valid CDP storage type not persisted in this engine; no-op.
            } else {
                return json_rpc.formatError(allocator, req_id, json_rpc.ErrorCode.invalid_params, "Unknown storageTypes entry");
            }
        }
        if (!any_tok) {
            return json_rpc.formatError(allocator, req_id, json_rpc.ErrorCode.invalid_params, "Empty storageTypes");
        }
    } else {
        // Default when storageTypes is omitted: clear local and session storage.
        clear_local = true;
        clear_session = true;
    }

    if (clear_local) {
        storageOf(st, .local).clear(.local, target_origin) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            else => {},
        };
    }
    if (clear_session) {
        storageOf(st, .session).clear(.session, target_origin) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            else => {},
        };
    }
    if (clear_cookies) {
        var idx: usize = 0;
        while (idx < st.cookies.cookies.items.len) {
            const c = &st.cookies.cookies.items[idx];
            if (cookieMatchesOrigin(c, target_origin, st.epoch_s)) {
                c.deinit(st.cookies.allocator);
                _ = st.cookies.cookies.orderedRemove(idx);
            } else {
                idx += 1;
            }
        }
    }
    return json_rpc.formatResponse(allocator, req_id, "{}");
}
