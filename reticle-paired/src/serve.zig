//! Answers pipe messages with our engine. The engine handles everything it
//! already implements; only page loading, documents, viewport and version are added here.

const std = @import("std");
const builtin = @import("builtin");
const engine_mod = @import("engine");
const paired = @import("paired");

const Value = std.json.Value;
const field = paired.session.field;

/// How this engine binary was built.
pub const optimize_mode = switch (builtin.mode) {
    .debug => "Debug",
    .safe => "ReleaseSafe",
    .fast => "ReleaseFast",
    .small => "ReleaseSmall",
};

pub const Server = struct {
    gpa: std.mem.Allocator,
    engine: engine_mod.BrowserEngine,
    /// For one request and its reply. Its memory is kept for the next one, so
    /// that a picture does not take new pages from the system every time.
    scratch: std.heap.ArenaAllocator,

    const kept_scratch = 4 << 20;

    pub fn init(gpa: std.mem.Allocator, viewport: [2]u32) !Server {
        return .{
            .gpa = gpa,
            .engine = try .init(gpa, .{ .viewport_width = viewport[0], .viewport_height = viewport[1] }),
            .scratch = .init(gpa),
        };
    }

    pub fn deinit(self: *Server) void {
        self.engine.deinit();
        self.scratch.deinit();
        self.* = undefined;
    }

    /// Writes the reply and any queued events as terminated messages.
    pub fn answer(self: *Server, message: []const u8, out: *std.Io.Writer) !void {
        defer _ = self.scratch.reset(.{ .retain_with_limit = kept_scratch });
        const arena = self.scratch.allocator();

        const own = self.answerOwn(arena, message) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            else => try failure(arena, message, @errorName(err)),
        };
        const reply = own orelse self.engine.devtoolsDispatch(arena, message) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            else => try failure(arena, message, @errorName(err)),
        };
        // An empty reply comes later, with the events.
        if (reply.len > 0) {
            try out.writeAll(reply);
            try out.writeByte(paired.frame.terminator);
        }
        while (self.engine.popDevToolsEvent()) |event| {
            defer self.gpa.free(event);
            try out.writeAll(event);
            try out.writeByte(paired.frame.terminator);
        }
    }

    /// Returns null for methods that belong to the engine.
    fn answerOwn(self: *Server, arena: std.mem.Allocator, message: []const u8) !?[]const u8 {
        const request = std.json.parseFromSliceLeaky(Value, arena, message, .{}) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            else => return null,
        };
        const method = paired.session.stringAt(request, &.{"method"}) orelse return null;
        const params = field(request, "params") orelse .null;

        if (std.mem.eql(u8, method, "Browser.getVersion")) {
            return try success(arena, request, .{ .protocolVersion = "1.3", .product = paired.report.zig_product, .optimizeMode = optimize_mode });
        }
        if (std.mem.eql(u8, method, "Page.setDocumentContent")) {
            _ = paired.session.stringAt(params, &.{"frameId"}) orelse return error.MissingFrameId;
            const html = paired.session.stringAt(params, &.{"html"}) orelse return error.MissingHtml;
            try self.engine.navigateHtml("about:blank", html);
            return try success(arena, request, paired.session.NoParams{});
        }
        // Chrome gets the same documents by answering its requests, see site.zig.
        if (std.mem.eql(u8, method, "Fixture.addDocument")) {
            const url = paired.session.stringAt(params, &.{"url"}) orelse return error.MissingUrl;
            const html = paired.session.stringAt(params, &.{"html"}) orelse return error.MissingHtml;
            try self.engine.addRoute(url, html);
            return try success(arena, request, paired.session.NoParams{});
        }
        if (std.mem.eql(u8, method, "Emulation.setDeviceMetricsOverride")) {
            const viewport: [2]u32 = .{ try dimension(params, "width"), try dimension(params, "height") };
            const state = self.engine.state;
            // The engine lays out from these options, so the document stays loaded.
            state.options.viewport_width = viewport[0];
            state.options.viewport_height = viewport[1];
            state.layout_dirty = true;
            return try success(arena, request, paired.session.NoParams{});
        }
        return null;
    }
};

fn dimension(params: Value, name: []const u8) !u32 {
    const value = field(params, name) orelse return error.MissingDimension;
    if (value != .integer or value.integer < 1 or value.integer > engine_mod.engine.max_viewport_dim) return error.InvalidDimension;
    return @intCast(value.integer);
}

fn success(arena: std.mem.Allocator, request: Value, result: anytype) ![]const u8 {
    return std.json.Stringify.valueAlloc(arena, .{ .id = field(request, "id") orelse .null, .result = result }, .{});
}

fn failure(arena: std.mem.Allocator, message: []const u8, reason: []const u8) ![]const u8 {
    const request = std.json.parseFromSliceLeaky(Value, arena, message, .{}) catch Value.null;
    return std.json.Stringify.valueAlloc(arena, .{
        .id = field(request, "id") orelse .null,
        .@"error" = .{ .code = @as(i64, -32000), .message = reason },
    }, .{});
}
