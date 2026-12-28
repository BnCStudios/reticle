const std = @import("std");
const chars = @import("chars.zig");
const parser_mod = @import("parser.zig");
const references = @import("references.zig");
const tree = @import("tree.zig");

const Error = parser_mod.Error;
const Parser = parser_mod.Parser;
const namespaces = tree.namespaces;

/// What a prefix meant before the element that changed it.
pub const Binding = struct { prefix: []const u8, before: ?[]const u8 };

/// Every element that uses a namespace gets a copy of its name, so long ones count as growth.
const usual_namespace_bytes = 256;

pub fn startTag(self: *Parser) Error!void {
    self.pos += 1;
    const name = self.name() orelse return self.stop("StartTag: invalid element name", .{});
    var list: std.ArrayList(tree.Attribute) = .empty;
    const is_empty = while (true) {
        const has_space = self.skipSpace();
        const c = self.peek() orelse return self.stop("Couldn't find end of Start Tag {s}", .{name});
        if (c == '>') break false;
        if (self.starts("/>")) break true;
        if (!has_space) return self.stop("attributes construct error", .{});
        const own = self.name() orelse return self.stop("error parsing attribute name", .{});
        _ = self.skipSpace();
        if (self.peek() != '=') return self.stop("Specification mandates value for attribute {s}", .{own});
        self.pos += 1;
        _ = self.skipSpace();
        const raw = try self.quoted("AttValue: \" or ' expected", "AttValue: ' expected");
        for (list.items) |known| if (std.mem.eql(u8, known.name, own)) return self.stop("Attribute {s} redefined", .{own});
        if (list.items.len >= self.limits.max_attributes) return error.TooManyAttributes;
        const declared = self.declarations.attribute(name, own);
        const is_plain = if (declared) |found| found.is_plain else true;
        try list.append(self.arena, .{ .name = own, .value = try references.attributeValue(self, raw, is_plain) });
    };

    for (self.declarations.attributesOf(name)) |declared| {
        const value = declared.default orelse continue;
        for (list.items) |known| {
            if (std.mem.eql(u8, known.name, declared.name)) break;
        } else {
            if (list.items.len >= self.limits.max_attributes) return error.TooManyAttributes;
            try self.grow(references.fixed_cost + declared.name.len + value.len);
            try list.append(self.arena, .{ .name = declared.name, .value = value });
        }
    }

    if (self.open.items.len >= self.limits.max_depth) return self.stop("Excessive depth in document: {d}", .{self.limits.max_depth});
    const bindings = self.bindings.items.len;
    const attributes = try resolve(self, name, list.items);
    const prefix_len = try prefixOf(self, name);
    const namespace = try namespaceOf(self, name, prefix_len, name) orelse if (prefix_len == 0) self.bound.get("") else null;
    const id = try self.add(.{
        .kind = .element,
        .name = name,
        .prefix_len = prefix_len,
        .namespace = try used(self, namespace),
        .attributes = attributes,
    });
    self.pos += if (is_empty) 2 else 1;
    if (is_empty) return unbind(self, bindings);
    try self.open.append(self.arena, .{ .node = id, .name = name, .bindings = bindings, .line = self.line() });
}

pub fn endTag(self: *Parser) Error!void {
    self.pos += "</".len;
    const opened = self.open.items[self.open.items.len - 1];
    const name = self.name() orelse "";
    _ = self.skipSpace();
    const is_ended = self.peek() == '>';
    if (is_ended) self.pos += 1;
    if (!std.mem.eql(u8, name, opened.name)) {
        return self.stop("Opening and ending tag mismatch: {s} line {d} and {s}", .{ opened.name, opened.line, name });
    }
    if (!is_ended) return self.stop("expected '>'", .{});
    try self.flushText();
    _ = self.open.pop();
    unbind(self, opened.bindings);
}

