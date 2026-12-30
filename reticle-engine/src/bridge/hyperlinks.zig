//! `a`, `area` and `base` elements: the address of a link in parts, and what shows an attribute.

const std = @import("std");
const js_mod = @import("js");
const documents = @import("documents.zig");
const loads_mod = @import("../engine/loads.zig");
const members = @import("members.zig");
const reflection = @import("reflection.zig");

const Allocator = std.mem.Allocator;
const ArenaAllocator = std.heap.ArenaAllocator;
const Call = members.Call;
const Part = record.Part;
const Record = record.Record;
const Value = js_mod.Value;
const accessor = members.accessor;
const record = js_mod.url.record;
const shown = reflection.shown;

/// "HTMLHyperlinkElementUtils".
const link: []const members.Member = &.{
    accessor("href", href, reflection.Text("href").set),
    members.getter("origin", origin),
    part("protocol", .protocol),
    part("username", .username),
    part("password", .password),
    part("host", .host),
    part("hostname", .hostname),
    part("port", .port),
    part("pathname", .pathname),
    part("search", .search),
    part("hash", .hash),
    members.method("toString", 0, href),
    shown("target", "target"),
    shown("download", "download"),
    shown("ping", "ping"),
    shown("rel", "rel"),
    reflection.referrer_policy,
    shown("coords", "coords"),
    shown("shape", "shape"),
};

pub const anchor: []const members.Member = link ++ &[_]members.Member{
    shown("hreflang", "hreflang"),
    shown("type", "type"),
    accessor("text", text, setText),
    shown("charset", "charset"),
    shown("rev", "rev"),
};

pub const area: []const members.Member = link ++ &[_]members.Member{
    shown("alt", "alt"),
    reflection.flag("noHref", "nohref"),
};

pub const base: []const members.Member = &.{
    accessor("href", baseHref, reflection.Text("href").set),
    shown("target", "target"),
};

/// The names of hosts outside of ASCII need a look at each character in tables.
fn nameCost(address: []const u8) usize {
    const read: usize = @min(address.len, 1024);
    return 64 * read;
}

fn parse(it: *Call, arena: Allocator, address: []const u8, from: ?*const Record) !?Record {
    const has_names = for (address) |c| {
        if (c >= 0x80 or c == '%') break true;
    } else false;
    try it.vm.chargeElements(loads_mod.address_cost / 4 + address.len + if (has_names) nameCost(address) else 0);
    return record.parse(arena, address, from) catch |err| switch (err) {
        error.OutOfMemory => return err,
        error.InvalidUrl => null,
    };
}

/// The "fallback base URL".
fn ofDocument(it: *Call, arena: Allocator) !?Record {
    return try parse(it, arena, documents.startOf(it.bridge, it.dom().documentOf(it.id)), null);
}

/// The "document base URL".
fn ofBase(it: *Call, arena: Allocator) !?Record {
    const start = try ofDocument(it, arena);
    const own = try documents.baseHref(it.bridge, it.dom().documentOf(it.id)) orelse return start;
    const found = try parse(it, arena, own, if (start) |*from| from else null) orelse return start;
    for ([_][]const u8{ "data", "javascript" }) |scheme| if (std.mem.eql(u8, found.scheme, scheme)) return start;
    return found;
}

/// What `this` leads to, or null when its attribute is missing or is no address.
fn target(it: *Call, arena: Allocator) !?Record {
    const own = it.dom().getAttribute(it.id, "href") orelse return null;
    const from = try ofBase(it, arena);
    const url = try parse(it, arena, own, if (from) |*known| known else null) orelse return null;
    if (it.dom().documentOf(it.id) != it.dom().root or !loads_mod.hasOwnQuery(url.scheme)) return url;
    const encoding = it.bridge.encoding;
    try it.vm.chargeElements(loads_mod.encodingCost(own, encoding));
    const written = try loads_mod.withEncodedQuery(arena, own, encoding) orelse return url;
    return try parse(it, arena, written, if (from) |*known| known else null);
}

/// The attribute as it is, but well-formed.
fn asWritten(it: *Call) !Value {
    const own = it.dom().getAttribute(it.id, "href") orelse return try it.shared("");
    return .{ .string = try it.vm.toUsvString(try it.string(own)) };
}

fn href(it: *Call) !Value {
    var arena: ArenaAllocator = .init(it.bridge.allocator);
    defer arena.deinit();
    const url = try target(it, arena.allocator()) orelse return try asWritten(it);
    return try it.string(try url.href(arena.allocator()));
}

fn baseHref(it: *Call) !Value {
    var arena: ArenaAllocator = .init(it.bridge.allocator);
    defer arena.deinit();
    const start = try ofDocument(it, arena.allocator());
    const own = it.dom().getAttribute(it.id, "href") orelse "";
    const url = try parse(it, arena.allocator(), own, if (start) |*from| from else null) orelse return try asWritten(it);
    return try it.string(try url.href(arena.allocator()));
}

fn origin(it: *Call) !Value {
    var arena: ArenaAllocator = .init(it.bridge.allocator);
    defer arena.deinit();
    const url = try target(it, arena.allocator()) orelse return try it.shared("");
    return try it.string(try url.origin(arena.allocator()));
}

fn part(comptime name: []const u8, comptime which: Part) members.Member {
    const Accessors = struct {
        fn get(it: *Call) anyerror!Value {
            var arena: ArenaAllocator = .init(it.bridge.allocator);
            defer arena.deinit();
            const url = try target(it, arena.allocator()) orelse return try it.shared(if (which == .protocol) ":" else "");
            return try it.string(try url.get(arena.allocator(), which));
        }

        fn set(it: *Call) anyerror!Value {
            const given = (try it.vm.toUsvString(it.arg(0))).bytes;
            try it.vm.chargeElements(given.len + nameCost(given));
            var arena: ArenaAllocator = .init(it.bridge.allocator);
            defer arena.deinit();
            var url = try target(it, arena.allocator()) orelse return .undefined;
            try url.set(arena.allocator(), which, given);
            try it.dom().setAttribute(it.id, "href", try url.href(arena.allocator()));
            return .undefined;
        }
    };
    return accessor(name, Accessors.get, Accessors.set);
}

fn text(it: *Call) !Value {
    const own = try it.dom().getTextContent(it.bridge.allocator, it.id);
    defer it.bridge.allocator.free(own);
    return try it.string(own);
}

fn setText(it: *Call) !Value {
    try it.dom().setTextContent(it.id, try it.text(0));
    return .undefined;
}
