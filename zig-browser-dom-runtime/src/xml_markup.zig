//! Nodes as XML: "DOM Parsing and Serialization", with the prefixes and declarations that make the
//! names mean the same when they are parsed again.

const std = @import("std");
const html_mod = @import("html");
const documents = @import("documents.zig");
const dom = @import("dom.zig");
const names = @import("names.zig");
const node_mod = @import("node.zig");

const Allocator = std.mem.Allocator;
const Dom = dom.Dom;
const Node = node_mod.Node;
const NodeId = node_mod.NodeId;
const none = node_mod.none;
const eql = std.mem.eql;

pub const Error = error{ OutOfMemory, OutputTooLarge };

/// Every element can name a long namespace, so the text can be far longer than the document.
pub const max_bytes = 16 << 20;

/// The node, or only what is in it.
pub fn write(self: *const Dom, allocator: Allocator, id: NodeId, is_inside: bool) Error![]u8 {
    var passed: usize = 0;
    return writeCounted(self, allocator, id, is_inside, &passed);
}

/// Adds to `passed` the bytes that were written and those of namespaces that were compared, also
/// when there is no text in the end.
pub fn writeCounted(self: *const Dom, allocator: Allocator, id: NodeId, is_inside: bool, passed: *usize) Error![]u8 {
    var writer: Writer = .{ .dom = self, .allocator = allocator };
    defer passed.* +|= writer.written +| writer.compared;
    defer writer.deinit();
    try writer.bind("xml", names.xml);
    const n = self.get(id) orelse return allocator.dupe(u8, "");
    if (is_inside) try writer.children(n, "", 0) else try writer.node(id, "", 0);
    return writer.out.toOwnedSlice(allocator);
}

/// A prefix that an open element declares, and what it meant before.
const Bound = struct { prefix: []const u8, namespace: []const u8, before: ?[]const u8 };

/// How many prefixes that mean something else by now are passed over before a new one is made.
const max_tries = 32;

