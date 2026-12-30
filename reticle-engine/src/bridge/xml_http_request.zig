//! `XMLHttpRequest`: the XMLHttpRequest Standard. `fetch/hosted.zig` sends the requests, and
//! `request_response.zig` says what an answer looks like to script.
//!
//! An answer is there as a whole, so there is one `progress` for each way.

const std = @import("std");
const dom_runtime_mod = @import("dom_runtime");
const js_mod = @import("js");
const Encoding = @import("net").charset.Encoding;
const bridge_mod = @import("../bridge.zig");
const event_object = @import("event_object.zig");
const hosted = @import("../fetch/hosted.zig");
const loads_mod = @import("../engine/loads.zig");
const documents = @import("documents.zig");
const members = @import("members.zig");
const plain_target = @import("plain_target.zig");
const request_body = @import("request_body.zig");
const request_response = @import("request_response.zig");
const security_mod = @import("../security.zig");
const storage_mod = @import("storage");

const Bridge = bridge_mod.Bridge;
const Call = members.Call;
const Interface = @import("interface_names.zig").Interface;
const JsObject = js_mod.value.JsObject;
const JsString = js_mod.value.JsString;
const Value = js_mod.Value;
const accessor = members.accessor;
const getter = members.getter;
const method = members.method;
const record = js_mod.url.record;

pub const ReadyState = enum(u8) { unsent, opened, headers_received, loading, done };

pub const State = struct {
    listeners: plain_target.List = .empty,
    upload: ?*JsObject = null,
    ready: ReadyState = .unsent,
    is_async: bool = true,
    /// "send() flag".
    is_sent: bool = false,
    is_upload_over: bool = true,
    sent_bytes: usize = 0,
    /// Whether somebody listened to the upload when it began.
    has_upload_listeners: bool = false,
    with_credentials: bool = false,
    timeout: u32 = 0,
    sent_ms: u64 = 0,
    /// Another one after each `open` and `abort`, so that what was under way sees that it is over.
    round: u32 = 0,
    method: ?*JsString = null,
    url: ?*JsString = null,
    /// Of the page, by names in lower case.
    headers: ?*JsObject = null,
    /// What `overrideMimeType` said.
    mime_type: ?*JsString = null,
    response_type: request_response.Type = .default,
    response: request_response.Response = .{},

    fn endMs(self: *const State) u64 {
        return if (self.timeout == 0) std.math.maxInt(u64) else self.sent_ms +| self.timeout;
    }
};

const Requests = js_mod.internal.Slot(State, "XMLHttpRequest");
const Uploads = js_mod.internal.Slot(struct { listeners: plain_target.List = .empty }, "XMLHttpRequestUpload");

const states: []const members.Member = &.{
    members.constant("UNSENT", 0),
    members.constant("OPENED", 1),
    members.constant("HEADERS_RECEIVED", 2),
    members.constant("LOADING", 3),
    members.constant("DONE", 4),
};
pub const constants = states;

pub const event_target: []const members.Member = &.{
    handler("onloadstart"),
    handler("onprogress"),
    handler("onabort"),
    handler("onerror"),
    handler("onload"),
    handler("ontimeout"),
    handler("onloadend"),
};

pub const request: []const members.Member = &[_]members.Member{
    handler("onreadystatechange"),
    getter("readyState", readyState),
    accessor("timeout", timeout, setTimeout),
    accessor("withCredentials", withCredentials, setWithCredentials),
    getter("upload", upload),
    getter("responseURL", request_response.url),
    getter("status", request_response.status),
    getter("statusText", request_response.statusText),
    accessor("responseType", request_response.responseType, setResponseType),
    getter("response", request_response.response),
    getter("responseText", request_response.responseText),
    getter("responseXML", request_response.responseXml),
} ++ states ++ &[_]members.Member{
    method("abort", 0, abort),
    method("getAllResponseHeaders", 0, request_response.getAllResponseHeaders),
    method("getResponseHeader", 1, request_response.getResponseHeader),
    method("open", 2, open),
    method("overrideMimeType", 1, overrideMimeType),
    method("send", 0, send),
    method("setRequestHeader", 2, setRequestHeader),
};

