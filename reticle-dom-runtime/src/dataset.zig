const std = @import("std");
const dom = @import("dom.zig");

pub const max_dataset_key_bytes: usize = 256;

pub const DatasetEntry = struct {
    key: []u8,
    value: []u8,

    pub fn deinit(self: *DatasetEntry, allocator: std.mem.Allocator) void {
        allocator.free(self.key);
        allocator.free(self.value);
    }
};

/// HTML spec §3.2.6.6 DOMStringMap (`element.dataset`) wrapper over `data-*` attributes.
pub const Dataset = struct {
    doc: *dom.Dom,
    node_id: dom.NodeId,

    pub fn get(self: Dataset, camel_key: []const u8) dom.DomError!?[]const u8 {
        var buf: [max_dataset_key_bytes * 2 + 5]u8 = undefined;
        const attr_name = try camelToAttrNameBuf(camel_key, &buf);
        return self.doc.getAttribute(self.node_id, attr_name);
    }

    pub fn has(self: Dataset, camel_key: []const u8) dom.DomError!bool {
        var buf: [max_dataset_key_bytes * 2 + 5]u8 = undefined;
        const attr_name = try camelToAttrNameBuf(camel_key, &buf);
        return self.doc.hasAttribute(self.node_id, attr_name);
    }

    pub fn set(self: Dataset, camel_key: []const u8, value: []const u8) dom.DomError!void {
        var buf: [max_dataset_key_bytes * 2 + 5]u8 = undefined;
        const attr_name = try camelToAttrNameBuf(camel_key, &buf);
        try self.doc.setAttribute(self.node_id, attr_name, value);
    }

    pub fn delete(self: Dataset, camel_key: []const u8) dom.DomError!bool {
        var buf: [max_dataset_key_bytes * 2 + 5]u8 = undefined;
        const attr_name = try camelToAttrNameBuf(camel_key, &buf);
        return self.doc.removeAttribute(self.node_id, attr_name);
    }

    /// Returns all camelCase keys corresponding to `data-*` attributes on the element.
    /// Caller owns both the returned slice and each allocated key string.
    pub fn keys(self: Dataset, allocator: std.mem.Allocator) dom.DomError![][]u8 {
        const node = self.doc.get(self.node_id) orelse return error.InvalidNode;
        if (node.kind != .element) return error.InvalidNode;

        var out: std.ArrayList([]u8) = .empty;
        errdefer {
            for (out.items) |k| allocator.free(k);
            out.deinit(allocator);
        }

        for (node.attrs.items) |a| {
            if (a.namespace != null) continue;
            if (try attrNameToCamel(allocator, a.name)) |camel| {
                errdefer allocator.free(camel);
                try out.append(allocator, camel);
            }
        }
        return out.toOwnedSlice(allocator);
    }

    /// Returns all `(camelCaseKey, value)` pairs for `data-*` attributes on the element.
    /// Caller must call `deinit` on each entry and free the returned slice.
    pub fn entries(self: Dataset, allocator: std.mem.Allocator) dom.DomError![]DatasetEntry {
        const node = self.doc.get(self.node_id) orelse return error.InvalidNode;
        if (node.kind != .element) return error.InvalidNode;

        var out: std.ArrayList(DatasetEntry) = .empty;
        errdefer {
            for (out.items) |*e| e.deinit(allocator);
            out.deinit(allocator);
        }

        for (node.attrs.items) |a| {
            if (a.namespace != null) continue;
            if (try attrNameToCamel(allocator, a.name)) |camel| {
                errdefer allocator.free(camel);
                const val = try allocator.dupe(u8, a.value);
                errdefer allocator.free(val);
                try out.append(allocator, .{ .key = camel, .value = val });
            }
        }
        return out.toOwnedSlice(allocator);
    }
};

/// Converts a `dataset` camelCase property name to its `data-*` attribute name into `out`.
/// Per HTML spec, rejects a hyphen immediately followed by an ASCII lowercase letter (`-[a-z]`).
pub fn camelToAttrNameBuf(camel_key: []const u8, out: []u8) dom.DomError![]const u8 {
    if (camel_key.len > max_dataset_key_bytes) return error.InvalidCharacterError;
    for (camel_key, 0..) |c, i| {
        if (c == '-' and i + 1 < camel_key.len and std.ascii.isLower(camel_key[i + 1])) {
            return error.SyntaxError;
        }
        if (std.ascii.isWhitespace(c) or c == 0 or c == '=' or c == '>' or c == '/' or c == '"' or c == '\'') {
            return error.InvalidCharacterError;
        }
    }

    const prefix = "data-";
    if (out.len < prefix.len) return error.InvalidCharacterError;
    @memcpy(out[0..prefix.len], prefix);
    var pos: usize = prefix.len;

    for (camel_key) |c| {
        if (std.ascii.isUpper(c)) {
            if (pos + 2 > out.len) return error.InvalidCharacterError;
            out[pos] = '-';
            out[pos + 1] = std.ascii.toLower(c);
            pos += 2;
        } else {
            if (pos + 1 > out.len) return error.InvalidCharacterError;
            out[pos] = c;
            pos += 1;
        }
    }
    return out[0..pos];
}

/// Allocates and returns the `data-*` attribute name for `camel_key`.
pub fn camelToAttrName(allocator: std.mem.Allocator, camel_key: []const u8) dom.DomError![]u8 {
    var buf: [max_dataset_key_bytes * 2 + 5]u8 = undefined;
    const slice = try camelToAttrNameBuf(camel_key, &buf);
    return try allocator.dupe(u8, slice);
}

/// Converts a `data-*` attribute name to its camelCase `dataset` key.
/// Returns `null` if `attr_name` does not begin with `"data-"`.
pub fn attrNameToCamel(allocator: std.mem.Allocator, attr_name: []const u8) std.mem.Allocator.Error!?[]u8 {
    if (!std.mem.startsWith(u8, attr_name, "data-")) return null;
    const rest = attr_name["data-".len..];
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(allocator);

    var i: usize = 0;
    while (i < rest.len) {
        if (rest[i] == '-' and i + 1 < rest.len and std.ascii.isLower(rest[i + 1])) {
            try out.append(allocator, std.ascii.toUpper(rest[i + 1]));
            i += 2;
        } else {
            try out.append(allocator, rest[i]);
            i += 1;
        }
    }
    return try out.toOwnedSlice(allocator);
}
