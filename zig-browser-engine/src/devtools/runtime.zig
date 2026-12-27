const std = @import("std");
const js_mod = @import("js");
const devtools_mod = @import("devtools");
const contexts = @import("contexts.zig");
const Request = @import("request.zig").Request;

const json_rpc = devtools_mod.json_rpc;

fn writeJsValueAsJson(w: *json_rpc.JsonWriter, val: js_mod.Value, depth: usize) !void {
    if (depth > 8) {
        try w.raw("null");
        return;
    }
    switch (val) {
        .undefined, .null_val => try w.raw("null"),
        .bool_val => |b| try w.boolean(b),
        .number => |n| {
            if (std.math.isFinite(n)) {
                try w.float(n);
            } else {
                try w.raw("null");
            }
        },
        .string => |s| try w.string(s.bytes),
        .array => |arr| {
            try w.byte('[');
            for (arr.items.items, 0..) |item, idx| {
                if (idx > 0) try w.byte(',');
                try writeJsValueAsJson(w, item, depth + 1);
            }
            try w.byte(']');
        },
        .object => |obj| {
            try w.byte('{');
            var first = true;
            for (obj.props.items) |prop| {
                if (prop.val == .undefined or prop.val == .function or prop.val == .native_fn) continue;
                if (!first) try w.byte(',');
                first = false;
                try w.string(prop.key);
                try w.byte(':');
                try writeJsValueAsJson(w, prop.val, depth + 1);
            }
            try w.byte('}');
        },
        else => try w.raw("null"),
    }
}

pub fn writeRemoteObject(
    st: anytype,
    w: *json_rpc.JsonWriter,
    val: js_mod.Value,
    return_by_value: bool,
) !void {
    switch (val) {
        .undefined => try w.raw("{\"type\":\"undefined\"}"),
        .null_val => try w.raw("{\"type\":\"object\",\"subtype\":\"null\",\"value\":null}"),
        .bool_val => |b| {
            try w.raw("{\"type\":\"boolean\",\"value\":");
            try w.boolean(b);
            try w.byte('}');
        },
        .number => |n| {
            try w.raw("{\"type\":\"number\",\"value\":");
            try w.float(n);
            try w.byte('}');
        },
        .string => |s| {
            try w.raw("{\"type\":\"string\",\"value\":");
            try w.string(s.bytes);
            try w.byte('}');
        },
        .array => {
            try w.raw("{\"type\":\"object\",\"subtype\":\"array\",\"description\":\"Array\"");
            if (return_by_value) {
                try w.raw(",\"value\":");
                try writeJsValueAsJson(w, val, 0);
            } else if (st.devtools.registerRemoteObject(val)) |oid| {
                try w.raw(",\"objectId\":\"obj-");
                try w.int(oid);
                try w.byte('"');
            }
            try w.byte('}');
        },
        .function, .native_fn => {
            try w.raw("{\"type\":\"function\",\"description\":\"Function\"");
            if (!return_by_value) {
                if (st.devtools.registerRemoteObject(val)) |oid| {
                    try w.raw(",\"objectId\":\"obj-");
                    try w.int(oid);
                    try w.byte('"');
                }
            }
            try w.byte('}');
        },
        .err => try w.raw("{\"type\":\"object\",\"subtype\":\"error\",\"description\":\"Error\"}"),
        else => {
            try w.raw("{\"type\":\"object\",\"description\":\"Object\"");
            if (return_by_value) {
                try w.raw(",\"value\":");
                try writeJsValueAsJson(w, val, 0);
            } else if (st.devtools.registerRemoteObject(val)) |oid| {
                try w.raw(",\"objectId\":\"obj-");
                try w.int(oid);
                try w.byte('"');
            }
            try w.byte('}');
        },
    }
}

fn jsonValueToJsValue(vm: *js_mod.vm.Vm, jv: std.json.Value, depth: usize) !js_mod.Value {
    if (depth > 8) return .null_val;
    return switch (jv) {
        .null => .null_val,
        .bool => |b| .{ .bool_val = b },
        .integer => |i| .{ .number = @floatFromInt(i) },
        .float => |f| .{ .number = f },
        .number_string => |ns| .{ .number = std.fmt.parseFloat(f64, ns) catch 0 },
        .string => |s| .{ .string = try vm.heap.newString(s) },
        .array => |arr| blk: {
            const js_arr = try vm.heap.newArray();
            const ha = vm.heap.alloc();
            for (arr.items) |it| {
                try js_arr.items.append(ha, try jsonValueToJsValue(vm, it, depth + 1));
            }
            break :blk .{ .array = js_arr };
        },
        .object => |obj| blk: {
            const js_obj = try vm.heap.newObject(vm.realm.object_proto);
            const ha = vm.heap.alloc();
            var it = obj.iterator();
            while (it.next()) |kv| {
                try js_obj.set(ha, kv.key_ptr.*, try jsonValueToJsValue(vm, kv.value_ptr.*, depth + 1));
            }
            break :blk .{ .object = js_obj };
        },
    };
}

fn evaluationFailed(allocator: std.mem.Allocator, req_id: ?i64, err: anyerror) ![]u8 {
    if (err == error.OutOfMemory) return error.OutOfMemory;
    var w = json_rpc.JsonWriter.init(allocator);
    defer w.deinit();
    try w.raw("{\"result\":{\"type\":\"object\",\"subtype\":\"error\"},\"exceptionDetails\":{\"text\":");
    try w.string(@errorName(err));
    try w.raw("}}");
    return json_rpc.formatResponse(allocator, req_id, w.buf.items);
}

