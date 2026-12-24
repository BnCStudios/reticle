const std = @import("std");
const js_mod = @import("js");
const json_rpc = @import("json_rpc.zig");
const session = @import("session.zig");

const DevToolsSession = session.DevToolsSession;

pub fn handleRuntimeEvaluate(self: *DevToolsSession, req_id: ?i64, params: ?std.json.ObjectMap) ![]u8 {
    const expr = json_rpc.getStringParam(params, "expression") orelse {
        return json_rpc.formatError(self.allocator, req_id, json_rpc.ErrorCode.invalid_params, "Missing expression");
    };

    self.js.resetInstructionCount();
    var eval_res: anyerror!js_mod.Value = self.js.eval(expr);
    self.js.drainMicrotasks() catch |err| {
        if (eval_res) |_| eval_res = err else |_| {}
    };

    // Emit any newly appended console output as Console.messageAdded events.
    const full_console = self.js.consoleOutput();
    if (full_console.len > self.console_cursor) {
        const delta = std.mem.trimEnd(u8, full_console[self.console_cursor..], "\r\n");
        self.console_cursor = full_console.len;
        if (delta.len > 0 and (self.console_enabled or self.runtime_enabled)) {
            var cw = json_rpc.JsonWriter.init(self.allocator);
            defer cw.deinit();
            try cw.raw("{\"message\":{\"source\":\"console-api\",\"level\":\"log\",\"text\":");
            try cw.string(delta);
            try cw.raw("}}");
            try self.events.push("Console.messageAdded", cw.buf.items);
        }
    }

    var w = json_rpc.JsonWriter.init(self.allocator);
    defer w.deinit();

    if (eval_res) |val| {
        try w.raw("{\"result\":");
        try writeRemoteObject(self.allocator, &w, val);
        try w.byte('}');
    } else |err| {
        if (err == error.OutOfMemory) return error.OutOfMemory;
        const exception = if (err == error.JsException) self.js.lastException() else null;
        const err_text: []u8 = if (exception) |exc|
            try exc.formatAlloc(self.allocator)
        else
            try self.allocator.dupe(u8, @errorName(err));
        defer self.allocator.free(err_text);

        try w.raw("{\"result\":{\"type\":\"object\",\"subtype\":\"error\",\"description\":");
        try w.string(err_text);
        try w.raw("},\"exceptionDetails\":{\"exceptionId\":1,\"text\":");
        try w.string(err_text);
        try w.raw(",\"lineNumber\":0,\"columnNumber\":0}}");
    }
    return json_rpc.formatResponse(self.allocator, req_id, w.buf.items);
}

fn writeRemoteObject(allocator: std.mem.Allocator, w: *json_rpc.JsonWriter, val: js_mod.Value) !void {
    switch (val) {
        .undefined => try w.raw("{\"type\":\"undefined\"}"),
        .null_val => try w.raw("{\"type\":\"object\",\"subtype\":\"null\",\"value\":null}"),
        .bool_val => |b| {
            try w.raw("{\"type\":\"boolean\",\"value\":");
            try w.boolean(b);
            try w.byte('}');
        },
        .number => |num| {
            try w.raw("{\"type\":\"number\"");
            if (std.math.isNan(num)) {
                try w.raw(",\"unserializableValue\":\"NaN\",\"description\":\"NaN\"");
            } else if (std.math.isPositiveInf(num)) {
                try w.raw(",\"unserializableValue\":\"Infinity\",\"description\":\"Infinity\"");
            } else if (std.math.isNegativeInf(num)) {
                try w.raw(",\"unserializableValue\":\"-Infinity\",\"description\":\"-Infinity\"");
            } else {
                try w.raw(",\"value\":");
                try w.float(num);
                const desc = try js_mod.value.formatNumberAlloc(allocator, num);
                defer allocator.free(desc);
                try w.raw(",\"description\":");
                try w.string(desc);
            }
            try w.byte('}');
        },
        .string => |s| {
            try w.raw("{\"type\":\"string\",\"value\":");
            try w.string(s.bytes);
            try w.byte('}');
        },
        .array => {
            const desc = try val.formatAlloc(allocator);
            defer allocator.free(desc);
            try w.raw("{\"type\":\"object\",\"subtype\":\"array\",\"description\":");
            try w.string(desc);
            try w.byte('}');
        },
        .function, .native_fn => try w.raw("{\"type\":\"function\",\"description\":\"[Function]\"}"),
        .err => {
            const desc = try val.formatAlloc(allocator);
            defer allocator.free(desc);
            try w.raw("{\"type\":\"object\",\"subtype\":\"error\",\"description\":");
            try w.string(desc);
            try w.byte('}');
        },
        else => {
            const desc = try val.formatAlloc(allocator);
            defer allocator.free(desc);
            try w.raw("{\"type\":\"object\",\"description\":");
            try w.string(desc);
            try w.byte('}');
        },
    }
}
