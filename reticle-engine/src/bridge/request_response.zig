//! What an `XMLHttpRequest` shows of its answer.

const std = @import("std");
const dom_runtime_mod = @import("dom_runtime");
const js_mod = @import("js");
const net_mod = @import("net");
const bridge_mod = @import("../bridge.zig");
const body_mod = @import("../fetch/body.zig");
const documents = @import("documents.zig");
const hosted = @import("../fetch/hosted.zig");
const members = @import("members.zig");
const xml = @import("xml.zig");
const xml_http_request = @import("xml_http_request.zig");

const Allocator = std.mem.Allocator;
const Bridge = bridge_mod.Bridge;
const Call = members.Call;
const DocumentType = dom_runtime_mod.documents.Type;
const Encoding = net_mod.charset.Encoding;
const JsObject = js_mod.value.JsObject;
const JsString = js_mod.value.JsString;
const MimeType = net_mod.mime_type.MimeType;
const Value = js_mod.Value;
const stateOf = xml_http_request.stateOf;

/// `responseType`.
pub const Type = enum {
    default,
    arraybuffer,
    blob,
    document,
    json,
    text,

    pub fn parse(given: []const u8) ?Type {
        if (given.len == 0) return .default;
        const known = std.meta.stringToEnum(Type, given) orelse return null;
        return if (known == .default) null else known;
    }
};

/// Without anything it is what a failed request leaves.
pub const Response = struct {
    status: u16 = 0,
    status_text: ?*JsString = null,
    url: ?*JsString = null,
    /// By names in lower case.
    headers: ?*JsObject = null,
    /// Text, or an ArrayBuffer that script never gets.
    body: Value = .null_val,
    text: ?*JsString = null,
    /// What `response` or `responseXML` gave first.
    made: Value = .undefined,

    pub fn of(bridge: *Bridge, answer: hosted.Shown) !Response {
        const vm = &bridge.js.inner;
        const heap = &vm.heap;
        const headers = try heap.newObject(null);
        for (answer.headers) |*own| {
            const name = try std.ascii.allocLowerString(bridge.allocator, own.name);
            defer bridge.allocator.free(name);
            const value = std.mem.trim(u8, own.value, " \t\r\n");
            try vm.chargeElements(headers.props.items.len);
            if (headers.getOwn(name)) |before| {
                const both = try std.mem.concat(bridge.allocator, u8, &.{ before.string.bytes, ", ", value });
                defer bridge.allocator.free(both);
                try vm.chargeBytes(both.len);
                try headers.set(heap.alloc(), name, .{ .string = try textOf(vm, both) });
            } else {
                try headers.set(heap.alloc(), name, .{ .string = try textOf(vm, value) });
            }
        }
        try vm.chargeBytes(answer.body.len);
        const end = std.mem.indexOfScalar(u8, answer.url, '#') orelse answer.url.len;
        return .{
            .status = answer.status,
            .status_text = try textOf(vm, answer.status_text),
            .url = try heap.newString(answer.url[0..end]),
            .headers = headers,
            .body = try body_mod.makeBody(vm, answer.body),
        };
    }

    fn bytes(self: *const Response) []const u8 {
        return switch (self.body) {
            .array_buffer => |buffer| buffer.bytes,
            .string => |text| text.bytes,
            else => "",
        };
    }

    fn header(self: *const Response, name: []const u8) ?[]const u8 {
        return ((self.headers orelse return null).getOwn(name) orelse return null).string.bytes;
    }

    /// The length is known when the server says it of the bytes as script gets them.
    pub fn progress(self: *const Response) xml_http_request.Progress {
        const loaded = self.bytes().len;
        if (self.url) |own| if (std.mem.startsWith(u8, own.bytes, "data:")) return .{ .loaded = loaded, .total = loaded };
        const said = self.header("content-length") orelse return .{ .loaded = loaded };
        if (self.header("content-encoding") != null) return .{ .loaded = loaded };
        return .{ .loaded = loaded, .total = std.fmt.parseInt(usize, said, 10) catch 0 };
    }
};

