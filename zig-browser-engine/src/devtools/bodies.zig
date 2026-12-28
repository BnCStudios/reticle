//! `Network.getResponseBody`: what servers sent, for as long as the document that asked is there.

const std = @import("std");
const json_rpc = @import("devtools").json_rpc;
const net = @import("net");
const notes = @import("notes.zig");
const Request = @import("request.zig").Request;

const Allocator = std.mem.Allocator;

/// Of all of them together. The oldest go first.
const max_bytes = 64 << 20;
const max_entries = 4096;

pub const Bodies = struct {
    entries: std.array_hash_map.Auto(u64, Body) = .empty,
    bytes: usize = 0,
    /// Of the document that is about to come, by whoever loads it.
    next: ?Next = null,

    pub const Next = struct { content_type: ?[]const u8, bytes: []const u8 };

    const Body = struct {
        /// Null when it was too large, or had to go for others.
        bytes: ?[]u8,
        is_text: bool,
    };

    pub fn deinit(self: *Bodies, gpa: Allocator) void {
        self.clear(gpa);
        self.entries.deinit(gpa);
        self.* = undefined;
    }

    pub fn clear(self: *Bodies, gpa: Allocator) void {
        for (self.entries.values()) |body| if (body.bytes) |bytes| gpa.free(bytes);
        self.entries.clearRetainingCapacity();
        self.bytes = 0;
    }

    /// The document that was about to come is there, and those of the one before go.
    pub fn arrive(self: *Bodies, gpa: Allocator, is_watched: bool) void {
        self.clear(gpa);
        const next = self.next orelse return;
        self.next = null;
        if (is_watched) self.keep(gpa, notes.document_request, next.content_type, next.bytes);
    }

    /// Copies `bytes`. Without memory clients hear that the body has gone.
    pub fn keep(self: *Bodies, gpa: Allocator, request: u64, content_type: ?[]const u8, bytes: []const u8) void {
        if (self.entries.count() >= max_entries) self.dropFirst(gpa);
        const place = self.entries.getOrPut(gpa, request) catch return;
        if (place.found_existing) if (place.value_ptr.bytes) |old| {
            self.bytes -= old.len;
            gpa.free(old);
        };
        place.value_ptr.* = .{ .bytes = null, .is_text = false };
        if (bytes.len > max_bytes) return;
        const body = shown(gpa, content_type, bytes) catch return;
        const size = body.bytes.?.len;
        for (self.entries.values()) |*other| {
            if (self.bytes + size <= max_bytes) break;
            if (other.bytes) |old| {
                self.bytes -= old.len;
                gpa.free(old);
                other.bytes = null;
            }
        }
        // Text in UTF-8 can be longer than what came.
        if (self.bytes + size > max_bytes) return gpa.free(body.bytes.?);
        self.bytes += size;
        place.value_ptr.* = body;
    }

    fn dropFirst(self: *Bodies, gpa: Allocator) void {
        if (self.entries.values()[0].bytes) |old| {
            self.bytes -= old.len;
            gpa.free(old);
        }
        self.entries.orderedRemoveAt(0);
    }
};

/// As in Chrome, text comes as text, unless it is broken.
fn shown(gpa: Allocator, content_type: ?[]const u8, bytes: []const u8) !Bodies.Body {
    if (!isText(content_type orelse "")) return .{ .bytes = try gpa.dupe(u8, bytes), .is_text = false };
    const label = if (std.ascii.findIgnoreCase(content_type.?, "charset=")) |at| name: {
        const rest = content_type.?[at + "charset=".len ..];
        break :name std.mem.trim(u8, rest[0 .. std.mem.indexOfScalar(u8, rest, ';') orelse rest.len], " \t\"'");
    } else "utf-8";
    if (std.ascii.eqlIgnoreCase(label, "utf-8") or net.charset.named(label) == null) {
        return .{ .bytes = try gpa.dupe(u8, bytes), .is_text = std.unicode.utf8ValidateSlice(bytes) };
    }
    return .{ .bytes = try net.charset.toUtf8(gpa, bytes, net.charset.named(label).?), .is_text = true };
}

fn isText(content_type: []const u8) bool {
    const end = std.mem.indexOfScalar(u8, content_type, ';') orelse content_type.len;
    const essence = std.mem.trim(u8, content_type[0..end], " \t");
    if (std.ascii.startsWithIgnoreCase(essence, "text/")) return true;
    for ([_][]const u8{ "json", "xml", "javascript", "ecmascript" }) |ending| {
        if (std.ascii.endsWithIgnoreCase(essence, ending)) return true;
    }
    return false;
}

pub fn get(it: Request) ![]u8 {
    const devtools = it.engine.state.devtools;
    if (!devtools.network_enabled) return it.refuse("Network agent is not enabled");
    const name = it.string("requestId") orelse return it.invalid("requestId: a string is required");
    const body = devtools.bodies.entries.get(requestOf(name, devtools.loader_seq) orelse return it.refuse(unknown)) orelse return it.refuse(unknown);
    const bytes = body.bytes orelse return it.refuse("Request content was evicted from inspector cache");
    var w: json_rpc.JsonWriter = .init(it.allocator);
    defer w.deinit();
    try w.raw("{\"body\":");
    try if (body.is_text) w.string(bytes) else w.base64(bytes);
    try w.raw(if (body.is_text) ",\"base64Encoded\":false}" else ",\"base64Encoded\":true}");
    return json_rpc.formatResponse(it.allocator, it.id, w.buf.items);
}

const unknown = "No resource with given identifier found";

/// The number of the request that clients know by `name`.
fn requestOf(name: []const u8, document: u64) ?u64 {
    if (std.mem.cutPrefix(u8, name, "loader-")) |number| {
        return if ((std.fmt.parseInt(u64, number, 10) catch return null) == document) notes.document_request else null;
    }
    const number = std.fmt.parseInt(u64, std.mem.cutPrefix(u8, name, "req-") orelse return null, 10) catch return null;
    return if (number == notes.document_request) null else number;
}
