//! `Runtime.ExceptionDetails`: what a script of a client ended with instead of a value.

const std = @import("std");
const js_mod = @import("js");
const devtools_mod = @import("devtools");
const BrowserEngine = @import("../engine.zig").BrowserEngine;
const Bridge = @import("../bridge.zig").Bridge;
const contexts = @import("contexts.zig");
const mirror = @import("mirror.zig");

const Writer = devtools_mod.json_rpc.JsonWriter;

pub const Failure = union(enum) {
    thrown: js_mod.Value,
    rejected: js_mod.Value,
    /// The engine stopped the script, so there is no value.
    stopped: anyerror,

    /// To be called before any other script runs. Running out of memory is no failure of the script.
    pub fn of(vm: *js_mod.vm.Vm, err: anyerror) !Failure {
        if (err == error.OutOfMemory) return error.OutOfMemory;
        // Script has no value for what it could not be read from.
        const thrown = if (err == error.InvalidSyntax or err == error.CompileError) vm.throwJsError("SyntaxError", "Invalid or unexpected code") else err;
        if (thrown == error.OutOfMemory) return error.OutOfMemory;
        if (thrown != error.JsException) return .{ .stopped = thrown };
        defer vm.thrown = null;
        return .{ .thrown = vm.thrown orelse .undefined };
    }
};

/// The two members of a result that failed.
pub fn write(engine: *BrowserEngine, w: *Writer, failure: Failure) !void {
    try w.raw("\"result\":");
    try writeValue(engine, w, failure);
    try w.raw(",\"exceptionDetails\":");
    try writeDetails(engine, w, failure, null);
}

pub const Where = struct { bridge: *Bridge, file: []const u8 };

/// `where` is for what no client asked for: it hears where that happened.
pub fn writeDetails(engine: *BrowserEngine, w: *Writer, failure: Failure, where: ?Where) !void {
    const devtools = engine.state.devtools;
    devtools.exception_count += 1;
    try w.buf.print(w.allocator, "{{\"exceptionId\":{d},\"text\":\"{s}\",\"lineNumber\":0,\"columnNumber\":0,", .{
        devtools.exception_count,
        if (failure == .rejected) "Uncaught (in promise)" else "Uncaught",
    });
    if (where) |known| {
        try w.buf.print(w.allocator, "\"executionContextId\":{d},\"url\":", .{contexts.numberOf(known.bridge)});
        try w.string(known.file);
        try w.byte(',');
    }
    try w.raw("\"exception\":");
    try writeValue(engine, w, failure);
    try w.byte('}');
}

fn writeValue(engine: *BrowserEngine, w: *Writer, failure: Failure) !void {
    switch (failure) {
        .thrown, .rejected => |val| try mirror.write(engine, w, val, .handle),
        .stopped => |err| try w.buf.print(w.allocator, "{{\"type\":\"object\",\"subtype\":\"error\",\"className\":\"Error\",\"description\":\"Error: {s}\"}}", .{@errorName(err)}),
    }
}
