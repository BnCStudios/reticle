const std = @import("std");

pub const default_max_sse_line_bytes: usize = 64 * 1024;
pub const default_max_sse_data_bytes: usize = 256 * 1024;
pub const default_max_sse_events: usize = 256;

pub const SseError = error{
    LineTooLong,
    DataLimitExceeded,
    EventLimitExceeded,
    OutOfMemory,
};

pub const SseEvent = struct {
    event_type: []u8,
    data: []u8,
    last_event_id: []u8,

    pub fn deinit(self: *SseEvent, allocator: std.mem.Allocator) void {
        allocator.free(self.event_type);
        allocator.free(self.data);
        allocator.free(self.last_event_id);
    }
};

pub const SseLimits = struct {
    max_line_bytes: usize = default_max_sse_line_bytes,
    max_data_bytes: usize = default_max_sse_data_bytes,
    max_events: usize = default_max_sse_events,
};

/// Bounded incremental WHATWG EventSource (Server-Sent Events) stream parser.
pub const SseParser = struct {
    allocator: std.mem.Allocator,
    limits: SseLimits,
    line_buf: std.ArrayList(u8) = .empty,
    data_buf: std.ArrayList(u8) = .empty,
    event_type_buf: std.ArrayList(u8) = .empty,
    last_event_id: std.ArrayList(u8) = .empty,
    retry_ms: u64 = 3000,
    has_data: bool = false,
    saw_first_chunk: bool = false,
    pending_cr: bool = false,

    pub fn init(allocator: std.mem.Allocator, limits: SseLimits) SseParser {
        return .{
            .allocator = allocator,
            .limits = limits,
        };
    }

    pub fn deinit(self: *SseParser) void {
        self.line_buf.deinit(self.allocator);
        self.data_buf.deinit(self.allocator);
        self.event_type_buf.deinit(self.allocator);
        self.last_event_id.deinit(self.allocator);
    }

    pub fn feed(self: *SseParser, chunk: []const u8, out_events: *std.ArrayList(SseEvent)) SseError!void {
        var slice = chunk;
        if (!self.saw_first_chunk) {
            self.saw_first_chunk = true;
            // Strip optional UTF-8 BOM at stream start.
            if (slice.len >= 3 and slice[0] == 0xEF and slice[1] == 0xBB and slice[2] == 0xBF) {
                slice = slice[3..];
            }
        }

        for (slice) |b| {
            if (self.pending_cr) {
                self.pending_cr = false;
                if (b == '\n') continue;
            }
            if (b == '\r') {
                self.pending_cr = true;
                try self.processLine(out_events);
                self.line_buf.clearRetainingCapacity();
                continue;
            }
            if (b == '\n') {
                try self.processLine(out_events);
                self.line_buf.clearRetainingCapacity();
                continue;
            }
            if (self.line_buf.items.len >= self.limits.max_line_bytes) {
                return error.LineTooLong;
            }
            try self.line_buf.append(self.allocator, b);
        }
    }

    fn processLine(self: *SseParser, out_events: *std.ArrayList(SseEvent)) SseError!void {
        const line = self.line_buf.items;
        if (line.len == 0) {
            try self.dispatchEvent(out_events);
            return;
        }
        // Comment line starts with ':'
        if (line[0] == ':') return;

        var field: []const u8 = line;
        var val: []const u8 = "";
        if (std.mem.indexOfScalar(u8, line, ':')) |colon| {
            field = line[0..colon];
            val = line[colon + 1 ..];
            if (val.len > 0 and val[0] == ' ') {
                val = val[1..];
            }
        }

        if (std.mem.eql(u8, field, "event")) {
            self.event_type_buf.clearRetainingCapacity();
            try self.event_type_buf.appendSlice(self.allocator, val);
        } else if (std.mem.eql(u8, field, "data")) {
            const extra = val.len + @as(usize, if (self.has_data) 1 else 0);
            if (self.data_buf.items.len + extra > self.limits.max_data_bytes) {
                return error.DataLimitExceeded;
            }
            if (self.has_data) {
                try self.data_buf.append(self.allocator, '\n');
            }
            try self.data_buf.appendSlice(self.allocator, val);
            self.has_data = true;
        } else if (std.mem.eql(u8, field, "id")) {
            // Spec: ignore id if it contains U+0000 NULL
            if (std.mem.indexOfScalar(u8, val, 0) == null) {
                self.last_event_id.clearRetainingCapacity();
                try self.last_event_id.appendSlice(self.allocator, val);
            }
        } else if (std.mem.eql(u8, field, "retry")) {
            if (val.len > 0) {
                var all_digits = true;
                for (val) |c| {
                    if (c < '0' or c > '9') {
                        all_digits = false;
                        break;
                    }
                }
                if (all_digits) {
                    const parsed = std.fmt.parseInt(u64, val, 10) catch 60_000;
                    self.retry_ms = @min(parsed, 3_600_000);
                }
            }
        }
    }

    fn dispatchEvent(self: *SseParser, out_events: *std.ArrayList(SseEvent)) SseError!void {
        if (!self.has_data) {
            self.event_type_buf.clearRetainingCapacity();
            return;
        }
        if (out_events.items.len >= self.limits.max_events) {
            return error.EventLimitExceeded;
        }
        const etype = if (self.event_type_buf.items.len > 0) self.event_type_buf.items else "message";
        const type_dup = try self.allocator.dupe(u8, etype);
        errdefer self.allocator.free(type_dup);
        const data_dup = try self.allocator.dupe(u8, self.data_buf.items);
        errdefer self.allocator.free(data_dup);
        const id_dup = try self.allocator.dupe(u8, self.last_event_id.items);
        errdefer self.allocator.free(id_dup);

        try out_events.append(self.allocator, .{
            .event_type = type_dup,
            .data = data_dup,
            .last_event_id = id_dup,
        });

        self.data_buf.clearRetainingCapacity();
        self.event_type_buf.clearRetainingCapacity();
        self.has_data = false;
    }
};
