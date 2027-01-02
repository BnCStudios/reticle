//! `location`. Script can neither replace its members nor take them to another object.

const std = @import("std");
const net_mod = @import("net");
const js_mod = @import("js");
const bridge_mod = @import("../bridge.zig");
const cross_origin = @import("cross_origin.zig");
const documents = @import("documents.zig");
const loads_mod = @import("../engine/loads.zig");
const members = @import("members.zig");
const shared = @import("shared.zig");

const Origin = @import("storage").Origin;
const Value = js_mod.Value;
const Bridge = bridge_mod.Bridge;
const Call = members.Call;
const ParsedUrl = js_mod.url.ParsedUrl;
const accessor = members.accessor;
const getter = members.getter;
const method = members.method;
const js_url = js_mod.url;

const own: []const members.Member = &.{
    accessor("href", href, setHref),
    getter("origin", origin),
    accessor("protocol", part(.protocol), setPart(.protocol)),
    accessor("host", part(.host), setPart(.host)),
    accessor("hostname", part(.hostname), setPart(.hostname)),
    accessor("port", part(.port), setPart(.port)),
    accessor("pathname", part(.pathname), setPart(.pathname)),
    accessor("search", part(.search), setPart(.search)),
    accessor("hash", hash, setHash),
    method("assign", 1, assign),
    method("replace", 1, replace),
    method("reload", 0, reload),
    method("toString", 0, href),
};

/// On the window and on the document.
const holder: []const members.Member = &.{accessor("location", locationOf, setHref)};

pub fn install(self: *Bridge) !void {
    const vm = &self.js.inner;
    const alloc = vm.heap.alloc();
    const object = try vm.heap.newObject(try self.interfacePrototype(.Location));
    // It cannot be cloned.
    _ = try js_mod.internal.Slot(struct {}, "Location").attach(vm, object, .{});
    self.location_obj = object;
    try members.addOwn(self, object, .Location, own);
    const value_of = vm.realm.object_proto.getOwnProp("valueOf").?.val;
    _ = try object.defineProperty(alloc, "valueOf", .{ .has_value = true, .val = value_of });
    _ = try object.defineSymbolProperty(alloc, vm.sym_to_primitive, .{ .has_value = true, .val = .undefined });
    try members.addOwn(self, vm.realm.global_object, .Window, holder);
    try addTo(self, self.doc_obj.?);
}

/// Every document has it, though only that of the page is anywhere.
pub fn addTo(self: *Bridge, document: *js_mod.value.JsObject) !void {
    try members.addOwn(self, document, .Document, holder);
}

fn isOfOther(it: *const Call) bool {
    return it.place.interface == .Document and it.id != it.dom().root;
}

fn locationOf(it: *Call) !Value {
    if (isOfOther(it)) return .null_val;
    return .{ .object = it.bridge.location_obj.? };
}

fn shownUrl(bridge: *Bridge) []const u8 {
    const f = bridge.host.shown_url orelse return bridge.current_url.*;
    return f(bridge.host.ctx);
}

fn href(it: *Call) !Value {
    return try it.string(shownUrl(it.bridge));
}

fn origin(it: *Call) !Value {
    const allocator = it.bridge.allocator;
    // That of the address, also where a sandbox took it from the document.
    var at = Origin.fromUrl(allocator, shownUrl(it.bridge)) catch |err| return if (err == error.OutOfMemory) err else try it.shared("null");
    defer at.deinit(allocator);
    const text = try at.serialize(allocator);
    defer allocator.free(text);
    return try it.string(text);
}

/// Text that script assigns, without what a URL drops wherever it is.
fn urlText(it: *Call) ![]const u8 {
    const text = (try it.vm.toUsvString(it.arg(0))).bytes;
    if (std.mem.indexOfAny(u8, text, "\t\r\n") == null) return text;
    const out = try it.bridge.allocator.alloc(u8, text.len);
    defer it.bridge.allocator.free(out);
    var len: usize = 0;
    for (text) |c| if (c != '\t' and c != '\r' and c != '\n') {
        out[len] = c;
        len += 1;
    };
    return (try it.string(out[0..len])).string.bytes;
}

/// Goes to `url`. A place that the page may not go to is ignored.
fn navigate(it: *Call, url: []const u8, is_replace: bool) !Value {
    const f = it.bridge.host.location_assign orelse return .undefined;
    const from = shared.incumbent(it.bridge);
    if (!cross_origin.mayNavigate(from, it.bridge)) return it.fail("SecurityError", "The current window does not have permission to navigate the target frame.", .{});
    f(it.bridge.host.ctx, url, is_replace, from) catch |err| return it.bridge.refused(err, .undefined);
    return .undefined;
}