pub fn construct(bridge: *Bridge, proto: *JsObject) !Value {
    return try Requests.create(&bridge.js.inner, proto, .{});
}

/// Whether `val` is one of these objects and has the members of `interface`.
pub fn isOf(val: Value, comptime interface: Interface) bool {
    return switch (interface) {
        .XMLHttpRequest => Requests.of(val) != null,
        .XMLHttpRequestUpload => Uploads.of(val) != null,
        else => listenersOf(val) != null,
    };
}

pub fn listenersOf(val: Value) ?*plain_target.List {
    if (Requests.of(val)) |state| return &state.listeners;
    return if (Uploads.of(val)) |state| &state.listeners else null;
}

/// The request of a call, which `members.zig` has checked.
pub fn stateOf(it: *const Call) *State {
    return Requests.of(it.this).?;
}

fn handler(comptime name: []const u8) members.Member {
    const type_name = name["on".len..];
    return accessor(name, struct {
        fn get(it: *Call) anyerror!Value {
            return plain_target.handlerOf(listenersOf(it.this).?, type_name);
        }
    }.get, struct {
        fn set(it: *Call) anyerror!Value {
            const given = it.arg(0);
            try plain_target.setHandler(it.bridge, listenersOf(it.this).?, type_name, if (event_object.isObject(given)) given else .null_val);
            return .undefined;
        }
    }.set);
}

fn readyState(it: *Call) !Value {
    return members.number(@backingInt(stateOf(it).ready));
}

fn timeout(it: *Call) !Value {
    return members.number(stateOf(it).timeout);
}

fn setTimeout(it: *Call) !Value {
    const given = try it.index(0);
    const state = stateOf(it);
    if (!state.is_async) return it.fail("InvalidAccessError", "Timeouts cannot be set for synchronous requests made from a document.", .{});
    state.timeout = given;
    if (it.bridge.fetch_host) |*host| hosted.setEnd(host, it.object(), state.endMs());
    return .undefined;
}

fn withCredentials(it: *Call) !Value {
    return members.boolean(stateOf(it).with_credentials);
}

fn setWithCredentials(it: *Call) !Value {
    const state = stateOf(it);
    if (@backingInt(state.ready) > @backingInt(ReadyState.opened) or state.is_sent) {
        return it.fail("InvalidStateError", "The value may only be set if the object's state is UNSENT or OPENED.", .{});
    }
    state.with_credentials = it.arg(0).isTruthy();
    return .undefined;
}

fn upload(it: *Call) !Value {
    const state = stateOf(it);
    if (state.upload == null) state.upload = (try Uploads.create(it.vm, try it.bridge.interfacePrototype(.XMLHttpRequestUpload), .{})).object;
    return .{ .object = state.upload.? };
}

fn setResponseType(it: *Call) !Value {
    const wanted = request_response.Type.parse(try it.text(0));
    const state = stateOf(it);
    if (wanted == null) return .undefined;
    if (@backingInt(state.ready) >= @backingInt(ReadyState.loading)) return it.fail("InvalidStateError", "The response type cannot be set if the object's state is LOADING or DONE.", .{});
    if (!state.is_async) return it.fail("InvalidAccessError", "The response type cannot be changed for synchronous requests made from a document.", .{});
    state.response_type = wanted.?;
    return .undefined;
}

fn overrideMimeType(it: *Call) !Value {
    const text = try it.vm.valueToString(it.arg(0));
    const state = stateOf(it);
    if (@backingInt(state.ready) >= @backingInt(ReadyState.loading)) return it.fail("InvalidStateError", "MimeType cannot be overridden when the state is LOADING or DONE.", .{});
    try it.vm.chargeText(text.bytes.len);
    state.mime_type = text;
    return .undefined;
}

/// A `ByteString`: text whose characters are all below U+0100.
fn byteString(it: *Call, i: usize) !*JsString {
    const text = try it.vm.valueToString(it.arg(i));
    try it.vm.chargeText(text.bytes.len);
    var rest = text.bytes;
    while (rest.len > 0) {
        if (rest[0] > 0xc3) return it.fail("TypeError", "String contains non ISO-8859-1 code point.", .{});
        rest = rest[if (rest[0] < 0x80) 1 else 2..];
    }
    return text;
}

