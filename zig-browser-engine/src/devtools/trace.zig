const std = @import("std");
const devtools_mod = @import("devtools");
const Request = @import("request.zig").Request;

const json_rpc = devtools_mod.json_rpc;
const input = devtools_mod.input;

pub const TraceCategory = enum {
    navigation,
    script,
    layout,
    storage,
    cookie,
    security,
    devtools,
    network,
    input,

    pub fn name(self: TraceCategory) []const u8 {
        return switch (self) {
            .navigation => "navigation",
            .script => "script",
            .layout => "layout",
            .storage => "storage",
            .cookie => "cookie",
            .security => "security",
            .devtools => "devtools",
            .network => "network",
            .input => "input",
        };
    }
};

pub const TraceEntry = struct {
    seq: u64,
    epoch_s: i64,
    virtual_ms: u64,
    category: TraceCategory,
    name: []u8,
    detail: []u8,
    /// Set on input entries only: whether a human or an agent caused the input.
    origin: input.Origin = .none,

    pub fn deinit(self: *TraceEntry, allocator: std.mem.Allocator) void {
        allocator.free(self.name);
        allocator.free(self.detail);
    }
};

/// Bounded deterministic ring buffer of engine trace events.
pub const TraceLog = struct {
    allocator: std.mem.Allocator,
    max_entries: usize,
    max_detail_bytes: usize,
    entries: std.ArrayList(TraceEntry) = .empty,
    next_seq: u64 = 1,

    pub fn init(allocator: std.mem.Allocator, max_entries: usize, max_detail_bytes: usize) TraceLog {
        return .{
            .allocator = allocator,
            .max_entries = max_entries,
            .max_detail_bytes = max_detail_bytes,
        };
    }

    pub fn deinit(self: *TraceLog) void {
        self.clear();
        self.entries.deinit(self.allocator);
    }

    pub fn clear(self: *TraceLog) void {
        for (self.entries.items) |*e| e.deinit(self.allocator);
        self.entries.clearRetainingCapacity();
    }

    pub fn len(self: *const TraceLog) usize {
        return self.entries.items.len;
    }

    pub fn get(self: *const TraceLog, idx: usize) ?*const TraceEntry {
        if (idx >= self.entries.items.len) return null;
        return &self.entries.items[idx];
    }

    pub fn record(
        self: *TraceLog,
        epoch_s: i64,
        virtual_ms: u64,
        category: TraceCategory,
        event_name: []const u8,
        detail: []const u8,
    ) !void {
        return self.recordWithOrigin(epoch_s, virtual_ms, category, event_name, detail, .none);
    }

    pub fn recordWithOrigin(
        self: *TraceLog,
        epoch_s: i64,
        virtual_ms: u64,
        category: TraceCategory,
        event_name: []const u8,
        detail: []const u8,
        origin: input.Origin,
    ) !void {
        if (self.max_entries == 0) return;

        const name_slice = event_name[0..@min(event_name.len, 128)];
        const detail_slice = detail[0..@min(detail.len, self.max_detail_bytes)];

        const name_dup = try self.allocator.dupe(u8, name_slice);
        errdefer self.allocator.free(name_dup);
        const detail_dup = try self.allocator.dupe(u8, detail_slice);
        errdefer self.allocator.free(detail_dup);

        if (self.entries.items.len >= self.max_entries) {
            self.entries.items[0].deinit(self.allocator);
            _ = self.entries.orderedRemove(0);
        }

        const seq = self.next_seq;
        self.next_seq += 1;
        try self.entries.append(self.allocator, .{
            .seq = seq,
            .epoch_s = epoch_s,
            .virtual_ms = virtual_ms,
            .category = category,
            .name = name_dup,
            .detail = detail_dup,
            .origin = origin,
        });
    }

    pub fn clone(self: *const TraceLog, allocator: std.mem.Allocator) !TraceLog {
        var copy = TraceLog.init(allocator, self.max_entries, self.max_detail_bytes);
        errdefer copy.deinit();
        copy.next_seq = self.next_seq;
        try copy.entries.ensureTotalCapacity(allocator, self.entries.items.len);
        for (self.entries.items) |e| {
            const name_dup = try allocator.dupe(u8, e.name);
            errdefer allocator.free(name_dup);
            const detail_dup = try allocator.dupe(u8, e.detail);
            errdefer allocator.free(detail_dup);
            copy.entries.appendAssumeCapacity(.{
                .seq = e.seq,
                .epoch_s = e.epoch_s,
                .virtual_ms = e.virtual_ms,
                .category = e.category,
                .name = name_dup,
                .detail = detail_dup,
                .origin = e.origin,
            });
        }
        return copy;
    }

    pub fn writeJson(self: *const TraceLog, w: *json_rpc.JsonWriter) !void {
        try w.byte('[');
        for (self.entries.items, 0..) |e, idx| {
            if (idx > 0) try w.byte(',');
            try w.raw("{\"seq\":");
            try w.int(e.seq);
            try w.raw(",\"epochSeconds\":");
            try w.int(e.epoch_s);
            try w.raw(",\"virtualMs\":");
            try w.int(e.virtual_ms);
            try w.raw(",\"category\":");
            try w.string(e.category.name());
            try w.raw(",\"name\":");
            try w.string(e.name);
            try w.raw(",\"detail\":");
            try w.string(e.detail);
            if (e.origin != .none) {
                try w.raw(",\"origin\":");
                try w.string(@tagName(e.origin));
            }
            try w.byte('}');
        }
        try w.byte(']');
    }
};

pub fn start(it: Request) ![]u8 {
    const devtools = &it.engine.state.devtools;
    devtools.clearCompletedTrace();
    devtools.trace.clear();
    devtools.tracing_active = true;
    return it.done();
}

pub fn end(it: Request) ![]u8 {
    const devtools = &it.engine.state.devtools;
    var snapshot = try devtools.trace.clone(devtools.allocator);
    errdefer snapshot.deinit();
    try devtools.events.push("Tracing.tracingComplete", "{}");
    devtools.clearCompletedTrace();
    devtools.completed_trace = snapshot;
    snapshot = .init(devtools.allocator, 0, 0);
    devtools.tracing_active = false;
    return it.done();
}

pub fn get(it: Request) ![]u8 {
    const devtools = &it.engine.state.devtools;
    const log = if (devtools.completed_trace != null and !devtools.tracing_active) &devtools.completed_trace.? else &devtools.trace;
    var w = json_rpc.JsonWriter.init(it.allocator);
    defer w.deinit();
    try w.raw("{\"events\":");
    try log.writeJson(&w);
    try w.byte('}');
    return json_rpc.formatResponse(it.allocator, it.id, w.buf.items);
}
