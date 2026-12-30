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
    scheme: []const u8,
    username: []const u8,
    password: []const u8,
    hostname: []const u8,
    port: []const u8,
    pathname: []const u8,
    hash: []const u8,
    search_params: *JsUrlSearchParams,
    props: ?*JsObject = null,
    realm: u16 = 0,

    pub fn formatHostAlloc(self: *const JsUrl, allocator: std.mem.Allocator) ![]u8 {
        return try url.formatHost(allocator, self.hostname, self.port);
    }

    pub fn formatOriginAlloc(self: *const JsUrl, allocator: std.mem.Allocator) ![]u8 {
        return try url.formatOrigin(allocator, self.scheme, self.hostname, self.port);
    }

    pub fn formatSearchAlloc(self: *const JsUrl, allocator: std.mem.Allocator) ![]u8 {
        const encoded = try self.search_params.formatAlloc(allocator);
        defer allocator.free(encoded);
        if (encoded.len == 0) return try allocator.dupe(u8, "");
        return try std.fmt.allocPrint(allocator, "?{s}", .{encoded});
    }

    pub fn formatHrefAlloc(self: *const JsUrl, allocator: std.mem.Allocator) ![]u8 {
        const encoded = try self.search_params.formatAlloc(allocator);
        defer allocator.free(encoded);
        return try url.formatHref(
            allocator,
            self.scheme,
            self.username,
            self.password,
            self.hostname,
            self.port,
            self.pathname,
            encoded,
            self.hash,
        );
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
