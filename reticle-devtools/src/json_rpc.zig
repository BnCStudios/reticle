const std = @import("std");
const js = @import("js");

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
        if (js.value.string.nextHalf(s, 0) != null) {
            // Script can make half of a surrogate pair, which UTF-8 cannot hold.
            const formed = try self.allocator.dupe(u8, s);
            defer self.allocator.free(formed);
            js.value.string.replaceHalves(formed);
            return self.string(formed);
        }
        try self.buf.append(self.allocator, '"');
        var rest = s;
        while (true) {
            var plain: usize = 0;
            while (plain < rest.len and !needsEscape(rest[plain])) plain += 1;
            try self.buf.appendSlice(self.allocator, rest[0..plain]);
            if (plain == rest.len) break;
            try self.escaped(rest[plain]);
            rest = rest[plain + 1 ..];
        }
        try self.buf.append(self.allocator, '"');
    }

    fn needsEscape(c: u8) bool {
        return c < 0x20 or c == '"' or c == '\\';
    }

    fn escaped(self: *JsonWriter, c: u8) !void {
        switch (c) {
            '"' => try self.raw("\\\""),
            '\\' => try self.raw("\\\\"),
            '\n' => try self.raw("\\n"),
            '\r' => try self.raw("\\r"),
            '\t' => try self.raw("\\t"),
            0x08 => try self.raw("\\b"),
            0x0c => try self.raw("\\f"),
            else => {
                var buf: [6]u8 = undefined;
                try self.raw(std.fmt.bufPrint(&buf, "\\u{x:0>4}", .{c}) catch unreachable);
            },
        }
    }

    /// The bytes as a string in base64.
    pub fn base64(self: *JsonWriter, bytes: []const u8) !void {
        const encoder = std.base64.standard.Encoder;
        const len = encoder.calcSize(bytes.len);
        try self.buf.ensureUnusedCapacity(self.allocator, len + 2);
        self.buf.appendAssumeCapacity('"');
        _ = encoder.encode(self.buf.addManyAsSliceAssumeCapacity(len), bytes);
        self.buf.appendAssumeCapacity('"');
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
        // The largest number has 309 digits before the point.
        var tmp: [320]u8 = undefined;
        if (@trunc(v) == v and @abs(v) < 1e15) {
            const iv: i64 = @intFromFloat(v);
            const s = std.fmt.bufPrint(&tmp, "{d}", .{iv}) catch unreachable;
            try self.buf.appendSlice(self.allocator, s);
        } else {
            const s = std.fmt.bufPrint(&tmp, "{d:.3}", .{v}) catch unreachable;
            try self.buf.appendSlice(self.allocator, s);
        }
    }

    /// As script writes the number, which has to be finite.
    pub fn number(self: *JsonWriter, v: f64) !void {
        std.debug.assert(std.math.isFinite(v));
        const text = try js.value.formatNumberAlloc(self.allocator, v);
        defer self.allocator.free(text);
        try self.raw(text);
    }

    pub fn boolean(self: *JsonWriter, b: bool) !void {
        try self.buf.appendSlice(self.allocator, if (b) "true" else "false");
    }

    pub fn nullVal(self: *JsonWriter) !void {
        try self.buf.appendSlice(self.allocator, "null");
    }
};

/// Everything of a reply before its result. The result and a `}` follow.
fn beginResponse(w: *JsonWriter, id: ?i64) !void {
    try w.raw("{\"id\":");
    if (id) |req_id| {
        try w.int(req_id);
    } else {
        try w.nullVal();
    }
    try w.raw(",\"result\":");
}

/// Room for `{"id":` with any id, `,"result":` and `}`.
const response_extra = 48;

pub fn formatResponse(
    allocator: std.mem.Allocator,
    id: ?i64,
    result_json: []const u8,
) ![]u8 {
    var w = JsonWriter.init(allocator);
    errdefer w.deinit();
    try w.buf.ensureTotalCapacityPrecise(allocator, result_json.len + response_extra);
    try beginResponse(&w, id);
    try w.raw(result_json);
    try w.byte('}');
    return w.toOwnedSlice();
}

