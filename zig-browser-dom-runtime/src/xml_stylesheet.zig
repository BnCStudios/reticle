//! `<?xml-stylesheet?>`: what a processing instruction says of a style sheet, in the words of
//! attributes ("Associating Style Sheets with XML documents").

const std = @import("std");
const dom = @import("dom.zig");
const node_mod = @import("node.zig");

const Dom = dom.Dom;
const Node = node_mod.Node;
const NodeId = node_mod.NodeId;

const spaces = " \t\r\n";

pub fn isInstruction(n: *const Node) bool {
    return n.kind == .processing_instruction and std.mem.eql(u8, n.tag, "xml-stylesheet");
}

/// Whether it can have a sheet: it is a child of the document and names CSS.
pub fn isUsed(self: *const Dom, id: NodeId) bool {
    const n = self.get(id) orelse return false;
    if (!isInstruction(n) or n.parent != self.root) return false;
    const kind = attribute(n, "type") orelse "";
    return kind.len == 0 or std.ascii.eqlIgnoreCase(kind, "text/css");
}

/// The value as it is written, with its references.
pub fn attribute(n: *const Node, wanted: []const u8) ?[]const u8 {
    var rest = std.mem.trimStart(u8, n.text, spaces);
    var found: ?[]const u8 = null;
    while (rest.len > 0) {
        const equals = std.mem.indexOfScalar(u8, rest, '=') orelse return null;
        const name = std.mem.trim(u8, rest[0..equals], spaces);
        rest = std.mem.trimStart(u8, rest[equals + 1 ..], spaces);
        if (rest.len == 0 or rest[0] != '"' and rest[0] != '\'') return null;
        const end = std.mem.indexOfScalarPos(u8, rest, 1, rest[0]) orelse return null;
        if (std.mem.eql(u8, name, wanted)) found = rest[1..end];
        rest = std.mem.trimStart(u8, rest[end + 1 ..], spaces);
    }
    return found;
}

/// The address with its references read, or null without one.
pub fn addressAlloc(allocator: std.mem.Allocator, n: *const Node) std.mem.Allocator.Error!?[]u8 {
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(allocator);
    var rest = attribute(n, "href") orelse return null;
    while (std.mem.indexOfScalar(u8, rest, '&')) |at| {
        try out.appendSlice(allocator, rest[0..at]);
        const end = std.mem.indexOfScalarPos(u8, rest, at, ';') orelse break;
        var buffer: [4]u8 = undefined;
        try out.appendSlice(allocator, meaning(rest[at + 1 .. end], &buffer) orelse rest[at .. end + 1]);
        rest = rest[end + 1 ..];
    }
    try out.appendSlice(allocator, rest);
    return try out.toOwnedSlice(allocator);
}

fn meaning(name: []const u8, buffer: *[4]u8) ?[]const u8 {
    const known = [_]struct { []const u8, []const u8 }{ .{ "lt", "<" }, .{ "gt", ">" }, .{ "amp", "&" }, .{ "quot", "\"" }, .{ "apos", "'" } };
    for (known) |pair| if (std.mem.eql(u8, pair[0], name)) return pair[1];
    if (!std.mem.startsWith(u8, name, "#")) return null;
    const is_hex = std.mem.startsWith(u8, name, "#x");
    const code = std.fmt.parseInt(u21, name[if (is_hex) 2 else 1..], if (is_hex) 16 else 10) catch return null;
    const len = std.unicode.utf8Encode(code, buffer) catch return null;
    return buffer[0..len];
}
