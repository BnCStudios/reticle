//! One message of a client, as the methods get it.

const std = @import("std");
const json_rpc = @import("devtools").json_rpc;
const BrowserEngine = @import("../engine.zig").BrowserEngine;

const Allocator = std.mem.Allocator;

pub const Request = struct {
    engine: *BrowserEngine,
    /// Owns the answer.
    allocator: Allocator,
    id: ?i64,
    params: ?std.json.ObjectMap,

    pub fn done(it: Request) ![]u8 {
        return json_rpc.formatResponse(it.allocator, it.id, "{}");
    }

    /// `result` becomes JSON.
    pub fn answer(it: Request, result: anytype) ![]u8 {
        const text = try std.json.Stringify.valueAlloc(it.allocator, result, .{});
        defer it.allocator.free(text);
        return json_rpc.formatResponse(it.allocator, it.id, text);
    }

    pub fn invalid(it: Request, message: []const u8) ![]u8 {
        return json_rpc.formatError(it.allocator, it.id, json_rpc.ErrorCode.invalid_params, message);
    }

    /// For what is asked for rightly and cannot be done.
    pub fn refuse(it: Request, message: []const u8) ![]u8 {
        return json_rpc.formatError(it.allocator, it.id, json_rpc.ErrorCode.server_error, message);
    }

    pub fn string(it: Request, name: []const u8) ?[]const u8 {
        return json_rpc.getStringParam(it.params, name);
    }

    pub fn int(it: Request, name: []const u8) ?i64 {
        return json_rpc.getIntParam(it.params, name);
    }

    pub fn float(it: Request, name: []const u8) ?f64 {
        return json_rpc.getFloatParam(it.params, name);
    }

    pub fn boolean(it: Request, name: []const u8) ?bool {
        return json_rpc.getBoolParam(it.params, name);
    }
};