fn navigateTo(it: *Call, is_replace: bool) !Value {
    const url = try urlText(it);
    const from = shared.entry(it.bridge);
    const allocator = it.bridge.allocator;
    const base = try documents.baseOf(from, from.dom.root);
    defer allocator.free(base);
    if (!try canBeUrl(allocator, base, url)) return it.fail("SyntaxError", "'{s}' is not a valid URL.", .{url});
    const resolved = try documents.resolve(from, base, url, from.encoding) orelse return try navigate(it, url, is_replace);
    defer allocator.free(resolved);
    return try navigate(it, resolved, is_replace);
}

/// Whether `text` is a URL, as it is or from `base`.
fn canBeUrl(allocator: std.mem.Allocator, base: []const u8, text: []const u8) !bool {
    const trimmed = std.mem.trim(u8, text, " ");
    if (std.mem.startsWith(u8, trimmed, "//")) {
        const absolute = try std.mem.concat(allocator, u8, &.{ "http:", trimmed });
        defer allocator.free(absolute);
        return try js_url.isAbsolute(allocator, absolute);
    }
    const end = std.mem.indexOfAny(u8, trimmed, ":/?#") orelse trimmed.len;
    if (end == trimmed.len or trimmed[end] != ':' or !isScheme(trimmed[0..end])) {
        return std.mem.startsWith(u8, trimmed, "#") or std.mem.indexOf(u8, base, "://") != null;
    }
    return try js_url.isAbsolute(allocator, trimmed);
}

fn isScheme(text: []const u8) bool {
    if (text.len == 0 or !std.ascii.isAlphabetic(text[0])) return false;
    for (text) |c| if (!std.ascii.isAlphanumeric(c) and std.mem.indexOfScalar(u8, "+-.", c) == null) return false;
    return true;
}

fn setHref(it: *Call) !Value {
    if (isOfOther(it)) return .undefined;
    return try navigateTo(it, false);
}

fn assign(it: *Call) !Value {
    return try navigateTo(it, false);
}

fn replace(it: *Call) !Value {
    return try navigateTo(it, true);
}

fn reload(it: *Call) !Value {
    const f = it.bridge.host.location_reload orelse return .undefined;
    f(it.bridge.host.ctx) catch |err| return it.bridge.refused(err, .undefined);
    return .undefined;
}

const Part = enum { protocol, host, hostname, port, pathname, search };

/// The address that the page shows, in parts. Null when it has none, as `about:blank`.
fn parse(bridge: *Bridge) !?ParsedUrl {
    bridge.js.inner.noteElements(loads_mod.addressCost("", shownUrl(bridge)));
    var owned: ?[]u8 = null;
    defer if (owned) |bytes| bridge.allocator.free(bytes);
    var text = shownUrl(bridge);
    if (net_mod.url.Url.parse(text)) |url| {
        owned = url.hrefAlloc(bridge.allocator, true) catch |err| if (err == error.OutOfMemory) return err else null;
        text = owned orelse text;
    } else |_| {}
    return js_url.parseUrl(bridge.allocator, text, null) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => null,
    };
}

fn part(comptime which: Part) members.Fn {
    return struct {
        fn get(it: *Call) anyerror!Value {
            const allocator = it.bridge.allocator;
            var url = try parse(it.bridge) orelse return try it.shared(if (which == .protocol) "about:" else "");
            defer url.deinit(allocator);
            const colon = if (url.port.len > 0) ":" else "";
            const text = switch (which) {
                .protocol => try std.mem.concat(allocator, u8, &.{ url.scheme, ":" }),
                .host => try std.mem.concat(allocator, u8, &.{ url.hostname, colon, url.port }),
                .hostname => return try it.string(url.hostname),
                .port => return try it.string(url.port),
                .pathname => return try it.string(url.pathname),
                .search => try std.mem.concat(allocator, u8, &.{ if (url.search.len > 0) "?" else "", url.search }),
            };
            defer allocator.free(text);
            return try it.string(text);
        }
    }.get;
}