pub fn evaluate(it: Request) ![]u8 {
    const engine, const allocator, const req_id, const params = .{ it.engine, it.allocator, it.id, it.params };
    const st = engine.state;
    if (!contexts.isKnown(it, "contextId")) return it.refuse(contexts.not_found);
    const expr = json_rpc.getStringParam(params, "expression") orelse {
        return json_rpc.formatError(allocator, req_id, json_rpc.ErrorCode.invalid_params, "Missing expression");
    };
    const return_by_value = json_rpc.getBoolParam(params, "returnByValue") orelse false;

    const val = engine.evalJs(expr) catch |err| return evaluationFailed(allocator, req_id, err);

    var w = json_rpc.JsonWriter.init(allocator);
    defer w.deinit();
    try w.raw("{\"result\":");
    try writeRemoteObject(st, &w, val, return_by_value);
    try w.byte('}');
    return json_rpc.formatResponse(allocator, req_id, w.buf.items);
}

pub fn callFunctionOn(it: Request) ![]u8 {
    const engine, const allocator, const req_id, const params = .{ it.engine, it.allocator, it.id, it.params };
    const st = engine.state;
    if (!contexts.isKnown(it, "executionContextId")) return it.refuse(contexts.not_found);
    const fn_decl = json_rpc.getStringParam(params, "functionDeclaration") orelse {
        return json_rpc.formatError(allocator, req_id, json_rpc.ErrorCode.invalid_params, "Missing functionDeclaration");
    };
    const return_by_value = json_rpc.getBoolParam(params, "returnByValue") orelse false;

    var this_val: js_mod.Value = if (st.bridge.window_obj) |wo| .{ .object = wo } else .undefined;
    if (json_rpc.getStringParam(params, "objectId")) |oid| {
        this_val = st.devtools.lookupRemoteObject(oid) orelse {
            return json_rpc.formatError(allocator, req_id, json_rpc.ErrorCode.invalid_params, "Unknown objectId");
        };
    }

    const vm = &st.js.inner;
    var js_args: std.ArrayList(js_mod.Value) = .empty;
    defer js_args.deinit(allocator);

    if (params) |p| {
        if (p.get("arguments")) |av| {
            if (av == .array) {
                for (av.array.items) |arg_item| {
                    if (arg_item != .object) {
                        try js_args.append(allocator, .undefined);
                        continue;
                    }
                    if (arg_item.object.get("objectId")) |oid_v| {
                        if (oid_v == .string) {
                            const resolved = st.devtools.lookupRemoteObject(oid_v.string) orelse {
                                return json_rpc.formatError(allocator, req_id, json_rpc.ErrorCode.invalid_params, "Unknown argument objectId");
                            };
                            try js_args.append(allocator, resolved);
                            continue;
                        }
                    }
                    if (arg_item.object.get("value")) |vv| {
                        try js_args.append(allocator, try jsonValueToJsValue(vm, vv, 0));
                        continue;
                    }
                    if (arg_item.object.get("unserializableValue")) |uv| {
                        if (uv == .string) {
                            if (std.mem.eql(u8, uv.string, "NaN")) {
                                try js_args.append(allocator, .{ .number = std.math.nan(f64) });
                            } else if (std.mem.eql(u8, uv.string, "Infinity")) {
                                try js_args.append(allocator, .{ .number = std.math.inf(f64) });
                            } else if (std.mem.eql(u8, uv.string, "-Infinity")) {
                                try js_args.append(allocator, .{ .number = -std.math.inf(f64) });
                            } else {
                                try js_args.append(allocator, .undefined);
                            }
                            continue;
                        }
                    }
                    try js_args.append(allocator, .undefined);
                }
            }
        }
    }

    // Wrap functionDeclaration in parentheses so JS parses function expressions cleanly.
    const wrapped_src = try std.fmt.allocPrint(allocator, "({s})", .{fn_decl});
    defer allocator.free(wrapped_src);

    var held: struct { js_mod.Value, []const js_mod.Value, js_mod.Value } = .{ this_val, js_args.items, .undefined };
    const record = vm.hold(&held);
    vm.holds = &record;
    defer vm.holds = record.outer;

    st.js.resetInstructionCount();
    const fn_val = st.js.eval(wrapped_src) catch |err| return evaluationFailed(allocator, req_id, err);

    st.js.resetInstructionCount();
    var called: anyerror!js_mod.Value = vm.callVisible(fn_val, this_val, js_args.items);
    if (called) |res| {
        held[2] = res;
        st.js.drainMicrotasks() catch |err| {
            called = err;
        };
    } else |_| {}
    const res_val = called catch |err| {
        if (err == error.OutOfMemory) return error.OutOfMemory;
        engine.flushPendingNavigation() catch |nav_err| {
            if (nav_err == error.OutOfMemory) return error.OutOfMemory;
        };
        return evaluationFailed(allocator, req_id, err);
    };

    var w = json_rpc.JsonWriter.init(allocator);
    defer w.deinit();
    try w.raw("{\"result\":");
    try writeRemoteObject(st, &w, res_val, return_by_value);
    try w.byte('}');
    // The result is written out first: a navigation destroys the heap it lives in.
    engine.flushPendingNavigation() catch |err| {
        if (err == error.OutOfMemory) return error.OutOfMemory;
        return json_rpc.formatError(allocator, req_id, json_rpc.ErrorCode.server_error, @errorName(err));
    };
    return json_rpc.formatResponse(allocator, req_id, w.buf.items);
}
