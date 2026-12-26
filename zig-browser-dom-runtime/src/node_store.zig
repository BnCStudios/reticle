const std = @import("std");
const changed_files = @import("changed_files.zig");
const dom = @import("dom.zig");
const node_mod = @import("node.zig");

const Dom = dom.Dom;
const NodeId = node_mod.NodeId;
const none = node_mod.none;
const DomError = node_mod.DomError;
const Node = node_mod.Node;

pub fn allocNode(self: *Dom, node: Node) DomError!NodeId {
    if (self.nodes.items.len >= self.limits.max_nodes) return error.NodeLimitExceeded;
    const id: NodeId = @intCast(self.nodes.items.len);
    try self.nodes.append(self.allocator, node);
    return id;
}

pub fn rollbackNodes(self: *Dom, saved_len: usize) void {
    while (self.nodes.items.len > saved_len) {
        var last = self.nodes.pop().?;
        last.deinit(self.allocator);
    }
}

pub fn createElement(self: *Dom, tag: []const u8) DomError!NodeId {
    if (tag.len == 0) return error.InvalidNode;
    const lower = try self.allocator.alloc(u8, tag.len);
    errdefer self.allocator.free(lower);
    for (tag, 0..) |c, i| lower[i] = std.ascii.toLower(c);
    const id = try allocNode(self, .{ .kind = .element, .tag = lower });
    self.markDirty();
    return id;
}

pub fn createTextNode(self: *Dom, text: []const u8) DomError!NodeId {
    const dup: []u8 = if (text.len > 0) try self.allocator.dupe(u8, text) else &.{};
    errdefer if (dup.len > 0) self.allocator.free(dup);
    const id = try allocNode(self, .{ .kind = .text, .text = dup });
    self.markDirty();
    return id;
}

pub fn createComment(self: *Dom, text: []const u8) DomError!NodeId {
    const dup: []u8 = if (text.len > 0) try self.allocator.dupe(u8, text) else &.{};
    errdefer if (dup.len > 0) self.allocator.free(dup);
    const id = try allocNode(self, .{ .kind = .comment, .text = dup });
    self.markDirty();
    return id;
}

pub fn createDocumentFragment(self: *Dom) DomError!NodeId {
    const id = try allocNode(self, .{
        .kind = .document,
        .is_document_fragment = true,
    });
    self.markDirty();
    return id;
}

pub fn cloneNode(self: *Dom, node_id: NodeId, deep: bool) DomError!NodeId {
    _ = self.get(node_id) orelse return error.InvalidNode;
    const saved_len = self.nodes.items.len;
    errdefer rollbackNodes(self, saved_len);

    const cloned = try cloneNodeRec(self, node_id, deep, 0);
    changed_files.noteMade(self, saved_len);
    self.markDirty();
    return cloned;
}

fn cloneNodeRec(self: *Dom, src_id: NodeId, deep: bool, depth: usize) DomError!NodeId {
    if (depth > self.limits.max_depth) return error.NestingLimitExceeded;
    const src_snapshot = self.get(src_id) orelse return error.InvalidNode;
    if (src_snapshot.isShadowRoot()) return error.NotSupportedError;
    const kind = src_snapshot.kind;
    const is_frag = src_snapshot.is_document_fragment;
    const attr_count = src_snapshot.attrs.items.len;

    var cloned = Node{
        .kind = kind,
        .is_document_fragment = is_frag,
    };
    var transferred = false;
    errdefer if (!transferred) cloned.deinit(self.allocator);

    if (src_snapshot.tag.len > 0) {
        cloned.tag = try self.allocator.dupe(u8, src_snapshot.tag);
    }
    if (src_snapshot.namespace.len > 0) {
        cloned.namespace = try self.allocator.dupe(u8, src_snapshot.namespace);
    }
    cloned.has_no_namespace = src_snapshot.has_no_namespace;
    cloned.script.is_started = src_snapshot.script.is_started;
    if (src_snapshot.nonce) |nonce| cloned.nonce = try self.allocator.dupe(u8, nonce);
    if (src_snapshot.text.len > 0) {
        cloned.text = try self.allocator.dupe(u8, src_snapshot.text);
    }
    if (src_snapshot.form_state.value) |fv| {
        cloned.form_state.value = try self.allocator.dupe(u8, fv);
        cloned.form_state.value_is_default = src_snapshot.form_state.value_is_default;
    }
    cloned.form_state.checked = src_snapshot.form_state.checked;
    cloned.form_state.selected_index = src_snapshot.form_state.selected_index;
    cloned.form_state.disabled = src_snapshot.form_state.disabled;

    if (attr_count > self.limits.max_attrs_per_node) return error.AttrLimitExceeded;
    try cloned.attrs.ensureTotalCapacity(self.allocator, attr_count);
    for (self.nodes.items[src_id].attrs.items) |a| {
        cloned.attrs.appendAssumeCapacity(try a.copy(self.allocator));
    }

    if (self.nodes.items[src_id].style_text) |css| cloned.style_text = try self.allocator.dupe(u8, css);

    const new_id = try allocNode(self, cloned);
    transferred = true;

    // Clone a clonable shadow root attached to a shadow host per WHATWG DOM.
    const src_sr_id = self.nodes.items[src_id].shadow_root;
    if (src_sr_id != none) {
        if (self.get(src_sr_id)) |src_sr| {
            if (src_sr.isShadowRoot() and src_sr.shadow_clonable) {
                const sr_mode = src_sr.shadow_mode;
                const sr_delegates = src_sr.shadow_delegates_focus;
                const sr_serializable = src_sr.shadow_serializable;
                const cloned_sr_id = try allocNode(self, .{
                    .kind = .document,
                    .is_shadow_root = true,
                    .shadow_mode = sr_mode,
                    .shadow_host = new_id,
                    .shadow_delegates_focus = sr_delegates,
                    .shadow_clonable = true,
                    .shadow_serializable = sr_serializable,
                });
                self.getMut(new_id).?.shadow_root = cloned_sr_id;

                var sr_child = self.nodes.items[src_sr_id].first_child;
                while (sr_child != none) {
                    const next_sr_child = self.nodes.items[sr_child].next_sibling;
                    const child_clone = try cloneNodeRec(self, sr_child, true, depth + 1);
                    const sr_mut = self.getMut(cloned_sr_id).?;
                    const last = sr_mut.last_child;
                    if (last != none) {
                        self.getMut(last).?.next_sibling = child_clone;
                    } else {
                        sr_mut.first_child = child_clone;
                    }
                    sr_mut.last_child = child_clone;
                    const c_mut = self.getMut(child_clone).?;
                    c_mut.parent = cloned_sr_id;
                    c_mut.prev_sibling = last;
                    c_mut.next_sibling = none;

                    sr_child = next_sr_child;
                }
            }
        }
    }

    if (deep) {
        var child = self.nodes.items[src_id].first_child;
        while (child != none) {
            const next_child = self.nodes.items[child].next_sibling;
            const child_clone = try cloneNodeRec(self, child, true, depth + 1);
            // Link child directly into detached clone without emitting live observer noise.
            const p_mut = self.getMut(new_id).?;
            const last = p_mut.last_child;
            if (last != none) {
                self.getMut(last).?.next_sibling = child_clone;
            } else {
                p_mut.first_child = child_clone;
            }
            p_mut.last_child = child_clone;
            const c_mut = self.getMut(child_clone).?;
            c_mut.parent = new_id;
            c_mut.prev_sibling = last;
            c_mut.next_sibling = none;

            child = next_child;
        }
    }
    return new_id;
}
