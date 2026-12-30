//! The messages of the DevTools protocol, as far as the server has to know them. The parameters stay
//! text, because only the page or the method that they are for can read them.

const std = @import("std");

const Allocator = std.mem.Allocator;

/// The name of a session, a target or a browser context.
pub const Id = [32]u8;

pub fn newId(io: std.Io) Id {
    var bytes: [16]u8 = undefined;
    io.random(&bytes);
    return std.fmt.bytesToHex(bytes, .upper);
}

pub const Code = enum(i32) {
    parse_error = -32700,
    invalid_request = -32600,
    method_not_found = -32601,
    invalid_params = -32602,
    server_error = -32000,
    session_not_found = -32001,
};

/// All of it points into the text.
pub const Message = struct {
    id: i64,
    method: []const u8,
    session: ?[]const u8 = null,
    /// A JSON object.
    params: []const u8 = "{}",

    pub const ParseError = error{ NotJson, NoId, NoMethod, InvalidSession, InvalidParams, OutOfMemory };

    pub fn parse(gpa: Allocator, text: []const u8) ParseError!Message {
        return parseText(gpa, text) catch |err| switch (err) {
            error.SyntaxError, error.UnexpectedEndOfInput, error.BufferUnderrun => error.NotJson,
            else => |other| other,
        };
    }

    fn parseText(gpa: Allocator, text: []const u8) !Message {
        var scanner: std.json.Scanner = .initCompleteInput(gpa, text);
        defer scanner.deinit();
        if (try scanner.next() != .object_begin) return error.NotJson;
        var id: ?i64 = null;
        var method: ?[]const u8 = null;
        var out: Message = .{ .id = 0, .method = "" };
        while (try scanner.peekNextTokenType() != .object_end) {
            const name = try plainString(&scanner) orelse "";
            const kind = try scanner.peekNextTokenType();
            const start = scanner.cursor;
            if (std.mem.eql(u8, name, "method")) {
                method = if (kind == .string) try plainString(&scanner) else return error.NoMethod;
                continue;
            }
            if (std.mem.eql(u8, name, "sessionId")) {
                out.session = if (kind == .string) try plainString(&scanner) orelse return error.InvalidSession else return error.InvalidSession;
                continue;
            }
            try scanner.skipValue();
            const value = text[start..scanner.cursor];
            if (std.mem.eql(u8, name, "id")) id = std.fmt.parseInt(i64, value, 10) catch null;
            if (std.mem.eql(u8, name, "params")) {
                if (kind != .object_begin) return error.InvalidParams;
                out.params = value;
            }
        }
        if (try scanner.next() != .object_end or try scanner.next() != .end_of_document) return error.NotJson;
        out.id = id orelse return error.NoId;
        out.method = method orelse return error.NoMethod;
        return out;
    }

    /// Null for one with escapes. No name of a method or a session has any.
    fn plainString(scanner: *std.json.Scanner) !?[]const u8 {
        var is_plain = true;
        while (true) switch (try scanner.next()) {
            .string => |text| return if (is_plain) text else null,
            else => is_plain = false,
        };
    }

    /// The same message with another number and without a session.
    pub fn renumbered(self: *const Message, gpa: Allocator, id: i64) ![]u8 {
        return std.fmt.allocPrint(gpa, "{{\"id\":{d},\"method\":\"{s}\",\"params\":{s}}}", .{ id, self.method, self.params });
    }
};

/// Who gets a message: the client itself or one of its sessions.
const To = ?*const Id;

pub fn answer(gpa: Allocator, to: To, id: i64, result: anytype) ![]u8 {
    var out: std.Io.Writer.Allocating = .init(gpa);
    errdefer out.deinit();
    const w = &out.writer;
    (write: {
        w.print("{{\"id\":{d},\"result\":", .{id}) catch |err| break :write err;
        std.json.Stringify.value(result, .{ .emit_null_optional_fields = false }, w) catch |err| break :write err;
        break :write end(w, to);
    }) catch return error.OutOfMemory;
    return out.toOwnedSlice();
}

pub fn failure(gpa: Allocator, to: To, id: ?i64, code: Code, text: []const u8) ![]u8 {
    var out: std.Io.Writer.Allocating = .init(gpa);
    errdefer out.deinit();
    const w = &out.writer;
    (write: {
        w.writeByte('{') catch |err| break :write err;
        if (id) |number| w.print("\"id\":{d},", .{number}) catch |err| break :write err;
        w.print("\"error\":{{\"code\":{d},\"message\":{f}}}", .{ @backingInt(code), std.json.fmt(text, .{}) }) catch |err| break :write err;
        break :write end(w, to);
    }) catch return error.OutOfMemory;
    return out.toOwnedSlice();
}

pub fn event(gpa: Allocator, to: To, method: []const u8, params: anytype) ![]u8 {
    var out: std.Io.Writer.Allocating = .init(gpa);
    errdefer out.deinit();
    const w = &out.writer;
    (write: {
        w.print("{{\"method\":\"{s}\",\"params\":", .{method}) catch |err| break :write err;
        std.json.Stringify.value(params, .{ .emit_null_optional_fields = false }, w) catch |err| break :write err;
        break :write end(w, to);
    }) catch return error.OutOfMemory;
    return out.toOwnedSlice();
}