/// Text that cannot be that part changes nothing.
fn setPart(comptime which: Part) members.Fn {
    return struct {
        fn set(it: *Call) anyerror!Value {
            const text = try urlText(it);
            const allocator = it.bridge.allocator;
            var url = try parse(it.bridge) orelse return .undefined;
            defer url.deinit(allocator);
            var scheme: []const u8 = url.scheme;
            var host: []const u8 = url.hostname;
            var port: []const u8 = url.port;
            var path: []const u8 = url.pathname;
            var search: []const u8 = url.search;
            var escaped: ?[]u8 = null;
            defer if (escaped) |made| allocator.free(made);
            if (which == .protocol) {
                scheme = text[0 .. std.mem.indexOfScalar(u8, text, ':') orelse text.len];
                if (!isScheme(scheme)) return it.fail("SyntaxError", "'{s}' is an invalid protocol.", .{text});
                if (!isWeb(scheme) or !isWeb(url.scheme)) return .undefined;
                const known = js_url.defaultPort(if (scheme.len == 4) "http" else "https").?;
                if (std.mem.eql(u8, port, known)) port = "";
            } else if (!isWeb(url.scheme)) return .undefined;
            switch (which) {
                .protocol => {},
                .host, .hostname => {
                    const end = std.mem.indexOfAny(u8, text, "/\\?#") orelse text.len;
                    host = text[0..end];
                    const colon = std.mem.indexOfScalarPos(u8, host, std.mem.lastIndexOfScalar(u8, host, ']') orelse 0, ':');
                    if (colon) |at| {
                        if (which == .hostname) return .undefined;
                        const given = digits(host[at + 1 ..]);
                        if (given.len > 0) port = given;
                        host = host[0..at];
                    }
                    if (host.len == 0 or !js_url.isHost(host, true)) return .undefined;
                },
                .port => {
                    port = digits(text);
                    if (port.len == 0 and text.len > 0) return .undefined;
                },
                .pathname => {
                    escaped = try escape(allocator, text, "?#");
                    path = escaped.?;
                },
                .search => {
                    escaped = try escape(allocator, if (std.mem.startsWith(u8, text, "?")) text[1..] else text, "#");
                    search = escaped.?;
                },
            }
            if (port.len > 0) _ = std.fmt.parseInt(u16, port, 10) catch return .undefined;
            const slash = if (which == .pathname and !std.mem.startsWith(u8, path, "/") and !std.mem.startsWith(u8, path, "\\")) "/" else "";
            const rooted = try std.mem.concat(allocator, u8, &.{ slash, path });
            defer allocator.free(rooted);
            const target = try js_url.formatHref(allocator, scheme, url.username, url.password, host, port, rooted, search, url.hash);
            defer allocator.free(target);
            return try navigate(it, target, false);
        }
    }.set;
}

fn isWeb(scheme: []const u8) bool {
    return std.ascii.eqlIgnoreCase(scheme, "http") or std.ascii.eqlIgnoreCase(scheme, "https");
}

fn digits(text: []const u8) []const u8 {
    var end: usize = 0;
    while (end < text.len and std.ascii.isDigit(text[end])) end += 1;
    return text[0..end];
}

/// `text` with each of `special` percent-encoded.
fn escape(allocator: std.mem.Allocator, text: []const u8, special: []const u8) ![]u8 {
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(allocator);
    for (text) |c| {
        if (std.mem.indexOfScalar(u8, special, c) == null) try out.append(allocator, c) else try out.print(allocator, "%{X:0>2}", .{c});
    }
    return try out.toOwnedSlice(allocator);
}

/// The fragment with its "#". An empty one is left out, although the URL keeps its "#".
fn hashOf(url: []const u8) []const u8 {
    const start = std.mem.indexOfScalar(u8, url, '#') orelse return "";
    return if (start + 1 == url.len) "" else url[start..];
}

fn hash(it: *Call) !Value {
    return try it.string(hashOf(shownUrl(it.bridge)));
}

fn setHash(it: *Call) !Value {
    const text = try urlText(it);
    const allocator = it.bridge.allocator;
    const name = if (std.mem.startsWith(u8, text, "#")) text[1..] else text;
    const url = shownUrl(it.bridge);
    const old = hashOf(url);
    if (std.mem.eql(u8, name, if (old.len > 0) old[1..] else "")) return .undefined;
    const base = url[0 .. std.mem.indexOfScalar(u8, url, '#') orelse url.len];
    const target = try std.fmt.allocPrint(allocator, "{s}#{s}", .{ base, name });
    defer allocator.free(target);
    return try navigate(it, target, false);
}
