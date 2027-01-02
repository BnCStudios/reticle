const std = @import("std");
const html_mod = @import("html");
const dom_runtime_mod = @import("dom_runtime");
const computed_style = @import("../computed_style.zig");

const Dom = dom_runtime_mod.Dom;
const NodeId = dom_runtime_mod.NodeId;
const none = dom_runtime_mod.none;
const InputType = dom_runtime_mod.input_value.Type;
const forms = dom_runtime_mod.forms;
const shadow = dom_runtime_mod.shadow;
const nextInTree = @import("../bridge/node_lists.zig").nextInTree;

pub const max_serialize_bytes: usize = 16 << 20;

/// Names each element's live node in the serialized page.
pub const node_id_attribute = "data-zbe-nid";
/// Says what the style attribute beside it sets, where that is not its text.
pub const style_attribute = "data-zbe-style";

/// Says which picture an `<img>` or `<iframe>` shows. Without one it is empty.
pub const picture_attribute = "data-zbe-image";

/// Says that a slot was given something, which may be a node that is not in the serialized page. It has
/// a value where `assign` gave it, so that the numbers of the nodes say their order.
pub const filled_slot_attribute = "data-zbe-filled";

/// The slots that were given something, so that they do not show their own content.
pub const FilledSlots = struct {
    ids: std.AutoHashMapUnmanaged(NodeId, void) = .empty,
    /// Where each node is in what `assign` gave to its slot.
    places: std.AutoHashMapUnmanaged(NodeId, u32) = .empty,

    pub fn of(allocator: std.mem.Allocator, doc: *const Dom) !FilledSlots {
        var self: FilledSlots = .{};
        errdefer self.deinit(allocator);
        // The first slot of each name in one shadow tree. The others are never given anything.
        var first: std.StringHashMapUnmanaged(NodeId) = .empty;
        defer first.deinit(allocator);
        var nodes = doc.nodes.iterator();
        while (nodes.next()) |entry| {
            const root = doc.internalShadowRoot(entry.id) orelse continue;
            var child = doc.get(entry.id).?.first_child;
            if (isFilledByHand(doc, entry.id)) {
                while (doc.get(child)) |n| : (child = n.next_sibling) {
                    const slot = shadow.assignedSlot(doc, child, false) orelse continue;
                    if ((try self.ids.getOrPut(allocator, slot)).found_existing) continue;
                    const given = doc.get(slot).?.rare.manual() orelse continue;
                    for (given.nodes.items, 0..) |node, place| try self.places.put(allocator, node, @intCast(place));
                }
                continue;
            }
            first.clearRetainingCapacity();
            var cur = doc.get(root).?.first_child;
            while (cur != none) : (cur = nextInTree(doc, root, cur)) {
                const n = doc.get(cur).?;
                if (n.kind != .element or !std.mem.eql(u8, n.tag, "slot")) continue;
                const known = try first.getOrPut(allocator, shadow.slotName(doc, cur));
                if (!known.found_existing) known.value_ptr.* = cur;
            }
            if (first.count() == 0) continue;
            while (doc.get(child)) |n| : (child = n.next_sibling) {
                const slot = first.get(shadow.nodeSlotName(doc, child) orelse continue) orelse continue;
                try self.ids.put(allocator, slot, {});
            }
        }
        return self;
    }

    pub fn deinit(self: *FilledSlots, allocator: std.mem.Allocator) void {
        self.ids.deinit(allocator);
        self.places.deinit(allocator);
        self.* = undefined;
    }

    /// What the child of a host that is filled by hand says for its slot: the number of the slot, and
    /// the place of the child in it. The children themselves stay in their order, which selectors see.
    /// Without a slot it is "".
    pub fn nameFor(self: *const FilledSlots, buf: *[24]u8, doc: *const Dom, child: NodeId) []const u8 {
        const slot = shadow.assignedSlot(doc, child, false) orelse return "";
        return std.fmt.bufPrint(buf, "{d} {d}", .{ slot, self.places.get(child) orelse 0 }) catch unreachable;
    }
};

/// The renderer finds the slot of a node by its name. Where `assign` fills the slots, each has its number
/// for a name, and a text, which can say no name, is in an element of this kind.
pub const given_text_tag = "zbe-text";

/// Whether the children of an element are in the slots that script gave them to.
pub fn isFilledByHand(doc: *const Dom, host: NodeId) bool {
    const root = doc.internalShadowRoot(host) orelse return false;
    return doc.nodes.at(root).shadow_slot_assignment == .manual;
}