/// Bytes of a header, each of which is a character.
fn textOf(vm: *js_mod.vm.Vm, raw: []const u8) !*JsString {
    for (raw) |c| {
        if (c >= 0x80) break;
    } else return try vm.heap.newString(raw);
    var out: std.ArrayList(u8) = try .initCapacity(vm.backing, 2 * raw.len);
    defer out.deinit(vm.backing);
    for (raw) |c| {
        if (c < 0x80) out.appendAssumeCapacity(c) else out.appendSliceAssumeCapacity(&.{ 0xc0 | (c >> 6), 0x80 | (c & 0x3f) });
    }
    return try vm.heap.newString(out.items);
}

pub fn status(it: *Call) !Value {
    return members.number(stateOf(it).response.status);
}

pub fn statusText(it: *Call) !Value {
    return if (stateOf(it).response.status_text) |text| .{ .string = text } else try it.shared("");
}

pub fn url(it: *Call) !Value {
    return if (stateOf(it).response.url) |text| .{ .string = text } else try it.shared("");
}

pub fn responseType(it: *Call) !Value {
    const wanted = stateOf(it).response_type;
    return try it.shared(if (wanted == .default) "" else @tagName(wanted));
}

pub fn getResponseHeader(it: *Call) !Value {
    const name = try it.text(0);
    const headers = stateOf(it).response.headers orelse return .null_val;
    const lower = try std.ascii.allocLowerString(it.bridge.allocator, name);
    defer it.bridge.allocator.free(lower);
    try it.vm.chargeElements(headers.props.items.len);
    return headers.getOwn(lower) orelse .null_val;
}

pub fn getAllResponseHeaders(it: *Call) !Value {
    const headers = stateOf(it).response.headers orelse return try it.shared("");
    const allocator = it.bridge.allocator;
    const sorted = try allocator.dupe(js_mod.value.StoredProperty, headers.props.items);
    defer allocator.free(sorted);
    try it.vm.chargeElements(8 * sorted.len);
    // In the order that the names have in capital letters.
    std.sort.block(js_mod.value.StoredProperty, sorted, {}, struct {
        fn isBefore(_: void, a: js_mod.value.StoredProperty, b: js_mod.value.StoredProperty) bool {
            const shared = @min(a.key.len, b.key.len);
            for (a.key[0..shared], b.key[0..shared]) |x, y| if (x != y) return std.ascii.toUpper(x) < std.ascii.toUpper(y);
            return a.key.len < b.key.len;
        }
    }.isBefore);
    var out: std.ArrayList(u8) = .empty;
    defer out.deinit(allocator);
    for (sorted) |*own| {
        try it.vm.chargeBytes(own.key.len + own.val.string.bytes.len);
        try out.print(allocator, "{s}: {s}\r\n", .{ own.key, own.val.string.bytes });
    }
    return try it.string(out.items);
}

pub fn responseText(it: *Call) !Value {
    const state = stateOf(it);
    if (state.response_type != .default and state.response_type != .text) {
        return it.fail("InvalidStateError", "The value is only accessible if the object's 'responseType' is '' or 'text' (was '{s}').", .{@tagName(state.response_type)});
    }
    if (@backingInt(state.ready) < @backingInt(xml_http_request.ReadyState.loading)) return try it.shared("");
    const answer = &state.response;
    if (answer.text == null) answer.text = try decode(it, state, .utf8);
    return .{ .string = answer.text.? };
}

pub fn response(it: *Call) !Value {
    const state = stateOf(it);
    if (state.response_type == .default or state.response_type == .text) return try responseText(it);
    const answer = &state.response;
    if (state.ready != .done or answer.body == .null_val) return .null_val;
    if (answer.made != .undefined) return answer.made;
    answer.made = switch (state.response_type) {
        .arraybuffer => try body_mod.newBuffer(it.vm, answer.bytes()),
        .json => try parseJson(it, answer.bytes()),
        .document => try parseDocument(it, state),
        // There is no `Blob` yet.
        .blob => .null_val,
        .default, .text => unreachable,
    };
    return answer.made;
}

