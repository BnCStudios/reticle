const std = @import("std");
const TextCodec = @import("../text_codec.zig").TextCodec;
const object_mod = @import("object.zig");
const regexp = @import("../regexp.zig");
const url = @import("../url.zig");

const JsObject = object_mod.JsObject;

pub const JsRegExp = struct {
    /// The pattern, escaped where the property `source` is.
    source: []const u8,
    flags_str: []const u8,
    /// Shared by all that a literal makes.
    compiled: *const regexp.Compiled,
    /// There once script can see it; its first property is `lastIndex`.
    props: ?*JsObject = null,
    realm: u16 = 0,
};

pub const SearchParamEntry = struct {
    key: []const u8,
    val: []const u8,
};

pub const JsUrlSearchParams = struct {
    // The original query uses URL escaping until a params method updates it.
    changed: bool = false,
    entries: std.ArrayListUnmanaged(SearchParamEntry) = .empty,
    props: ?*JsObject = null,
    realm: u16 = 0,

    pub fn formatAlloc(self: *const JsUrlSearchParams, allocator: std.mem.Allocator) ![]u8 {
        var out: std.ArrayListUnmanaged(u8) = .empty;
        errdefer out.deinit(allocator);
        for (self.entries.items, 0..) |entry, i| {
            if (i > 0) try out.append(allocator, '&');
            try url.encodeFormComponent(allocator, &out, entry.key);
            try out.append(allocator, '=');
            try url.encodeFormComponent(allocator, &out, entry.val);
        }
        return try out.toOwnedSlice(allocator);
    }
};

pub const JsUrl = struct {
    record: url.record.Record,
    search_params: *JsUrlSearchParams,
    props: ?*JsObject = null,
    realm: u16 = 0,

    pub fn current(self: *const JsUrl, arena: std.mem.Allocator) !url.record.Record {
        var r = self.record;
        if (self.search_params.changed) {
            r.query = if (self.search_params.entries.items.len == 0) null else try self.search_params.formatAlloc(arena);
        }
        return r;
    }

    pub fn formatHrefAlloc(self: *const JsUrl, allocator: std.mem.Allocator) ![]u8 {
        var scratch = std.heap.ArenaAllocator.init(allocator);
        defer scratch.deinit();
        const arena = scratch.allocator();
        const r = try self.current(arena);
        return allocator.dupe(u8, try r.href(arena));
    }
};

pub const JsTextEncoder = struct {
    encoding: []const u8 = "utf-8",
    props: ?*JsObject = null,
    realm: u16 = 0,
};

pub const JsTextDecoder = struct {
    encoding: []const u8 = "utf-8",
    state: TextCodec.State = .{},
    /// Whether a character came since the start, so that a mark is one no more.
    has_begun: bool = false,
    fatal: bool = false,
    ignore_bom: bool = false,
    props: ?*JsObject = null,
    realm: u16 = 0,
};