/// The attributes in their namespaces, those that declare namespaces first, as in Chrome.
fn resolve(self: *Parser, element: []const u8, list: []const tree.Attribute) Error![]const tree.Attribute {
    if (list.len == 0) return &.{};
    var out: std.ArrayList(tree.Attribute) = try .initCapacity(self.arena, list.len);
    for (list) |attribute| if (try declaredPrefix(self, attribute.name)) |prefix| {
        if (!try bind(self, prefix, attribute.value)) continue;
        out.appendAssumeCapacity(.{ .name = attribute.name, .value = attribute.value, .namespace = namespaces.xmlns });
    };
    for (list) |attribute| {
        if (isDeclaration(attribute.name)) continue;
        const prefix_len = try prefixOf(self, attribute.name);
        const namespace = try used(self, try namespaceOf(self, attribute.name, prefix_len, element));
        const local = attribute.name[if (prefix_len == 0) 0 else prefix_len + 1..];
        const is_known = namespace != null and for (out.items) |known| {
            if (known.namespace == null or !std.mem.eql(u8, known.namespace.?, namespace.?)) continue;
            const start = if (std.mem.indexOfScalar(u8, known.name, ':')) |colon| colon + 1 else 0;
            if (std.mem.eql(u8, known.name[start..], local)) break true;
        } else false;
        if (is_known) {
            try self.complain("Namespaced Attribute {s} in '{s}' redefined", .{ local, namespace.? });
            continue;
        }
        out.appendAssumeCapacity(.{ .name = attribute.name, .value = attribute.value, .namespace = namespace });
    }
    return out.items;
}

fn isDeclaration(name: []const u8) bool {
    return std.mem.eql(u8, name, "xmlns") or std.mem.startsWith(u8, name, "xmlns:");
}

/// Empty for the default namespace, null for an attribute that declares none.
fn declaredPrefix(self: *Parser, name: []const u8) Error!?[]const u8 {
    if (!isDeclaration(name)) return null;
    if (name.len <= "xmlns:".len) {
        if (name.len == "xmlns".len) return "";
        try self.complain("xmlns: is no namespace declaration", .{});
        return null;
    }
    return name["xmlns:".len..];
}

/// Namespaces in XML, "reserved prefixes and namespace names". Returns whether the prefix may mean that.
fn bind(self: *Parser, prefix: []const u8, uri: []const u8) Error!bool {
    const is_xml = std.mem.eql(u8, uri, namespaces.xml);
    if (std.mem.eql(u8, prefix, "xml")) {
        if (!is_xml) try self.complain("xml namespace prefix mapped to wrong URI", .{});
        return is_xml;
    }
    if (std.mem.eql(u8, prefix, "xmlns")) {
        try self.complain("redefinition of the xmlns prefix is forbidden", .{});
        return false;
    }
    if (is_xml) {
        try self.complain("xml namespace URI mapped to wrong prefix", .{});
        return false;
    }
    if (std.mem.eql(u8, uri, namespaces.xmlns)) {
        try self.complain("reuse of the xmlns namespace name is forbidden", .{});
        return false;
    }
    if (prefix.len > 0 and uri.len == 0) {
        try self.complain("xmlns:{s}: Empty XML namespace is not allowed", .{prefix});
        return false;
    }
    const entry = try self.bound.getOrPut(self.arena, prefix);
    try self.bindings.append(self.arena, .{ .prefix = prefix, .before = if (entry.found_existing) entry.value_ptr.* else null });
    entry.value_ptr.* = uri;
    return true;
}

fn unbind(self: *Parser, count: usize) void {
    while (self.bindings.items.len > count) {
        const last = self.bindings.pop().?;
        if (last.before) |uri| self.bound.getPtr(last.prefix).?.* = uri else _ = self.bound.remove(last.prefix);
    }
}

/// How long the prefix of a name is, zero without one.
fn prefixOf(self: *Parser, name: []const u8) Error!u32 {
    const colon = std.mem.indexOfScalar(u8, name, ':') orelse return 0;
    if (colon > 0 and chars.nameLength(name[colon + 1 ..]) == name.len - colon - 1 and colon + 1 < name.len and std.mem.indexOfScalarPos(u8, name, colon + 1, ':') == null) {
        return @intCast(colon);
    }
    try self.complain("Failed to parse QName '{s}'", .{name});
    return 0;
}

fn namespaceOf(self: *Parser, name: []const u8, prefix_len: u32, element: []const u8) Error!?[]const u8 {
    if (prefix_len == 0) return null;
    const prefix = name[0..prefix_len];
    if (self.bound.get(prefix)) |uri| return uri;
    if (name.ptr == element.ptr) {
        try self.complain("Namespace prefix {s} on {s} is not defined", .{ prefix, name[prefix_len + 1 ..] });
    } else {
        const colon = std.mem.indexOfScalar(u8, element, ':');
        // Chrome has no element with such an attribute, and stops.
        return self.stop("Namespace prefix {s} for {s} on {s} is not defined", .{ prefix, name[prefix_len + 1 ..], if (colon) |at| element[at + 1 ..] else element });
    }
    return null;
}

fn used(self: *Parser, namespace: ?[]const u8) Error!?[]const u8 {
    const uri = namespace orelse return null;
    if (uri.len == 0) return null;
    if (uri.len > usual_namespace_bytes) try self.grow(uri.len);
    return uri;
}
