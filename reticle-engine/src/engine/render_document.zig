//! A document of XML for the renderer. As HTML it would come out of the parser as another tree, so
//! it gets the nodes themselves.

const std = @import("std");
const html_mod = @import("html");
const dom_runtime_mod = @import("dom_runtime");
const computed_style = @import("../computed_style.zig");
const render_html = @import("render_html.zig");

const Dom = dom_runtime_mod.Dom;
const NodeId = dom_runtime_mod.NodeId;
const names = dom_runtime_mod.names;
const none = dom_runtime_mod.none;
const Attribute = html_mod.tokenizer.Attribute;

pub const Made = struct { document: html_mod.Document, bytes: usize };

/// The same attributes, form values and texts that `render_html.zig` writes. The caller owns the
/// document.
pub fn make(allocator: std.mem.Allocator, dom: *const Dom, files: render_html.Files) !Made {
    var slots: render_html.FilledSlots = try .of(allocator, dom);
    defer slots.deinit(allocator);
    var maker: Maker = .{ .allocator = allocator, .dom = dom, .files = files, .slots = &slots, .out = .{ .arena = .init(allocator), .has_exact_names = true } };
    errdefer maker.out.deinit();
    defer maker.text.deinit(allocator);
    try maker.out.nodes.append(maker.out.arena.allocator(), .{ .kind = .document });
    try maker.children(dom.root, 0, 0, null);
    // Whatever the name of the root element is, it is the root of the page.
    const nodes = maker.out.nodes.items;
    var top = nodes[0].first_child;
    while (top != html_mod.tree.none and nodes[top].kind != .element) top = nodes[top].next_sibling;
    maker.out.html_id = top;
    return .{ .document = maker.out, .bytes = maker.bytes };
}