/// Puts the attributes of an element that the renderer sees into `sink`: its number, what is only
/// in the live document, and its own. Pass the returned choice to the children. Null means outside
/// a single select, and `none` means that the select has no choice.
pub fn writeAttributes(allocator: std.mem.Allocator, doc: *const Dom, id: NodeId, files: ?Files, slots: *const FilledSlots, choice: ?NodeId, sink: anytype) !?NodeId {
    const n = doc.get(id).?;
    var number: [24]u8 = undefined;
    try sink.put(node_id_attribute, std.fmt.bufPrint(&number, "{d}", .{id}) catch unreachable);
    if (n.rare.get(.style)) |css| try sink.put(style_attribute, css);
    const is_numbered = std.mem.eql(u8, n.tag, "slot") and isFilledByHand(doc, doc.nodes.at(doc.rootOfTree(id)).shadow_host);
    if (slots.ids.contains(id)) try sink.put(filled_slot_attribute, if (is_numbered) "in-order" else "");
    if (files) |f| if (std.ascii.eqlIgnoreCase(n.tag, "img") or std.mem.eql(u8, n.tag, "iframe")) {
        const picture = f.pictures.get(id);
        try sink.put(picture_attribute, if (picture) |at| std.fmt.bufPrint(&number, "{d}", .{at}) catch unreachable else "");
    };

    const is_given = isFilledByHand(doc, n.parent);
    if (is_given) try sink.put("slot", slots.nameFor(&number, doc, id));
    if (is_numbered) try sink.put("name", std.fmt.bufPrint(&number, "{d}", .{id}) catch unreachable);

    // A field may show something else than its attribute says, such as nothing for no number.
    const kind = InputType.of(doc, id);
    const shows_text = kind != null and kind.?.hasOwnValue() and (n.form_state.value != null or doc.hasAttribute(id, "value"));
    const shown = if (shows_text) try forms.getText(doc, allocator, id) else null;
    defer if (shown) |text| allocator.free(text);
    const checked = if (choice != null and std.mem.eql(u8, n.tag, "option")) choice.? == id else n.form_state.checked;
    for (n.attrs.items) |a| {
        if (isOwn(a.name)) continue;
        if (is_given and std.mem.eql(u8, a.name, "slot")) continue;
        if (is_numbered and std.mem.eql(u8, a.name, "name")) continue;
        // In the markup it would make a shadow root, as only the page's own parser may.
        if (std.mem.eql(u8, n.tag, "template") and std.ascii.eqlIgnoreCase(a.name, "shadowrootmode") and isShadowMode(a.value)) continue;
        if (shown != null and std.ascii.eqlIgnoreCase(a.name, "value")) continue;
        if (checked != null and std.ascii.eqlIgnoreCase(a.name, "checked")) continue;
        try sink.put(a.name, a.value);
    }
    if (shown) |text| try sink.put("value", text);
    if (checked orelse false) try sink.put("checked", "");
    if (!std.mem.eql(u8, n.tag, "select")) return choice;
    if (forms.hasSeveral(doc, id)) return null;
    const chosen = forms.nextChosen(doc, id, null) orelse none;
    if (chosen == none) try sink.put("data-zbe-no-choice", "");
    return chosen;
}

const MarkupSink = struct {
    allocator: std.mem.Allocator,
    out: *std.ArrayList(u8),

    fn put(self: MarkupSink, name: []const u8, value: []const u8) !void {
        try self.out.append(self.allocator, ' ');
        try self.out.appendSlice(self.allocator, name);
        try self.out.appendSlice(self.allocator, "=\"");
        try appendEscapedAttr(self.allocator, self.out, value);
        try self.out.append(self.allocator, '"');
    }
};

const own_attributes = [_][]const u8{ node_id_attribute, style_attribute, picture_attribute, filled_slot_attribute, "data-zbe-no-choice" };

fn isOwn(name: []const u8) bool {
    for (own_attributes) |own| if (std.ascii.eqlIgnoreCase(name, own)) return true;
    return false;
}

fn isShadowMode(value: []const u8) bool {
    return std.ascii.eqlIgnoreCase(value, "open") or std.ascii.eqlIgnoreCase(value, "closed");
}

/// What elements have loaded, by their number.
pub const Files = struct {
    /// Null when no policy forbids any.
    styles: ?*const computed_style.StyleDecisions,
    pictures: *const std.AutoHashMapUnmanaged(NodeId, usize),
};

/// The document as HTML. Each element has the number of its node, and form controls have the state
/// that people see. Shadow trees are there as `<template shadowrootmode>`, closed ones too.
pub fn serializeDomForRender(allocator: std.mem.Allocator, doc: *const Dom) ![]u8 {
    return serialize(allocator, doc, null);
}

pub fn serializeWithFiles(allocator: std.mem.Allocator, doc: *const Dom, files: Files) ![]u8 {
    return serialize(allocator, doc, files);
}