pub fn responseXml(it: *Call) !Value {
    const state = stateOf(it);
    if (state.response_type != .default and state.response_type != .document) {
        return it.fail("InvalidStateError", "The value is only accessible if the object's 'responseType' is '' or 'document' (was '{s}').", .{@tagName(state.response_type)});
    }
    const answer = &state.response;
    if (state.ready != .done or answer.body == .null_val) return .null_val;
    if (answer.made == .undefined) answer.made = try parseDocument(it, state);
    return answer.made;
}

/// What it cannot read is null.
fn parseJson(it: *Call, bytes: []const u8) !Value {
    const vm = it.vm;
    const text = try vm.decodeUtf8(std.mem.cutPrefix(u8, bytes, "\xef\xbb\xbf") orelse bytes);
    return js_mod.json.parseText(vm, text) catch |err| {
        if (err != error.JsException) return err;
        vm.thrown = null;
        return .null_val;
    };
}

fn parseDocument(it: *Call, state: *xml_http_request.State) !Value {
    var arena: std.heap.ArenaAllocator = .init(it.bridge.allocator);
    defer arena.deinit();
    const answer = &state.response;
    const kind = try finalType(it, arena.allocator(), state);
    if (answer.bytes().len == 0) return .null_val;
    // Documents have the fragment that was asked for.
    const asked = state.url.?.bytes;
    const fragment = asked[std.mem.indexOfScalar(u8, asked, '#') orelse asked.len ..];
    try it.vm.chargeBytes(answer.url.?.bytes.len +| asked.len);
    const address = try std.mem.concat(arena.allocator(), u8, &.{ answer.url.?.bytes, fragment });
    const of_document: DocumentType = .ofContentType(kind.essence);
    if (of_document != .html) {
        const text = try decode(it, state, net_mod.charset.ofXmlDeclaration(answer.bytes()) orelse .utf8);
        return try xml.parseAnswer(it, text.bytes, .{ .type = of_document, .mime = kind.essence, .url = address });
    }
    if (state.response_type == .default or !kind.is("text/html")) return .null_val;
    const text = try decode(it, state, net_mod.charset.detect(answer.bytes(), kind.get("charset"), .utf8));
    return try documents.parse(it, text.bytes, address, false);
}

/// The page can say something else than the server. Without either it is XML.
fn finalType(it: *Call, arena: Allocator, state: *const xml_http_request.State) !MimeType {
    if (state.mime_type) |said| {
        try it.vm.chargeText(said.bytes.len);
        return try net_mod.mime_type.parse(arena, said.bytes) orelse .{ .essence = "application/octet-stream" };
    }
    const said = state.response.header("content-type") orelse return .{ .essence = "text/xml" };
    try it.vm.chargeText(said.len);
    return try net_mod.mime_type.parse(arena, said) orelse .{ .essence = "text/xml" };
}

/// The answer as text. `usual` is for one without a byte order mark or an encoding that is known.
fn decode(it: *Call, state: *const xml_http_request.State, usual: Encoding) !*JsString {
    const allocator = it.bridge.allocator;
    const bytes = state.response.bytes();
    const encoding = net_mod.charset.ofMark(bytes) orelse named: {
        var arena: std.heap.ArenaAllocator = .init(allocator);
        defer arena.deinit();
        const kind = try finalType(it, arena.allocator(), state);
        const said = kind.get("charset") orelse if (state.mime_type != null) try ofServer(arena.allocator(), state) else null;
        break :named if (said) |name| net_mod.charset.named(name) orelse usual else usual;
    };
    if (encoding == .utf8) return try it.vm.decodeUtf8(std.mem.cutPrefix(u8, bytes, "\xef\xbb\xbf") orelse bytes);
    try it.vm.chargeText(8 *| bytes.len);
    const text = try net_mod.charset.toUtf8(allocator, bytes, encoding);
    defer allocator.free(text);
    return try it.vm.heap.newString(text);
}

fn ofServer(arena: Allocator, state: *const xml_http_request.State) !?[]const u8 {
    const kind = try net_mod.mime_type.parse(arena, state.response.header("content-type") orelse return null) orelse return null;
    return kind.get("charset");
}