const Maker = struct {
    allocator: std.mem.Allocator,
    dom: *const Dom,
    files: render_html.Files,
    slots: *const render_html.FilledSlots,
    out: html_mod.Document,
    bytes: usize = 0,
    /// Texts with nothing to be seen between them are one text.
    text: std.ArrayList(u8) = .empty,

    fn copy(self: *Maker, text: []const u8) ![]const u8 {
        if (text.len > render_html.max_serialize_bytes - self.bytes) return error.SerializeLimitExceeded;
        self.bytes += text.len;
        return self.out.arena.allocator().dupe(u8, text);
    }

    fn append(self: *Maker, parent: html_mod.tree.NodeId, node: html_mod.tree.Node) !html_mod.tree.NodeId {
        const id: html_mod.tree.NodeId = @intCast(self.out.nodes.items.len);
        try self.out.nodes.append(self.out.arena.allocator(), node);
        self.out.appendChild(parent, id);
        return id;
    }

    fn endText(self: *Maker, parent: html_mod.tree.NodeId) !void {
        if (self.text.items.len == 0) return;
        const text = try self.copy(self.text.items);
        self.text.clearRetainingCapacity();
        _ = try self.append(parent, .{ .kind = .text, .text = text });
    }

    fn children(self: *Maker, from: NodeId, to: html_mod.tree.NodeId, depth: usize, choice: ?NodeId) anyerror!void {
        if (depth >= self.dom.limits.max_depth) return;
        const is_by_hand = render_html.isFilledByHand(self.dom, from);
        var child = self.dom.get(from).?.first_child;
        while (self.dom.get(child)) |n| : (child = n.next_sibling) switch (n.kind) {
            .text => if (is_by_hand) try self.givenText(child, to) else try self.text.appendSlice(self.allocator, n.text),
            .element => {
                try self.endText(to);
                try self.element(child, to, depth + 1, choice);
            },
            .document, .doctype, .comment, .processing_instruction => {},
        };
        try self.endText(to);
    }

    fn givenText(self: *Maker, child: NodeId, to: html_mod.tree.NodeId) !void {
        var name: [24]u8 = undefined;
        const slot = render_html.givenSlotName(&name, self.dom, child);
        if (slot.len == 0) return;
        var attributes: Attributes = .{ .maker = self };
        try attributes.put("slot", slot);
        const id = try self.append(to, .{ .kind = .element, .tag = render_html.given_text_tag, .attrs = attributes.list.items });
        try self.text.appendSlice(self.allocator, self.dom.get(child).?.text);
        try self.endText(id);
    }

    /// Says which namespaces the names of an element are in.
    fn noteNamespaces(self: *Maker, n: *const dom_runtime_mod.Node, id: html_mod.tree.NodeId, list: []const Attribute) !void {
        const arena = self.out.arena.allocator();
        const uris = try arena.alloc([]const u8, list.len);
        @memset(uris, "");
        for (n.attrs.items) |own| {
            const uri = own.uri() orelse continue;
            for (list, uris) |attribute, *to| if (to.len == 0 and std.mem.eql(u8, attribute.name, own.name)) {
                to.* = try self.copy(uri);
                break;
            };
        }
        try self.out.namespaces.put(arena, id, .{ .element = try self.copy(names.namespaceOf(n) orelse ""), .attributes = uris });
    }

    fn element(self: *Maker, from: NodeId, parent: html_mod.tree.NodeId, depth: usize, choice: ?NodeId) !void {
        const n = self.dom.get(from).?;
        const namespace = namespaceOf(n);
        const is_known = namespace == .html or namespace == .svg;
        if (is_known and std.mem.eql(u8, n.tag, "script")) return;

        var attributes: Attributes = .{ .maker = self };
        const child_choice = try render_html.writeAttributes(self.allocator, self.dom, from, self.files, self.slots, choice, &attributes);
        const id = try self.append(parent, .{
            .kind = .element,
            .namespace = namespace,
            .tag = try self.copy(n.tag),
            .attrs = attributes.list.items,
        });
        if (namespace == .other or hasForeign(n)) try self.noteNamespaces(n, id, attributes.list.items);
        if (namespace == .html) {
            if (from == self.dom.head_id) self.out.head_id = id;
            if (from == self.dom.body_id) self.out.body_id = id;
            if (std.mem.eql(u8, n.tag, "textarea")) if (n.form_state.value) |text| {
                try self.text.appendSlice(self.allocator, text);
                return self.endText(id);
            };
        }
        if (is_known and std.mem.eql(u8, n.tag, "style") and !computed_style.styleApplies(self.files.styles, from)) return;
        if (self.dom.internalShadowRoot(from)) |root| {
            const to: html_mod.tree.NodeId = @intCast(self.out.nodes.items.len);
            try self.out.nodes.append(self.out.arena.allocator(), .{ .kind = .shadow_root, .shadow_host = id, .shadow_mode = .open });
            self.out.getMut(id).shadow_root = to;
            try self.children(root, to, depth + 1, null);
        }
        try self.children(from, id, depth, child_choice);
    }
};

fn hasForeign(n: *const dom_runtime_mod.Node) bool {
    for (n.attrs.items) |own| if (own.namespace != null) return true;
    return false;
}

const Attributes = struct {
    maker: *Maker,
    list: std.ArrayList(Attribute) = .empty,

    pub fn put(self: *Attributes, name: []const u8, value: []const u8) !void {
        const own: Attribute = .{ .name = try self.maker.copy(name), .value = try self.maker.copy(value) };
        try self.list.append(self.maker.out.arena.allocator(), own);
    }
};

fn namespaceOf(n: *const dom_runtime_mod.Node) html_mod.Namespace {
    const uri = names.namespaceOf(n) orelse return .other;
    const known = [_]struct { []const u8, html_mod.Namespace }{ .{ names.html, .html }, .{ names.svg, .svg }, .{ names.mathml, .mathml } };
    for (known) |pair| if (std.mem.eql(u8, pair[0], uri)) return pair[1];
    return .other;
}