fn serialize(allocator: std.mem.Allocator, doc: *const Dom, files: ?Files) ![]u8 {
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(allocator);
    var slots: FilledSlots = try .of(allocator, doc);
    defer slots.deinit(allocator);
    if (doc.root != none) try serializeNodeRec(allocator, doc, doc.root, &out, 0, files, &slots, null);
    return out.toOwnedSlice(allocator);
}

fn serializeNodeRec(
    allocator: std.mem.Allocator,
    doc: *const Dom,
    id: NodeId,
    out: *std.ArrayList(u8),
    depth: usize,
    files: ?Files,
    slots: *const FilledSlots,
    choice: ?NodeId,
) !void {
    if (depth > doc.limits.max_depth) return;
    if (out.items.len >= max_serialize_bytes) return error.SerializeLimitExceeded;

    const n = doc.get(id) orelse return;
    switch (n.kind) {
        .document => {
            var child = n.first_child;
            while (child != none) {
                try serializeNodeRec(allocator, doc, child, out, depth + 1, files, slots, null);
                child = doc.nodes.at(child).next_sibling;
            }
        },
        .doctype => {
            try out.appendSlice(allocator, "<!doctype html>");
        },
        .text => {
            try appendEscapedText(allocator, out, n.text);
        },
        .comment, .processing_instruction => {},
        .element => {
            // Skip <script> content when serializing for visual layout/rendering.
            if (std.mem.eql(u8, n.tag, "script")) return;

            try out.append(allocator, '<');
            try out.appendSlice(allocator, n.tag);

            const sink: MarkupSink = .{ .allocator = allocator, .out = out };
            const child_choice = try writeAttributes(allocator, doc, id, files, slots, choice, sink);
            try out.append(allocator, '>');

            if (!html_mod.tree.isVoidElement(n.tag)) {
                if (std.mem.eql(u8, n.tag, "style")) {
                    // Emit raw CSS text inside <style> without HTML entity escaping.
                    const applies = computed_style.styleApplies(if (files) |f| f.styles else null, id);
                    var child = if (applies) n.first_child else none;
                    while (child != none) {
                        const cn = doc.get(child) orelse break;
                        if (cn.kind == .text) try out.appendSlice(allocator, cn.text);
                        child = cn.next_sibling;
                    }
                } else {
                    // The parser drops a line feed here, so that the first one of the text stays.
                    const is_textarea = std.mem.eql(u8, n.tag, "textarea");
                    if (is_textarea or std.mem.eql(u8, n.tag, "pre") or std.mem.eql(u8, n.tag, "listing")) try out.append(allocator, '\n');
                    const live_text = if (is_textarea) n.form_state.value else null;
                    if (live_text) |text| try appendEscapedText(allocator, out, text);
                    if (doc.internalShadowRoot(id)) |root| if (depth < doc.limits.max_depth) {
                        try out.appendSlice(allocator, "<template shadowrootmode=\"open\">");
                        try serializeNodeRec(allocator, doc, root, out, depth + 1, files, slots, null);
                        try out.appendSlice(allocator, "</template>");
                    };
                    var child = if (live_text == null) n.first_child else none;
                    const is_by_hand = isFilledByHand(doc, id);
                    while (doc.get(child)) |c| : (child = c.next_sibling) {
                        if (!is_by_hand or c.kind != .text) {
                            try serializeNodeRec(allocator, doc, child, out, depth + 1, files, slots, child_choice);
                            continue;
                        }
                        var name: [24]u8 = undefined;
                        const slot = slots.nameFor(&name, doc, child);
                        if (slot.len == 0) continue;
                        try out.appendSlice(allocator, "<" ++ given_text_tag);
                        try sink.put("slot", slot);
                        try out.append(allocator, '>');
                        try appendEscapedText(allocator, out, c.text);
                        try out.appendSlice(allocator, "</" ++ given_text_tag ++ ">");
                    }
                }
                try out.appendSlice(allocator, "</");
                try out.appendSlice(allocator, n.tag);
                try out.append(allocator, '>');
            }
        },
    }
}

fn appendEscapedText(allocator: std.mem.Allocator, out: *std.ArrayList(u8), s: []const u8) !void {
    for (s) |c| {
        switch (c) {
            '&' => try out.appendSlice(allocator, "&amp;"),
            '<' => try out.appendSlice(allocator, "&lt;"),
            '>' => try out.appendSlice(allocator, "&gt;"),
            else => try out.append(allocator, c),
        }
    }
}

fn appendEscapedAttr(allocator: std.mem.Allocator, out: *std.ArrayList(u8), s: []const u8) !void {
    for (s) |c| {
        switch (c) {
            '&' => try out.appendSlice(allocator, "&amp;"),
            '"' => try out.appendSlice(allocator, "&quot;"),
            '<' => try out.appendSlice(allocator, "&lt;"),
            '>' => try out.appendSlice(allocator, "&gt;"),
            else => try out.append(allocator, c),
        }
    }
}
