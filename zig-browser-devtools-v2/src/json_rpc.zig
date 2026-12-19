const std = @import("std");

pub const max_message_bytes: usize = 2 * 1024 * 1024;
pub const max_queued_events: usize = 512;

pub const ErrorCode = struct {
    pub const parse_error: i32 = -32700;
    pub const invalid_request: i32 = -32600;
    pub const method_not_found: i32 = -32601;
    pub const invalid_params: i32 = -32602;
    pub const internal_error: i32 = -32603;
    pub const server_error: i32 = -32000;
};

pub const JsonWriter = struct {
    allocator: std.mem.Allocator,
    buf: std.ArrayList(u8) = .empty,

    pub fn init(allocator: std.mem.Allocator) JsonWriter {
        return .{ .allocator = allocator };
    }

    pub fn deinit(self: *JsonWriter) void {
        self.buf.deinit(self.allocator);
    }

    pub fn toOwnedSlice(self: *JsonWriter) ![]u8 {
        return self.buf.toOwnedSlice(self.allocator);
    }

    pub fn raw(self: *JsonWriter, s: []const u8) !void {
        try self.buf.appendSlice(self.allocator, s);
    }

    pub fn byte(self: *JsonWriter, c: u8) !void {
        try self.buf.append(self.allocator, c);
    }

    pub fn string(self: *JsonWriter, s: []const u8) !void {
        try self.buf.append(self.allocator, '"');
        for (s) |c| {
            switch (c) {
                '"' => try self.buf.appendSlice(self.allocator, "\\\""),
                '\\' => try self.buf.appendSlice(self.allocator, "\\\\"),
                '\n' => try self.buf.appendSlice(self.allocator, "\\n"),
                '\r' => try self.buf.appendSlice(self.allocator, "\\r"),
                '\t' => try self.buf.appendSlice(self.allocator, "\\t"),
                0x08 => try self.buf.appendSlice(self.allocator, "\\b"),
                0x0c => try self.buf.appendSlice(self.allocator, "\\f"),
                else => {
                    if (c < 0x20) {
                        var hex_buf: [6]u8 = undefined;
                        const esc = std.fmt.bufPrint(&hex_buf, "\\u{x:0>4}", .{c}) catch unreachable;
                        try self.buf.appendSlice(self.allocator, esc);
                    } else {
                        try self.buf.append(self.allocator, c);
                    }
                },
            }
        }
        try self.buf.append(self.allocator, '"');
    }

    pub fn fieldName(self: *JsonWriter, name: []const u8) !void {
        try self.string(name);
        try self.buf.append(self.allocator, ':');
    }

    pub fn int(self: *JsonWriter, v: anytype) !void {
        var tmp: [64]u8 = undefined;
        const s = std.fmt.bufPrint(&tmp, "{d}", .{v}) catch unreachable;
        try self.buf.appendSlice(self.allocator, s);
    }

    pub fn float(self: *JsonWriter, v: f64) !void {
        if (!std.math.isFinite(v)) {
            try self.buf.appendSlice(self.allocator, "0");
            return;
        }
        var tmp: [64]u8 = undefined;
        if (@trunc(v) == v and @abs(v) < 1e15) {
            const iv: i64 = @intFromFloat(v);
            const s = std.fmt.bufPrint(&tmp, "{d}", .{iv}) catch unreachable;
            try self.buf.appendSlice(self.allocator, s);
        } else {
            const s = std.fmt.bufPrint(&tmp, "{d:.3}", .{v}) catch unreachable;
            try self.buf.appendSlice(self.allocator, s);
        }
    }

    pub fn boolean(self: *JsonWriter, b: bool) !void {
        try self.buf.appendSlice(self.allocator, if (b) "true" else "false");
    }

    pub fn nullVal(self: *JsonWriter) !void {
        try self.buf.appendSlice(self.allocator, "null");
    }
};