const Writer = struct {
    dom: *const Dom,
    allocator: Allocator,
    out: std.ArrayList(u8) = .empty,
    written: usize = 0,
    compared: usize = 0,
    /// What was declared in the open elements, the innermost last.
    bound: std.ArrayList(Bound) = .empty,
    /// What each prefix means.
    meanings: std.StringHashMapUnmanaged([]const u8) = .empty,
    /// The prefixes of each namespace, the innermost last. Some may mean something else by now.
    prefixes: std.StringHashMapUnmanaged(std.ArrayList([]const u8)) = .empty,
    /// The prefixes that this makes up.
    made: std.ArrayList([]u8) = .empty,

    fn deinit(self: *Writer) void {
        self.out.deinit(self.allocator);
        self.bound.deinit(self.allocator);
        self.meanings.deinit(self.allocator);
        var lists = self.prefixes.valueIterator();
        while (lists.next()) |list| list.deinit(self.allocator);
        self.prefixes.deinit(self.allocator);
        for (self.made.items) |prefix| self.allocator.free(prefix);
        self.made.deinit(self.allocator);
    }

    fn bind(self: *Writer, prefix: []const u8, namespace: []const u8) Error!void {
        try self.bound.ensureUnusedCapacity(self.allocator, 1);
        try self.meanings.ensureUnusedCapacity(self.allocator, 1);
        const list = try self.prefixes.getOrPutValue(self.allocator, namespace, .empty);
        try list.value_ptr.append(self.allocator, prefix);
        const meaning = self.meanings.getOrPutAssumeCapacity(prefix);
        self.bound.appendAssumeCapacity(.{ .prefix = prefix, .namespace = namespace, .before = if (meaning.found_existing) meaning.value_ptr.* else null });
        meaning.value_ptr.* = namespace;
    }

    fn unbind(self: *Writer, count: usize) void {
        while (self.bound.items.len > count) {
            const last = self.bound.pop().?;
            _ = self.prefixes.getPtr(last.namespace).?.pop();
            if (last.before) |namespace| self.meanings.getPtr(last.prefix).?.* = namespace else _ = self.meanings.remove(last.prefix);
        }
    }

    fn put(self: *Writer, parts: []const []const u8) Error!void {
        for (parts) |part| {
            if (part.len > max_bytes - self.out.items.len) return error.OutputTooLarge;
            try self.out.appendSlice(self.allocator, part);
            self.written += part.len;
        }
    }

    fn putText(self: *Writer, text: []const u8, is_attribute: bool) Error!void {
        var rest = text;
        while (std.mem.indexOfAny(u8, rest, if (is_attribute) "&<>\"\t\n\r" else "&<>")) |at| {
            try self.put(&.{ rest[0..at], switch (rest[at]) {
                '&' => "&amp;",
                '<' => "&lt;",
                '>' => "&gt;",
                '"' => "&quot;",
                '\t' => "&#9;",
                '\n' => "&#10;",
                '\r' => "&#13;",
                else => unreachable,
            } });
            rest = rest[at + 1 ..];
        }
        try self.put(&.{rest});
    }

    /// `around` is the default namespace, empty for none.
    fn node(self: *Writer, id: NodeId, around: []const u8, depth: usize) Error!void {
        const n = self.dom.get(id) orelse return;
        switch (n.kind) {
            .document => try self.children(n, around, depth),
            .doctype => try self.put(&.{ "<!DOCTYPE ", n.text, ">" }),
            .text => if (n.is_cdata) try self.put(&.{ "<![CDATA[", n.text, "]]>" }) else try self.putText(n.text, false),
            .comment => try self.put(&.{ "<!--", n.text, "-->" }),
            .processing_instruction => try self.put(&.{ "<?", n.tag, " ", n.text, "?>" }),
            .element => try self.element(n, around, depth),
        }
    }

    fn children(self: *Writer, n: *const Node, around: []const u8, depth: usize) Error!void {
        // The content of a template is one more level each time.
        if (depth > self.dom.limits.max_depth * 2) return;
        const top = if (self.dom.get(n.content)) |content| content else n;
        var child = top.first_child;
        while (self.dom.get(child)) |c| : (child = c.next_sibling) try self.node(child, around, depth + 1);
    }

    fn element(self: *Writer, n: *const Node, around: []const u8, depth: usize) Error!void {
        const outer = self.bound.items.len;
        defer self.unbind(outer);
        const own_default = try self.bindDeclared(n);

        const namespace = names.namespaceOf(n) orelse "";
        self.compared +|= namespace.len;
        var inside = around;
        var prefix: []const u8 = "";
        // The declaration of the default namespace that the element has would say something else.
        var drops_default = false;
        var declares: enum { nothing, default, own_prefix } = .nothing;
        if (eql(u8, around, namespace)) {
            drops_default = own_default != null;
            if (eql(u8, namespace, names.xml)) prefix = "xml";
        } else if (self.prefixFor(namespace, n.prefix())) |found| {
            prefix = found;
            if (own_default) |default| inside = default;
        } else if (n.prefix().len > 0 and namespace.len > 0) {
            prefix = if (self.isDeclaredIn(outer, n.prefix())) try self.makePrefix() else n.prefix();
            declares = .own_prefix;
            try self.bind(prefix, namespace);
            if (own_default) |default| inside = default;
        } else {
            inside = namespace;
            if (own_default == null or !eql(u8, own_default.?, namespace)) {
                drops_default = true;
                declares = .default;
            }
        }

        const colon = if (prefix.len > 0) ":" else "";
        try self.put(&.{ "<", prefix, colon, n.tag });
        switch (declares) {
            .nothing => {},
            .default => try self.declare("", namespace),
            .own_prefix => try self.declare(prefix, namespace),
        }
        try self.attributes(n, outer, drops_default);

        const is_empty = if (self.dom.get(n.content)) |content| content.first_child == none else n.first_child == none;
        if (is_empty) {
            if (!names.isHtml(n)) return self.put(&.{"/>"});
            if (html_mod.tree.isVoidElement(n.tag)) return self.put(&.{" />"});
        }
        try self.put(&.{">"});
        try self.children(n, inside, depth);
        try self.put(&.{ "</", prefix, colon, n.tag, ">" });
    }

    fn declare(self: *Writer, prefix: []const u8, namespace: []const u8) Error!void {
        try self.put(&.{ " xmlns", if (prefix.len > 0) ":" else "", prefix, "=\"" });
        try self.putText(namespace, true);
        try self.put(&.{"\""});
    }

    /// Notes the prefixes that the attributes of an element declare. Returns the default namespace
    /// that they do.
    fn bindDeclared(self: *Writer, n: *const Node) Error!?[]const u8 {
        var default: ?[]const u8 = null;
        for (n.attrs.items) |attribute| {
            if (!isDeclaration(attribute)) continue;
            if (attribute.prefix() == null) {
                default = attribute.value;
            } else if (!eql(u8, attribute.value, names.xml)) {
                try self.bind(attribute.localName(), attribute.value);
            }
        }
        return default;
    }

    fn attributes(self: *Writer, n: *const Node, outer: usize, drops_default: bool) Error!void {
        for (n.attrs.items) |attribute| {
            const uri = attribute.uri() orelse {
                try self.putAttribute("", attribute.name, attribute.value);
                continue;
            };
            self.compared +|= uri.len;
            if (isDeclaration(attribute)) {
                const is_default = attribute.prefix() == null;
                if (is_default and drops_default or eql(u8, attribute.value, names.xml)) continue;
                try self.putAttribute(if (is_default) "" else "xmlns", if (is_default) "xmlns" else attribute.localName(), attribute.value);
                continue;
            }
            const wanted = attribute.prefix() orelse "";
            const prefix = self.prefixFor(uri, wanted) orelse blk: {
                const own = if (wanted.len == 0 or self.isDeclaredIn(outer, wanted)) try self.makePrefix() else wanted;
                try self.bind(own, uri);
                try self.declare(own, uri);
                break :blk own;
            };
            try self.putAttribute(prefix, attribute.localName(), attribute.value);
        }
    }

    fn putAttribute(self: *Writer, prefix: []const u8, name: []const u8, value: []const u8) Error!void {
        try self.put(&.{ " ", prefix, if (prefix.len > 0) ":" else "", name, "=\"" });
        try self.putText(value, true);
        try self.put(&.{"\""});
    }

    /// A prefix that means `namespace` here, `wanted` if that does.
    fn prefixFor(self: *const Writer, namespace: []const u8, wanted: []const u8) ?[]const u8 {
        if (namespace.len == 0) return null;
        if (self.means(wanted, namespace)) return wanted;
        const list = (self.prefixes.get(namespace) orelse return null).items;
        for (0..@min(list.len, max_tries)) |i| {
            const prefix = list[list.len - 1 - i];
            if (self.means(prefix, namespace)) return prefix;
        }
        return null;
    }

    fn means(self: *const Writer, prefix: []const u8, namespace: []const u8) bool {
        return eql(u8, self.meanings.get(prefix) orelse return false, namespace);
    }

    /// Whether the element that is being written declares the prefix itself.
    fn isDeclaredIn(self: *const Writer, outer: usize, prefix: []const u8) bool {
        for (self.bound.items[outer..]) |bound| if (eql(u8, bound.prefix, prefix)) return true;
        return false;
    }

    fn makePrefix(self: *Writer) Error![]const u8 {
        while (true) {
            const prefix = try std.fmt.allocPrint(self.allocator, "ns{d}", .{self.made.items.len + 1});
            {
                errdefer self.allocator.free(prefix);
                try self.made.append(self.allocator, prefix);
            }
            if (!self.meanings.contains(prefix)) return prefix;
        }
    }
};

fn isDeclaration(attribute: node_mod.Attr) bool {
    return eql(u8, attribute.uri() orelse return false, names.xmlns);
}
