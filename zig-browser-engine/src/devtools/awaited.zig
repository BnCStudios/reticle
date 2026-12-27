//! Answers that wait for a promise. They come through `popDevToolsEvent` once it is settled.

const std = @import("std");
const js_mod = @import("js");
const devtools_mod = @import("devtools");
const BrowserEngine = @import("../engine.zig").BrowserEngine;
const mirror = @import("mirror.zig");
const Request = @import("request.zig").Request;
const runtime = @import("runtime.zig");

const json_rpc = devtools_mod.json_rpc;

const max_awaited = 4096;

pub const Awaited = struct {
    id: ?i64,
    promise: *js_mod.value.JsPromise,
    mode: mirror.Mode,
};

pub const List = std.ArrayList(Awaited);

pub fn add(engine: *BrowserEngine, waiting: Awaited) !void {
    const devtools = &engine.state.devtools;
    if (devtools.awaited.items.len >= max_awaited) return error.TooManyAwaited;
    try devtools.awaited.append(devtools.allocator, waiting);
}

pub fn countSettled(engine: *const BrowserEngine) usize {
    var count: usize = 0;
    for (engine.state.devtools.awaited.items) |waiting| count += @intFromBool(waiting.promise.state != .pending);
    return count;
}

/// Gives the answers that are due. Must only be called when no script is running.
pub fn settle(engine: *BrowserEngine) !void {
    const devtools = &engine.state.devtools;
    if (engine.state.js.inner.isRunning()) return;
    var i: usize = 0;
    while (i < devtools.awaited.items.len) {
        const waiting = devtools.awaited.items[i];
        if (waiting.promise.state == .pending) {
            i += 1;
            continue;
        }
        const it: Request = .{ .engine = engine, .allocator = devtools.allocator, .id = waiting.id, .params = null };
        const text = try runtime.report(it, runtime.outcomeOf(waiting.promise).?, waiting.mode);
        errdefer devtools.allocator.free(text);
        try devtools.events.pushAnswer(text);
        _ = devtools.awaited.orderedRemove(i);
    }
}

/// The document goes, and with it every promise.
pub fn abandon(engine: *BrowserEngine) !void {
    try settle(engine);
    const devtools = &engine.state.devtools;
    while (devtools.awaited.items.len > 0) {
        const text = try json_rpc.formatError(devtools.allocator, devtools.awaited.items[0].id, json_rpc.ErrorCode.server_error, "Inspected target navigated or closed");
        errdefer devtools.allocator.free(text);
        try devtools.events.pushAnswer(text);
        _ = devtools.awaited.orderedRemove(0);
    }
}