pub fn formatResponse(
    allocator: std.mem.Allocator,
    id: ?i64,
    result_json: []const u8,
) ![]u8 {
    var w = JsonWriter.init(allocator);
    errdefer w.deinit();
    try w.raw("{\"id\":");
    if (id) |req_id| {
        try w.int(req_id);
    } else {
        try w.nullVal();
    }
    try w.raw(",\"result\":");
    try w.raw(result_json);
    try w.byte('}');
    return w.toOwnedSlice();
}

pub fn formatError(
    allocator: std.mem.Allocator,
    id: ?i64,
    code: i32,
    message: []const u8,
) ![]u8 {
    var w = JsonWriter.init(allocator);
    errdefer w.deinit();
    try w.raw("{\"id\":");
    if (id) |req_id| {
        try w.int(req_id);
    } else {
        try w.nullVal();
    }
    try w.raw(",\"error\":{\"code\":");
    try w.int(code);
    try w.raw(",\"message\":");
    try w.string(message);
    try w.raw("}}");
    return w.toOwnedSlice();
}

pub fn formatEvent(
    allocator: std.mem.Allocator,
    method: []const u8,
    params_json: []const u8,
) ![]u8 {
    var w = JsonWriter.init(allocator);
    errdefer w.deinit();
    try w.raw("{\"method\":");
    try w.string(method);
    try w.raw(",\"params\":");
    try w.raw(params_json);
    try w.byte('}');
    return w.toOwnedSlice();
}

pub const EventQueue = struct {
    allocator: std.mem.Allocator,
    max_events: usize = max_queued_events,
    items: std.ArrayList([]u8) = .empty,

    pub fn init(allocator: std.mem.Allocator, max_events: usize) EventQueue {
        return .{
            .allocator = allocator,
            .max_events = max_events,
        };
    }

    pub fn deinit(self: *EventQueue) void {
        self.clear();
        self.items.deinit(self.allocator);
    }

    pub fn clear(self: *EventQueue) void {
        for (self.items.items) |ev| self.allocator.free(ev);
        self.items.clearRetainingCapacity();
    }

    pub fn push(self: *EventQueue, method: []const u8, params_json: []const u8) !void {
        if (self.max_events == 0) return;
        const encoded = try formatEvent(self.allocator, method, params_json);
        errdefer self.allocator.free(encoded);
        if (self.items.items.len >= self.max_events) {
            self.allocator.free(self.items.items[0]);
            _ = self.items.orderedRemove(0);
        }
        try self.items.append(self.allocator, encoded);
    }

    pub fn popFront(self: *EventQueue) ?[]u8 {
        if (self.items.items.len == 0) return null;
        return self.items.orderedRemove(0);
    }

    pub fn len(self: *const EventQueue) usize {
        return self.items.items.len;
    }
};

pub fn getStringParam(params: ?std.json.ObjectMap, key: []const u8) ?[]const u8 {
    const obj = params orelse return null;
    const val = obj.get(key) orelse return null;
    return switch (val) {
        .string => |s| s,
        else => null,
    };
}

pub fn getIntParam(params: ?std.json.ObjectMap, key: []const u8) ?i64 {
    const obj = params orelse return null;
    const val = obj.get(key) orelse return null;
    return switch (val) {
        .integer => |i| i,
        .float => |f| if (std.math.isFinite(f) and f >= -1e15 and f <= 1e15) @intFromFloat(f) else null,
        else => null,
    };
}

pub fn getFloatParam(params: ?std.json.ObjectMap, key: []const u8) ?f64 {
    const obj = params orelse return null;
    const val = obj.get(key) orelse return null;
    return switch (val) {
        .float => |f| if (std.math.isFinite(f)) f else null,
        .integer => |i| @floatFromInt(i),
        else => null,
    };
}

pub fn getBoolParam(params: ?std.json.ObjectMap, key: []const u8) ?bool {
    const obj = params orelse return null;
    const val = obj.get(key) orelse return null;
    return switch (val) {
        .bool => |b| b,
        else => null,
    };
}
