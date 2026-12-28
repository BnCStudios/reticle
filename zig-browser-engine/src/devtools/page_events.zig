//! What a client hears of the scripts of the page: `Runtime.consoleAPICalled` and
//! `Runtime.exceptionThrown`. A page can cause any number of them, so they are the first to go when the
//! client does not keep up.

const std = @import("std");
const js_mod = @import("js");
const devtools_mod = @import("devtools");
const BrowserEngine = @import("../engine.zig").BrowserEngine;
const Kind = @import("../bridge/console_api.zig").Kind;
const Bridge = @import("../bridge.zig").Bridge;
const contexts = @import("contexts.zig");
const exceptions = @import("exceptions.zig");
const mirror = @import("mirror.zig");

const Writer = devtools_mod.json_rpc.JsonWriter;

pub fn consoleCalled(engine: *BrowserEngine, bridge: *Bridge, kind: Kind, args: []const js_mod.Value) !void {
    const st = engine.state;
    if (!st.devtools.runtime_enabled) return;
    var w = Writer.init(st.allocator);
    defer w.deinit();
    try w.buf.print(w.allocator, "{{\"type\":\"{s}\",\"args\":[", .{@tagName(kind)});
    for (args, 0..) |arg, i| {
        if (i > 0) try w.byte(',');
        // The page is not to blame when the client holds too many values.
        mirror.write(engine, &w, arg, .handle) catch |err| return if (err == error.TooManyRemoteObjects) {} else err;
    }
    try w.buf.print(w.allocator, "],\"executionContextId\":{d},\"timestamp\":{d}}}", .{ contexts.numberOf(bridge), engine.epochMs() });
    try push(engine, "Runtime.consoleAPICalled", &w);
}

/// Without a `file` the script is one in the document, or it is not known.
pub fn exceptionThrown(engine: *BrowserEngine, bridge: *Bridge, failure: exceptions.Failure, file: ?[]const u8) !void {
    const st = engine.state;
    if (!st.devtools.runtime_enabled) return;
    var w = Writer.init(st.allocator);
    defer w.deinit();
    try w.buf.print(w.allocator, "{{\"timestamp\":{d},\"exceptionDetails\":", .{engine.epochMs()});
    exceptions.writeDetails(engine, &w, failure, .{ .bridge = bridge, .file = file orelse st.current_url }) catch |err| return if (err == error.TooManyRemoteObjects) {} else err;
    try w.byte('}');
    try push(engine, "Runtime.exceptionThrown", &w);
}

pub fn push(engine: *BrowserEngine, method: []const u8, w: *Writer) !void {
    const st = engine.state;
    if (w.buf.items.len > st.devtools.max_message_bytes) return;
    // A script that has used up its budget is told of all the same.
    if (st.js.inner.isRunning()) st.js.inner.noteElements(w.buf.items.len / 8);
    try st.devtools.events.pushSpare(method, w.buf.items);
}
