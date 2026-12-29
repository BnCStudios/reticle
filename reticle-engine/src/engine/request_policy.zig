const std = @import("std");
const storage_mod = @import("storage");
const engine_mod = @import("../engine.zig");
const security_mod = @import("../security.zig");

const BrowserEngine = engine_mod.BrowserEngine;

pub fn setSsrfMode(self: *BrowserEngine, mode: security_mod.SsrfMode) void {
    self.state.options.ssrf_mode = mode;
}

pub fn checkUrlAllowed(self: *BrowserEngine, raw_url: []const u8) security_mod.SecurityError!void {
    const st = self.state;
    security_mod.checkUrl(st.allocator, st.options.ssrf_mode, raw_url) catch |err| {
        if (err == error.SsrfBlocked) {
            st.devtools.noteSsrfBlock(st.epoch_s, st.timers.now_ms, raw_url) catch |terr| {
                if (terr == error.OutOfMemory) return error.OutOfMemory;
            };
        }
        return err;
    };
}

pub fn checkCorsActual(
    self: *const BrowserEngine,
    allocator: std.mem.Allocator,
    target_url: []const u8,
    method: []const u8,
    credentials: bool,
    resp: storage_mod.policy.CorsResponseHeaders,
) !storage_mod.policy.CorsDecision {
    var target_origin = try storage_mod.Origin.fromUrl(allocator, target_url);
    defer target_origin.deinit(allocator);
    return storage_mod.policy.validateActualResponse(allocator, .{
        .request_origin = &self.state.current_origin,
        .target_origin = &target_origin,
        .method = method,
        .credentials = credentials,
    }, resp);
}

pub fn checkCorsPreflight(
    self: *const BrowserEngine,
    allocator: std.mem.Allocator,
    target_url: []const u8,
    method: []const u8,
    credentials: bool,
    headers: []const storage_mod.policy.HeaderPair,
    resp: storage_mod.policy.CorsResponseHeaders,
) !storage_mod.policy.CorsDecision {
    var target_origin = try storage_mod.Origin.fromUrl(allocator, target_url);
    defer target_origin.deinit(allocator);
    return storage_mod.policy.validatePreflightResponse(allocator, .{
        .request_origin = &self.state.current_origin,
        .target_origin = &target_origin,
        .method = method,
        .credentials = credentials,
        .headers = headers,
    }, resp);
}
