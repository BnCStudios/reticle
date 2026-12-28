//! Names of elements and attributes that scripts give, and the namespaces of elements.

const std = @import("std");
const dom = @import("dom.zig");
const node_mod = @import("node.zig");
const node_store = @import("node_store.zig");

const Dom = dom.Dom;
const DomError = node_mod.DomError;
const Node = node_mod.Node;
const NodeId = node_mod.NodeId;

pub const html = "http://www.w3.org/1999/xhtml";
pub const svg = "http://www.w3.org/2000/svg";
pub const mathml = "http://www.w3.org/1998/Math/MathML";

pub const xlink = "http://www.w3.org/1999/xlink";
pub const xml = "http://www.w3.org/XML/1998/namespace";
pub const xmlns = "http://www.w3.org/2000/xmlns/";

/// The namespace that the parser gives to an attribute of an SVG or MathML element.
pub fn ofForeignAttribute(name: []const u8) ?[]const u8 {
    if (std.mem.eql(u8, name, "xmlns") or std.mem.eql(u8, name, "xmlns:xlink")) return xmlns;
    if (std.mem.eql(u8, name, "xml:lang") or std.mem.eql(u8, name, "xml:space")) return xml;
    if (!std.mem.startsWith(u8, name, "xlink:")) return null;
    for ([_][]const u8{ "actuate", "arcrole", "href", "role", "show", "title", "type" }) |local| {
        if (std.mem.eql(u8, name["xlink:".len..], local)) return xlink;
    }
    return null;
}

/// Whether a name with this prefix can be in the namespace, null for none.
pub fn mayBeIn(namespace: ?[]const u8, name: []const u8) bool {
    const colon = std.mem.indexOfScalar(u8, name, ':');
    const uri = namespace orelse return colon == null and !std.mem.eql(u8, name, "xmlns");
    const first = name[0 .. colon orelse name.len];
    if (colon != null and std.mem.eql(u8, first, "xml") and !std.mem.eql(u8, uri, xml)) return false;
    return std.mem.eql(u8, first, "xmlns") == std.mem.eql(u8, uri, xmlns);
}

/// What an attribute is called in markup: a prefix, or null, and the rest.
pub fn inMarkup(attribute: node_mod.Attr) struct { ?[]const u8, []const u8 } {
    const uri = attribute.uri() orelse return .{ null, attribute.name };
    const known = [_]struct { []const u8, []const u8 }{ .{ xlink, "xlink" }, .{ xml, "xml" }, .{ xmlns, "xmlns" } };
    for (known) |pair| if (std.mem.eql(u8, pair[0], uri) and !std.mem.eql(u8, attribute.name, "xmlns")) return .{ pair[1], attribute.localName() };
    return .{ null, attribute.name };
}

fn isSpace(c: u8) bool {
    return c == ' ' or c == '\t' or c == '\n' or c == '\r' or c == '\x0c';
}

/// The DOM standard's "valid element local name".
pub fn isValidElementName(name: []const u8) bool {
    if (name.len == 0) return false;
    if (std.ascii.isAlphabetic(name[0])) {
        for (name) |c| if (isSpace(c) or c == 0 or c == '/' or c == '>') return false;
        return true;
    }
    if (name[0] != ':' and name[0] != '_' and name[0] < 0x80) return false;
    for (name[1..]) |c| switch (c) {
        '-', '.', ':', '_', '0'...'9', 'A'...'Z', 'a'...'z', 0x80...0xff => {},
        else => return false,
    };
    return true;
}

/// The DOM standard's "valid attribute local name".
pub fn isValidAttributeName(name: []const u8) bool {
    if (name.len == 0) return false;
    for (name) |c| if (isSpace(c) or c == 0 or c == '/' or c == '=' or c == '>') return false;
    return true;
}

/// Null for an element in no namespace.
pub fn namespaceOf(node: *const Node) ?[]const u8 {
    if (node.has_no_namespace) return null;
    return if (node.namespace.len == 0) html else node.namespace;
}

pub fn isHtml(node: *const Node) bool {
    return !node.has_no_namespace and node.namespace.len == 0;
}

/// Whether the case of names does not matter: for an HTML element in an HTML document.
pub fn foldsCase(node: *const Node) bool {
    return isHtml(node) and !node.in_xml;
}

pub fn localName(node: *const Node) []const u8 {
    return node.tag;
}

pub fn prefix(node: *const Node) ?[]const u8 {
    return node.rare.get(.prefix);
}

/// The name of an element with its prefix, in parts to be written one after the other.
pub fn qualifiedParts(node: *const Node) [3][]const u8 {
    return .{ node.prefix(), if (node.prefix().len == 0) "" else ":", node.tag };
}

/// Whether `name` is the name of an element with its prefix.
pub fn isQualifiedName(node: *const Node, name: []const u8) bool {
    if (node.prefix().len == 0) return std.mem.eql(u8, node.tag, name);
    return name.len == node.prefix().len + 1 + node.tag.len and name[node.prefix().len] == ':' and
        std.mem.startsWith(u8, name, node.prefix()) and std.mem.endsWith(u8, name, node.tag);
}

/// `text` is what stands after `<!DOCTYPE`.
pub fn createDoctype(self: *Dom, text: []const u8) DomError!NodeId {
    const own = try self.allocator.dupe(u8, text);
    errdefer self.allocator.free(own);
    return try node_store.allocNode(self, .{ .kind = .doctype, .text = own });
}

/// Creates an element whose name keeps its case.
pub fn createElementNs(self: *Dom, namespace: ?[]const u8, name: []const u8) DomError!NodeId {
    const colon = std.mem.indexOfScalar(u8, name, ':') orelse 0;
    return if (colon == 0) createNamed(self, namespace, "", name) else createNamed(self, namespace, name[0..colon], name[colon + 1 ..]);
}

/// The same with the prefix apart. A parser may have colons in the local name.
pub fn createNamed(self: *Dom, given: ?[]const u8, own_prefix: []const u8, local: []const u8) DomError!NodeId {
    if (local.len == 0) return error.InvalidNode;
    const namespace = if (given) |uri| if (uri.len > 0) uri else null else null;
    const is_html = if (namespace) |uri| std.mem.eql(u8, uri, html) else false;
    var node: Node = .{ .kind = .element, .has_no_namespace = namespace == null };
    errdefer node.deinit(self.allocator);
    node.tag = try self.allocator.dupe(u8, local);
    if (own_prefix.len > 0) try node.rare.set(self.allocator, .prefix, own_prefix);
    if (namespace) |uri| if (!is_html) {
        node.namespace = try self.allocator.dupe(u8, uri);
    };
    const id = try node_store.addElement(self, node);
    self.markDirty();
    return id;
}