/// A reply with `{"data":"..."}`, the bytes in base64. It is written once, because
/// a picture is large.
pub fn formatDataResponse(allocator: std.mem.Allocator, id: ?i64, bytes: []const u8) ![]u8 {
    var w = JsonWriter.init(allocator);
    errdefer w.deinit();
    try w.buf.ensureTotalCapacityPrecise(allocator, std.base64.standard.Encoder.calcSize(bytes.len) + response_extra + "{\"data\":\"\"}".len);
    try beginResponse(&w, id);
    try w.raw("{\"data\":");
    try w.base64(bytes);
    try w.raw("}}");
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

/// What a client still has to get, in order: events, and answers that could not be given at once.
pub const EventQueue = struct {
    allocator: std.mem.Allocator,
    max_events: usize = max_queued_events,
    items: std.ArrayList(Item) = .empty,
    /// How many of `items` are gone from the front.
    taken: usize = 0,

    const Item = struct { text: []u8, kind: Kind, client: ?u64 = null };

    /// With `client`, no other client may hear of it.
    pub const Next = struct { text: []u8, client: ?u64 };

    const Kind = enum {
        event,
        /// An event that a client can do without.
        spare,
        /// A client waits for it, so it always stays.
        answer,
    };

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
        for (self.items.items[self.taken..]) |item| self.allocator.free(item.text);
        self.items.clearRetainingCapacity();
        self.taken = 0;
    }

    pub fn push(self: *EventQueue, method: []const u8, params_json: []const u8) !void {
        return self.pushAs(.event, method, params_json);
    }

    /// For what there can be a lot of.
    pub fn pushSpare(self: *EventQueue, method: []const u8, params_json: []const u8) !void {
        return self.pushAs(.spare, method, params_json);
    }

    /// When the queue is full, the oldest spare event goes, or if there is none the oldest event.
    fn pushAs(self: *EventQueue, kind: Kind, method: []const u8, params_json: []const u8) !void {
        if (self.max_events == 0) return;
        const encoded = try formatEvent(self.allocator, method, params_json);
        errdefer self.allocator.free(encoded);
        if (self.len() >= self.max_events) if (self.oldest(.spare) orelse self.oldest(.event)) |i| {
            self.allocator.free(self.items.orderedRemove(i).text);
        };
        try self.items.append(self.allocator, .{ .text = encoded, .kind = kind });
    }

    fn oldest(self: *const EventQueue, kind: Kind) ?usize {
        for (self.items.items[self.taken..], self.taken..) |item, i| if (item.kind == kind) return i;
        return null;
    }

    /// For what waits until a client reacts to it. It stays like an answer.
    pub fn pushKept(self: *EventQueue, method: []const u8, params_json: []const u8) !void {
        const encoded = try formatEvent(self.allocator, method, params_json);
        errdefer self.allocator.free(encoded);
        try self.pushAnswer(encoded);
    }

    /// An event for one client, which could not make sense of the later ones without it. It stays.
    pub fn pushFor(self: *EventQueue, client: u64, method: []const u8, params_json: []const u8) !void {
        const encoded = try formatEvent(self.allocator, method, params_json);
        errdefer self.allocator.free(encoded);
        try self.items.append(self.allocator, .{ .text = encoded, .kind = .answer, .client = client });
    }

    /// Takes over the text of an answer.
    pub fn pushAnswer(self: *EventQueue, text: []u8) !void {
        try self.items.append(self.allocator, .{ .text = text, .kind = .answer });
    }

    /// `params` becomes JSON. All strings in it have to be UTF-8.
    pub fn pushValue(self: *EventQueue, method: []const u8, params: anytype) !void {
        const text = try std.json.Stringify.valueAlloc(self.allocator, params, .{});
        defer self.allocator.free(text);
        try self.push(method, text);
    }

    pub fn popFront(self: *EventQueue) ?[]u8 {
        return (self.next() orelse return null).text;
    }

    pub fn next(self: *EventQueue) ?Next {
        if (self.len() == 0) return null;
        const item = self.items.items[self.taken];
        self.taken += 1;
        // Moving what is left takes no more steps than there were calls.
        if (self.taken * 2 >= self.items.items.len) {
            self.items.replaceRangeAssumeCapacity(0, self.taken, &.{});
            self.taken = 0;
        }
        return .{ .text = item.text, .client = item.client };
    }

    pub fn len(self: *const EventQueue) usize {
        return self.items.items.len - self.taken;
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