const detached = "The document of the request is no longer shown.";

fn open(it: *Call) !Value {
    const vm = it.vm;
    const given = try byteString(it, 0);
    const address = try vm.toUsvString(it.arg(1));
    const is_async = it.args.len < 3 or it.args[2].isTruthy();
    const names = [2]?*JsString{ try nameArgument(it, 3), try nameArgument(it, 4) };

    if (it.dom().is_closed) return it.fail("InvalidStateError", detached, .{});
    if (!hosted.isToken(given.bytes)) return it.fail("SyntaxError", "'{s}' is not a valid HTTP method.", .{given.bytes});
    if (!hosted.isMethod(given.bytes)) return it.fail("SecurityError", "'{s}' HTTP method is unsupported.", .{given.bytes});
    var arena_state: std.heap.ArenaAllocator = .init(it.bridge.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const base = try documents.baseOf(it.bridge, it.dom().root);
    defer it.bridge.allocator.free(base);
    try vm.chargeElements(loads_mod.encodingCost(address.bytes, it.bridge.encoding));
    try vm.chargeElements(loads_mod.address_cost + address.bytes.len +| 64 *| @min(address.bytes.len, 1024));
    const url = try addressOf(arena, address.bytes, base, names, it.bridge.encoding) orelse return it.fail("SyntaxError", "Invalid URL", .{});
    const state = stateOf(it);
    if (!is_async) {
        if (state.timeout != 0) return it.fail("InvalidAccessError", "Synchronous requests must not set a timeout.", .{});
        if (state.response_type != .default) return it.fail("InvalidAccessError", "Synchronous requests from a document must not set a response type.", .{});
    }
    const own_method = try vm.heap.newString(try usualMethod(arena, given.bytes));
    const own_url = try vm.heap.newString(url);
    const own_headers = try vm.heap.newObject(null);

    try stop(it.bridge, it.object());
    state.is_sent = false;
    state.is_upload_over = false;
    state.is_async = is_async;
    state.method = own_method;
    state.url = own_url;
    state.headers = own_headers;
    state.response = .{};
    if (state.ready != .opened) {
        state.ready = .opened;
        try fireChange(it.bridge, it.object());
    }
    return .undefined;
}

fn nameArgument(it: *Call, i: usize) !?*JsString {
    return if (it.arg(i).isNullish()) null else try it.vm.toUsvString(it.arg(i));
}

/// Null when it is none.
fn addressOf(arena: std.mem.Allocator, text: []const u8, base: []const u8, names: [2]?*JsString, encoding: Encoding) !?[]const u8 {
    const from: ?record.Record = record.parse(arena, base, null) catch |err| if (err == error.OutOfMemory) return err else null;
    var url = record.parse(arena, text, if (from) |*known| known else null) catch |err| return if (err == error.OutOfMemory) err else null;
    if (loads_mod.hasOwnQuery(url.scheme)) if (try loads_mod.withEncodedQuery(arena, text, encoding)) |written| {
        url = record.parse(arena, written, if (from) |*known| known else null) catch |err| return if (err == error.OutOfMemory) err else null;
    };
    if (names[0]) |name| try url.set(arena, .username, name.bytes);
    if (names[1]) |name| try url.set(arena, .password, name.bytes);
    return try url.href(arena);
}

/// These are known in any case.
fn usualMethod(arena: std.mem.Allocator, given: []const u8) ![]const u8 {
    for ([_][]const u8{ "DELETE", "GET", "HEAD", "OPTIONS", "POST", "PUT" }) |known| if (std.ascii.eqlIgnoreCase(known, given)) return known;
    return try arena.dupe(u8, given);
}

/// Ends what goes on. Nobody hears of it.
fn stop(bridge: *Bridge, obj: *JsObject) !void {
    Requests.of(.{ .object = obj }).?.round +%= 1;
    if (bridge.fetch_host) |*host| try hosted.drop(host, obj);
}

fn setRequestHeader(it: *Call) !Value {
    const vm = it.vm;
    const name = try byteString(it, 0);
    const value = try byteString(it, 1);
    const state = stateOf(it);
    if (state.ready != .opened or state.is_sent) return it.fail("InvalidStateError", "The object's state must be OPENED.", .{});
    const text = std.mem.trim(u8, value.bytes, " \t\r\n");
    if (!hosted.isToken(name.bytes)) return it.fail("SyntaxError", "'{s}' is not a valid HTTP header field name.", .{name.bytes});
    if (std.mem.indexOfAny(u8, text, "\r\n\x00") != null) return it.fail("SyntaxError", "'{s}' is not a valid HTTP header field value.", .{text});
    const allocator = it.bridge.allocator;
    const lower = try std.ascii.allocLowerString(allocator, name.bytes);
    defer allocator.free(lower);
    if (hosted.isForbidden(lower)) return .undefined;

    const headers = state.headers.?;
    const known = headers.getOwn(lower);
    try vm.chargeElements(headers.props.items.len);
    if (known) |before| {
        try vm.chargeBytes(before.string.bytes.len +| text.len);
        const both = try std.mem.concat(allocator, u8, &.{ before.string.bytes, ", ", text });
        defer allocator.free(both);
        try headers.set(vm.heap.alloc(), lower, .{ .string = try vm.heap.newString(both) });
    } else {
        try headers.set(vm.heap.alloc(), lower, .{ .string = try vm.heap.newString(text) });
    }
    return .undefined;
}

fn send(it: *Call) !Value {
    const bridge = it.bridge;
    const vm = it.vm;
    const allocator = bridge.allocator;
    const obj = it.object();
    const state = stateOf(it);
    if (state.ready != .opened or state.is_sent) return it.fail("InvalidStateError", "The object's state must be OPENED.", .{});
    const is_reading = std.mem.eql(u8, state.method.?.bytes, "GET") or std.mem.eql(u8, state.method.?.bytes, "HEAD");
    if (it.dom().is_closed) return it.fail("InvalidStateError", detached, .{});
    if (bridge.fetch_host == null) return it.fail("NotSupportedError", "The scripts of an isolated world have no requests.", .{});
    const round = state.round;
    var body: request_body.Body = if (is_reading or it.arg(0).isNullish()) .{} else try .of(bridge, it.arg(0));
    defer body.deinit(allocator);
    // To make text of it can have run script.
    if (state.round != round or state.is_sent) return it.fail("InvalidStateError", "The object's state must be OPENED.", .{});
    try body.nameType(vm, allocator, state.headers.?);

    const listeners = if (state.upload) |known| Uploads.of(.{ .object = known }).?.listeners.items.len else 0;
    state.is_upload_over = body.bytes.len == 0;
    state.sent_bytes = body.bytes.len;
    state.has_upload_listeners = listeners > 0;
    state.is_sent = true;
    state.sent_ms = bridge.timers.nowMs();
    const own = .{obj};
    const hold = vm.hold(&own);
    vm.holds = &hold;
    defer vm.holds = hold.outer;
    if (!state.is_async) return sendAndWait(it, state, body.bytes);

    try fireProgress(bridge, obj, "loadstart", .{});
    if (state.round == round and !state.is_upload_over and state.has_upload_listeners) {
        try fireProgress(bridge, state.upload.?, "loadstart", .{ .total = body.bytes.len });
    }
    if (state.round != round or !state.is_sent) return .undefined;
    const host = if (bridge.fetch_host) |*known| known else return .undefined;
    var headers: Headers = .empty;
    defer headers.deinit(allocator);
    try hosted.begin(host, try wantedOf(bridge, obj, state, body.bytes, &headers));
    return .undefined;
}

const Headers = std.ArrayList(storage_mod.policy.HeaderPair);

/// The request as the network gets it, after the policies of the page were asked.
fn wantedOf(bridge: *Bridge, obj: *JsObject, state: *const State, body: []const u8, headers: *Headers) !hosted.Wanted {
    const host = &bridge.fetch_host.?;
    for (state.headers.?.props.items) |*own| try headers.append(bridge.allocator, .{ .name = own.key, .value = own.val.string.bytes });
    const url = state.url.?.bytes;
    const request_id = host.devtools.nextRequestId();
    const shown = try bridge.allocator.alloc(@import("../devtools.zig").NetworkHeader, headers.items.len);
    defer bridge.allocator.free(shown);
    for (headers.items, shown) |from, *to| to.* = .{ .name = from.name, .value = from.value };
    const method_name = state.method.?.bytes;
    const is_told = state.is_async or std.mem.startsWith(u8, url, "data:") or host.fetch_state.findRoute(url, method_name) != null;
    if (is_told) try host.devtools.noteSent(host.epoch_s.*, host.timers.now_ms, .{
        .id = request_id,
        .place = host.place.*,
        .document_url = host.current_url.*,
        .url = url,
        .method = method_name,
        .kind = "XHR",
        .headers = shown,
        .body = body,
    });
    return .{
        .request_id = request_id,
        .is_told = is_told,
        .waiter = .{ .request = obj },
        .is_refused = !try isAllowed(bridge, url),
        .needs_preflight = state.has_upload_listeners and !state.is_upload_over,
        .end_ms = state.endMs(),
        .url = url,
        .method = method_name,
        .headers = headers.items,
        .body = body,
        .mode = .cors,
        .credentials = if (state.with_credentials) .include else .same_origin,
    };
}

fn isAllowed(bridge: *Bridge, url: []const u8) !bool {
    const host = &bridge.fetch_host.?;
    const is_data = std.mem.startsWith(u8, url, "data:");
    if (!is_data) security_mod.checkUrl(host.allocator, host.ssrf_mode.*, url) catch |err| switch (err) {
        error.OutOfMemory => return err,
        error.SsrfBlocked => {
            try host.devtools.noteSsrfBlock(host.epoch_s.*, host.timers.now_ms, url);
            return false;
        },
        error.InvalidUrl => return false,
    };
    const csp = if (host.csp.*) |*list| list else return true;
    if (try csp.enforce(.connect_src, host.current_origin, url, null, null)) return true;
    try host.devtools.noteCspViolation(host.epoch_s.*, host.timers.now_ms, .connect_src, url);
    return false;
}

/// Nothing else of the page happens before the answer.
fn sendAndWait(it: *Call, state: *State, body: []const u8) !Value {
    const bridge = it.bridge;
    const allocator = bridge.allocator;
    const round = state.round;
    const host = if (bridge.fetch_host) |*known| known else return .undefined;
    var headers: Headers = .empty;
    defer headers.deinit(allocator);
    var shown: std.ArrayList(@import("../fetch/state.zig").OwnedHeader) = .empty;
    defer shown.deinit(allocator);
    var asked: hosted.Open = undefined;
    const how = try hosted.runNow(host, try wantedOf(bridge, it.object(), state, body, &headers), &asked, &shown);
    defer asked.deinit(allocator);
    state.is_upload_over = true;
    state.is_sent = false;
    state.ready = .done;
    const response: ?request_response.Response = if (how != .answer) null else request_response.Response.of(bridge, how.answer) catch |err| switch (err) {
        error.ArrayBufferLimitExceeded, error.StringLimitExceeded => null,
        else => return err,
    };
    state.response = response orelse {
        state.response = .{};
        return it.fail("NetworkError", "Failed to load '{s}'.", .{state.url.?.bytes});
    };
    const progress = state.response.progress();
    try fireChange(bridge, it.object());
    if (state.round == round) try fireProgress(bridge, it.object(), "load", progress);
    if (state.round == round) try fireProgress(bridge, it.object(), "loadend", progress);
    return .undefined;
}

/// `hosted.zig` calls it when what was asked for is over, as a task of its own.
pub fn end(ctx: ?*anyopaque, obj: *JsObject, how: hosted.End) anyerror!void {
    const bridge: *Bridge = @ptrCast(@alignCast(ctx.?));
    const vm = &bridge.js.inner;
    const own = .{obj};
    const hold = vm.hold(&own);
    vm.holds = &hold;
    defer vm.holds = hold.outer;
    const state = Requests.of(.{ .object = obj }).?;
    switch (how) {
        .failed => try fail(bridge, obj, state, "error"),
        .timed_out => try fail(bridge, obj, state, "timeout"),
        .answer => |answer| try succeed(bridge, obj, state, answer),
    }
}

fn succeed(bridge: *Bridge, obj: *JsObject, state: *State, answer: hosted.Shown) !void {
    const round = state.round;
    const response = request_response.Response.of(bridge, answer) catch |err| switch (err) {
        // It is too large, or the page keeps too many others.
        error.ArrayBufferLimitExceeded, error.StringLimitExceeded => return fail(bridge, obj, state, "error"),
        else => return err,
    };
    const held = .{response};
    const vm = &bridge.js.inner;
    const hold = vm.hold(&held);
    vm.holds = &hold;
    defer vm.holds = hold.outer;
    if (!state.is_upload_over) {
        state.is_upload_over = true;
        const all: Progress = .{ .loaded = state.sent_bytes, .total = state.sent_bytes };
        if (state.has_upload_listeners) for ([_][]const u8{ "progress", "load", "loadend" }) |type_name| {
            try fireProgress(bridge, state.upload.?, type_name, all);
            if (state.round != round) return;
        };
    }
    state.response = response;
    state.ready = .headers_received;
    try fireChange(bridge, obj);
    if (state.round != round) return;
    if (answer.body.len > 0) {
        state.ready = .loading;
        try fireChange(bridge, obj);
        if (state.round != round) return;
    }
    const progress = state.response.progress();
    try fireProgress(bridge, obj, "progress", progress);
    if (state.round != round) return;
    state.ready = .done;
    state.is_sent = false;
    try fireChange(bridge, obj);
    if (state.round == round) try fireProgress(bridge, obj, "load", progress);
    if (state.round == round) try fireProgress(bridge, obj, "loadend", progress);
}

/// "Request error steps" with an event called `type_name`.
fn fail(bridge: *Bridge, obj: *JsObject, state: *State, type_name: []const u8) !void {
    const round = state.round;
    state.ready = .done;
    state.is_sent = false;
    state.response = .{};
    try fireChange(bridge, obj);
    if (state.round != round) return;
    if (!state.is_upload_over) {
        state.is_upload_over = true;
        if (state.has_upload_listeners) for ([_][]const u8{ type_name, "loadend" }) |own| {
            try fireProgress(bridge, state.upload.?, own, .{});
            if (state.round != round) return;
        };
    }
    try fireProgress(bridge, obj, type_name, .{});
    if (state.round == round) try fireProgress(bridge, obj, "loadend", .{});
}

fn abort(it: *Call) !Value {
    const obj = it.object();
    const state = stateOf(it);
    try stop(it.bridge, obj);
    const round = state.round;
    const is_under_way = switch (state.ready) {
        .opened => state.is_sent,
        .headers_received, .loading => true,
        .unsent, .done => false,
    };
    if (is_under_way) try fail(it.bridge, obj, state, "abort");
    if (state.round == round and state.ready == .done) {
        state.ready = .unsent;
        state.response = .{};
    }
    return .undefined;
}

pub const Progress = struct { loaded: usize = 0, total: usize = 0 };

fn fireChange(bridge: *Bridge, obj: *JsObject) !void {
    try fire(bridge, obj, "readystatechange", .Event, .{});
}

fn fireProgress(bridge: *Bridge, target: *JsObject, type_name: []const u8, progress: Progress) !void {
    try fire(bridge, target, type_name, .ProgressEvent, progress);
}

fn fire(bridge: *Bridge, target: *JsObject, type_name: []const u8, class: Interface, progress: Progress) !void {
    const list = listenersOf(.{ .object = target }).?;
    if (list.items.len == 0) return;
    const vm = &bridge.js.inner;
    const obj = try event_object.newOf(bridge, class);
    const held = .{ target, obj };
    const hold = vm.hold(&held);
    vm.holds = &hold;
    defer vm.holds = hold.outer;
    const state = event_object.stateOf(obj);
    state.is_new = false;
    state.type_name = try bridge.internString(type_name);
    state.target = .{ .object = target };
    if (progress.loaded > 0) try state.setField(vm, "loaded", members.number(progress.loaded));
    if (progress.total > 0) {
        try state.setField(vm, "lengthComputable", members.boolean(true));
        try state.setField(vm, "total", members.number(progress.total));
    }
    var event: dom_runtime_mod.Event = .{ .type_name = type_name, .bubbles = false, .cancelable = false, .is_trusted = true, .script_object = obj };
    try plain_target.dispatch(bridge, list, .{ .object = target }, obj, &event);
}