fn end(w: *std.Io.Writer, to: To) std.Io.Writer.Error!void {
    if (to) |session| try w.print(",\"sessionId\":\"{s}\"", .{session});
    try w.writeByte('}');
}

/// The number that a text of a page answers, or null for an event.
pub fn numberOf(text: []const u8) ?i64 {
    const rest = std.mem.cutPrefix(u8, text, "{\"id\":") orelse return null;
    return std.fmt.parseInt(i64, rest[0 .. std.mem.indexOfScalar(u8, rest, ',') orelse return null], 10) catch null;
}

/// A snapshot, valid even after the entire session tree has gone. The caller
/// holds a client reference until delivery (the inbox, Passed or Owed).
pub const ReplyRoute = struct {
    client: *@import("client.zig").Client,
    session: ?Id,
    id: i64,

    pub fn result(route: ReplyRoute, value: anytype) void {
        route.client.sendMade(answer(route.client.gpa, if (route.session) |*name| name else null, route.id, value));
    }

    pub fn fail(route: ReplyRoute, code: Code, why: []const u8) void {
        route.client.sendMade(failure(route.client.gpa, if (route.session) |*name| name else null, route.id, code, why));
    }

    /// Transfer the engine's allocation. Only the prefix changes on the wire.
    pub fn relay(route: ReplyRoute, text: []u8) void {
        route.client.sendFrame(.{ .kind = .text, .bytes = text, .reply = .{ .id = route.id, .session = route.session } });
    }
};

/// Events can have many recipients. Each queue gets its own copy.
pub fn relayEvent(gpa: Allocator, to: To, text: []const u8) ![]u8 {
    const session = to orelse return gpa.dupe(u8, text);
    return std.mem.concat(gpa, u8, &.{ text[0 .. text.len - 1], ",\"sessionId\":\"", session, "\"}" });
}

/// Script can make texts that are not UTF-8.
pub fn printable(gpa: Allocator, text: []const u8) ![]u8 {
    if (std.unicode.utf8ValidateSlice(text)) return gpa.dupe(u8, text);
    return std.fmt.allocPrint(gpa, "{f}", .{std.unicode.fmtUtf8(text)});
}

test Message {
    const gpa = std.testing.allocator;
    const m: Message = try .parse(gpa, " {\"sessionId\" : \"AB\",\"extra\":[{\"id\":9}], \"params\" :{\"a\": [1, {}]} , \"method\":\"Page.enable\",\"id\": 12 } ");
    try std.testing.expectEqual(12, m.id);
    try std.testing.expectEqualStrings("Page.enable", m.method);
    try std.testing.expectEqualStrings("AB", m.session.?);
    try std.testing.expectEqualStrings("{\"a\": [1, {}]}", m.params);
    const other = try m.renumbered(gpa, 3);
    defer gpa.free(other);
    try std.testing.expectEqualStrings("{\"id\":3,\"method\":\"Page.enable\",\"params\":{\"a\": [1, {}]}}", other);

    for ([_]struct { []const u8, Message.ParseError }{
        .{ "", error.NotJson },
        .{ "[]", error.NotJson },
        .{ "{\"id\":1", error.NotJson },
        .{ "{\"id\":1,\"method\":\"A\"} {}", error.NotJson },
        .{ "{\"method\":\"A\"}", error.NoId },
        .{ "{\"id\":1.5,\"method\":\"A\"}", error.NoId },
        .{ "{\"id\":99999999999999999999,\"method\":\"A\"}", error.NoId },
        .{ "{\"id\":1}", error.NoMethod },
        .{ "{\"id\":1,\"method\":[]}", error.NoMethod },
        .{ "{\"id\":1,\"method\":\"\\u0041\"}", error.NoMethod },
        .{ "{\"id\":1,\"method\":\"A\",\"sessionId\":7}", error.InvalidSession },
        .{ "{\"id\":1,\"method\":\"A\",\"params\":[]}", error.InvalidParams },
    }) |case| try std.testing.expectError(case[1], Message.parse(gpa, case[0]));
}

test "relay transfers the engine allocation and rewrites only the outer id" {
    const gpa = std.testing.allocator;
    const client = try @import("client.zig").Client.create(gpa, std.testing.io, .{});
    defer client.release();
    const session: Id = @splat('S');
    const text = try gpa.dupe(u8, "{\"id\":41,\"result\":{\"id\":1}}");
    try std.testing.expectEqual(41, numberOf(text));
    const route: ReplyRoute = .{ .id = -7, .client = client, .session = session };
    route.relay(text);
    const frame = client.queue.items[0];
    try std.testing.expect(frame.bytes.ptr == text.ptr);
    var header: [96]u8 = undefined;
    const parts = frame.parts(&header);
    try std.testing.expectEqualStrings("{\"id\":-7,\"sessionId\":\"" ++ &session ++ "\"", parts[0]);
    try std.testing.expectEqualStrings(",\"result\":{\"id\":1}}", parts[1]);
}
