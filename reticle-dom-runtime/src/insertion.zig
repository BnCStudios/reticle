const std = @import("std");
const documents = @import("documents.zig");
const dom = @import("dom.zig");
const node_mod = @import("node.zig");
const node_position = @import("node_position.zig");
const changed_styles = @import("changed_styles.zig");
const text_content = @import("text_content.zig");
const mutation_notify = @import("mutation_notify.zig");
const focus_mod = @import("focus.zig");
const frame_documents = @import("frame_documents.zig");

const Dom = dom.Dom;
const NodeId = node_mod.NodeId;
const none = node_mod.none;
const DomError = node_mod.DomError;
const InsertPosition = node_mod.InsertPosition;
const isHostIncludingAncestor = node_position.isHostIncludingAncestor;
const validateInsertChildDepth = node_position.validateInsertChildDepth;
const noteStyleChange = changed_styles.noteStyleChange;
const noteInsertedStyles = changed_styles.noteInsertedStyles;
const collectDirectChildren = text_content.collectDirectChildren;
const removeAllChildren = text_content.removeAllChildren;
const notifyChildList = mutation_notify.notifyChildList;
const leave = frame_documents.leave;
const otherView = frame_documents.otherView;
const revalidateFocus = focus_mod.revalidateFocus;

pub fn detach(self: *Dom, child_id: NodeId) void {
    const child = self.getMut(child_id) orelse return;
    const old_parent_id = child.parent;
    if (old_parent_id == none) return;
    mutation_notify.noteRemoval(self, old_parent_id, child_id);
    if (self.nodes.windows.count() > 0) self.nodes.is_frame_due = true;

    const prev = child.prev_sibling;
    const next = child.next_sibling;
    if (prev != none) {
        if (self.getMut(prev)) |p| p.next_sibling = next;
    } else if (self.getMut(old_parent_id)) |op| {
        op.first_child = next;
    }
    if (next != none) {
        if (self.getMut(next)) |nx| nx.prev_sibling = prev;
    } else if (self.getMut(old_parent_id)) |op| {
        op.last_child = prev;
    }
    const c = self.getMut(child_id).?;
    c.parent = none;
    c.prev_sibling = none;
    c.next_sibling = none;
    changed_styles.noteTypeChange(self, old_parent_id);
}

fn validateFragmentTransfer(self: *const Dom, parent_id: NodeId, frag_id: NodeId) DomError!void {
    if (parent_id == frag_id) return error.HierarchyRequestError;
    if (isHostIncludingAncestor(self, frag_id, parent_id)) return error.HierarchyRequestError;
    const frag = self.get(frag_id) orelse return error.InvalidNode;
    var child = frag.first_child;
    while (child != none) {
        const cn = self.get(child) orelse return error.InvalidNode;
        if (cn.kind == .document and !cn.is_document_fragment) return error.HierarchyRequestError;
        if (isHostIncludingAncestor(self, child, parent_id)) return error.HierarchyRequestError;
        try validateInsertChildDepth(self, parent_id, child);
        child = cn.next_sibling;
    }
}

fn transferFragmentChildrenBefore(
    self: *Dom,
    parent_id: NodeId,
    frag_id: NodeId,
    ref_child: NodeId,
) DomError!void {
    try validateFragmentTransfer(self, parent_id, frag_id);

    var moved: std.ArrayList(NodeId) = .empty;
    defer moved.deinit(self.allocator);
    try collectDirectChildren(self, frag_id, &moved);
    if (moved.items.len == 0) return;
    for (moved.items) |id| try documents.adopt(self, id, documents.documentOf(self, parent_id));

    for (moved.items) |id| detach(self, id);

    // Splice moved chain into parent before ref_child (or at end if ref_child == none).
    const prev_sib: NodeId = if (ref_child != none)
        self.get(ref_child).?.prev_sibling
    else
        self.get(parent_id).?.last_child;

    const first_moved = moved.items[0];
    const last_moved = moved.items[moved.items.len - 1];

    for (moved.items, 0..) |mid, idx| {
        const mn = self.getMut(mid).?;
        mn.parent = parent_id;
        mn.prev_sibling = if (idx == 0) prev_sib else moved.items[idx - 1];
        mn.next_sibling = if (idx + 1 < moved.items.len) moved.items[idx + 1] else ref_child;
    }

    if (prev_sib != none) {
        self.getMut(prev_sib).?.next_sibling = first_moved;
    } else {
        self.getMut(parent_id).?.first_child = first_moved;
    }

    if (ref_child != none) {
        self.getMut(ref_child).?.prev_sibling = last_moved;
    } else {
        self.getMut(parent_id).?.last_child = last_moved;
    }

    revalidateFocus(self);
    self.markDirty();
    noteStyleChange(self, parent_id);
    for (moved.items) |id| noteInsertedStyles(self, id);

    try notifyChildList(self, frag_id, &.{}, moved.items, none, none);
    try notifyChildList(self, parent_id, moved.items, &.{}, prev_sib, ref_child);
}

pub fn appendChild(self: *Dom, parent_id: NodeId, child_id: NodeId) DomError!void {
    const p = self.get(parent_id) orelse return error.InvalidNode;
    const c_prev_state = self.get(child_id) orelse return error.InvalidNode;
    if (p.kind != .document and p.kind != .element) return error.HierarchyRequestError;

    if (c_prev_state.givesItsChildren()) {
        return transferFragmentChildrenBefore(self, parent_id, child_id, none);
    }
    if (c_prev_state.kind == .document) return error.HierarchyRequestError;
    if (isHostIncludingAncestor(self, child_id, parent_id)) return error.HierarchyRequestError;
    try validateInsertChildDepth(self, parent_id, child_id);
    const left = otherView(self, child_id);
    try documents.adopt(self, child_id, documents.documentOf(self, parent_id));
    try leave(left, child_id);

    const old_parent = c_prev_state.parent;
    const old_prev = c_prev_state.prev_sibling;
    const old_next = c_prev_state.next_sibling;

    detach(self, child_id);
    if (old_parent != none) {
        const removed_arr = [_]NodeId{child_id};
        try notifyChildList(self, old_parent, &.{}, &removed_arr, old_prev, old_next);
    }

    const parent = self.getMut(parent_id).?;
    const last = parent.last_child;
    if (last != none) {
        self.getMut(last).?.next_sibling = child_id;
    } else {
        parent.first_child = child_id;
    }
    parent.last_child = child_id;

    const child = self.getMut(child_id).?;
    child.parent = parent_id;
    child.prev_sibling = last;
    child.next_sibling = none;
    revalidateFocus(self);
    self.markDirty();

    noteStyleChange(self, parent_id);
    noteInsertedStyles(self, child_id);

    const added_arr = [_]NodeId{child_id};
    try notifyChildList(self, parent_id, &added_arr, &.{}, last, none);
}

pub fn insertBefore(self: *Dom, parent_id: NodeId, new_child: NodeId, ref_child: NodeId) DomError!void {
    if (ref_child == none) return self.appendChild(parent_id, new_child);
    const p = self.get(parent_id) orelse return error.InvalidNode;
    const c_prev_state = self.get(new_child) orelse return error.InvalidNode;
    const ref = self.get(ref_child) orelse return error.NotFoundError;
    if (p.kind != .document and p.kind != .element) return error.HierarchyRequestError;
    if (ref.parent != parent_id) return error.NotFoundError;

    if (c_prev_state.givesItsChildren()) {
        return transferFragmentChildrenBefore(self, parent_id, new_child, ref_child);
    }
    if (c_prev_state.kind == .document) return error.HierarchyRequestError;
    if (isHostIncludingAncestor(self, new_child, parent_id)) return error.HierarchyRequestError;
    if (new_child == ref_child) return;
    try validateInsertChildDepth(self, parent_id, new_child);
    const left = otherView(self, new_child);
    try documents.adopt(self, new_child, documents.documentOf(self, parent_id));
    try leave(left, new_child);

    const old_parent = c_prev_state.parent;
    const old_prev = c_prev_state.prev_sibling;
    const old_next = c_prev_state.next_sibling;

    detach(self, new_child);
    if (old_parent != none) {
        const removed_arr = [_]NodeId{new_child};
        try notifyChildList(self, old_parent, &.{}, &removed_arr, old_prev, old_next);
    }

    const ref_mut = self.getMut(ref_child).?;
    const prev = ref_mut.prev_sibling;
    ref_mut.prev_sibling = new_child;

    const child = self.getMut(new_child).?;
    child.parent = parent_id;
    child.prev_sibling = prev;
    child.next_sibling = ref_child;

    if (prev != none) {
        self.getMut(prev).?.next_sibling = new_child;
    } else {
        self.getMut(parent_id).?.first_child = new_child;
    }
    revalidateFocus(self);
    self.markDirty();

    noteStyleChange(self, parent_id);
    noteInsertedStyles(self, new_child);

    const added_arr = [_]NodeId{new_child};
    try notifyChildList(self, parent_id, &added_arr, &.{}, prev, ref_child);
}

pub fn replaceChild(self: *Dom, parent_id: NodeId, new_child: NodeId, old_child: NodeId) DomError!NodeId {
    const p = self.get(parent_id) orelse return error.InvalidNode;
    const nc = self.get(new_child) orelse return error.InvalidNode;
    const oc = self.get(old_child) orelse return error.NotFoundError;
    if (p.kind != .document and p.kind != .element) return error.HierarchyRequestError;
    if (oc.parent != parent_id) return error.NotFoundError;
    if (new_child == old_child) return old_child;

    const prev_sib = oc.prev_sibling;
    const next_sib = oc.next_sibling;

    if (nc.givesItsChildren()) {
        try validateFragmentTransfer(self, parent_id, new_child);

        var moved: std.ArrayList(NodeId) = .empty;
        defer moved.deinit(self.allocator);
        try collectDirectChildren(self, new_child, &moved);
        for (moved.items) |id| try documents.adopt(self, id, documents.documentOf(self, parent_id));

        // Detach old_child first.
        detach(self, old_child);

        if (moved.items.len > 0) {
            for (moved.items) |id| detach(self, id);

            const first_moved = moved.items[0];
            const last_moved = moved.items[moved.items.len - 1];
            for (moved.items, 0..) |mid, idx| {
                const mn = self.getMut(mid).?;
                mn.parent = parent_id;
                mn.prev_sibling = if (idx == 0) prev_sib else moved.items[idx - 1];
                mn.next_sibling = if (idx + 1 < moved.items.len) moved.items[idx + 1] else next_sib;
            }
            if (prev_sib != none) {
                self.getMut(prev_sib).?.next_sibling = first_moved;
            } else {
                self.getMut(parent_id).?.first_child = first_moved;
            }
            if (next_sib != none) {
                self.getMut(next_sib).?.prev_sibling = last_moved;
            } else {
                self.getMut(parent_id).?.last_child = last_moved;
            }
        }

        revalidateFocus(self);
        self.markDirty();
        for (moved.items) |id| noteInsertedStyles(self, id);

        if (moved.items.len > 0) {
            try notifyChildList(self, new_child, &.{}, moved.items, none, none);
        }
        const removed_arr = [_]NodeId{old_child};
        try notifyChildList(self, parent_id, moved.items, &removed_arr, prev_sib, next_sib);
        return old_child;
    }

    if (nc.kind == .document) return error.HierarchyRequestError;
    if (isHostIncludingAncestor(self, new_child, parent_id)) return error.HierarchyRequestError;
    try validateInsertChildDepth(self, parent_id, new_child);
    const left = otherView(self, new_child);
    try documents.adopt(self, new_child, documents.documentOf(self, parent_id));
    try leave(left, new_child);

    const old_nc_parent = nc.parent;
    const old_nc_prev = nc.prev_sibling;
    const old_nc_next = nc.next_sibling;

    // If new_child was adjacent to old_child, recompute insertion anchors after detaching new_child.
    detach(self, new_child);
    if (old_nc_parent != none) {
        const removed_nc = [_]NodeId{new_child};
        try notifyChildList(self, old_nc_parent, &.{}, &removed_nc, old_nc_prev, old_nc_next);
    }

    const oc_after = self.get(old_child).?;
    const anchor_prev = oc_after.prev_sibling;
    const anchor_next = oc_after.next_sibling;
    detach(self, old_child);

    const new_mut = self.getMut(new_child).?;
    new_mut.parent = parent_id;
    new_mut.prev_sibling = anchor_prev;
    new_mut.next_sibling = anchor_next;

    if (anchor_prev != none) {
        self.getMut(anchor_prev).?.next_sibling = new_child;
    } else {
        self.getMut(parent_id).?.first_child = new_child;
    }
    if (anchor_next != none) {
        self.getMut(anchor_next).?.prev_sibling = new_child;
    } else {
        self.getMut(parent_id).?.last_child = new_child;
    }

    revalidateFocus(self);
    self.markDirty();

    noteInsertedStyles(self, new_child);

    const added_arr = [_]NodeId{new_child};
    const removed_arr = [_]NodeId{old_child};
    try notifyChildList(self, parent_id, &added_arr, &removed_arr, anchor_prev, anchor_next);
    return old_child;
}

/// Puts what is in a fragment into the place of all children of a node, which is one change for those
/// who observe it (DOM, "replace all").
pub fn replaceContents(self: *Dom, parent_id: NodeId, frag_id: NodeId) DomError!void {
    if (self.get(parent_id) == null or !(self.get(frag_id) orelse return error.InvalidNode).givesItsChildren()) return error.InvalidNode;
    try validateFragmentTransfer(self, parent_id, frag_id);
    var removed: std.ArrayList(NodeId) = .empty;
    defer removed.deinit(self.allocator);
    if (self.nodes.observers.items.len > 0) try collectDirectChildren(self, parent_id, &removed);
    var added: std.ArrayList(NodeId) = .empty;
    defer added.deinit(self.allocator);
    try collectDirectChildren(self, frag_id, &added);
    for (added.items) |id| try documents.adopt(self, id, documents.documentOf(self, parent_id));

    removeAllChildren(self, parent_id);
    for (added.items, 0..) |id, i| {
        detach(self, id);
        const n = self.getMut(id).?;
        n.parent = parent_id;
        n.prev_sibling = if (i == 0) none else added.items[i - 1];
        if (i == 0) self.getMut(parent_id).?.first_child = id else self.getMut(added.items[i - 1]).?.next_sibling = id;
        self.getMut(parent_id).?.last_child = id;
    }
    revalidateFocus(self);
    self.markDirty();
    noteStyleChange(self, parent_id);
    for (added.items) |id| noteInsertedStyles(self, id);
    try notifyChildList(self, frag_id, &.{}, added.items, none, none);
    try notifyChildList(self, parent_id, added.items, removed.items, none, none);
}

pub fn removeChild(self: *Dom, parent_id: NodeId, child_id: NodeId) DomError!NodeId {
    _ = self.get(parent_id) orelse return error.InvalidNode;
    const child = self.get(child_id) orelse return error.NotFoundError;
    if (child.parent != parent_id) return error.NotFoundError;
    if (otherView(self, parent_id)) |view| return view.removeChild(parent_id, child_id);
    const old_prev = child.prev_sibling;
    const old_next = child.next_sibling;
    detach(self, child_id);
    revalidateFocus(self);
    self.markDirty();

    const removed_arr = [_]NodeId{child_id};
    try notifyChildList(self, parent_id, &.{}, &removed_arr, old_prev, old_next);
    return child_id;
}

pub fn insertAdjacentElement(
    self: *Dom,
    target_id: NodeId,
    position: InsertPosition,
    element_id: NodeId,
) DomError!NodeId {
    const target = self.get(target_id) orelse return error.InvalidNode;
    if (target.kind != .element) return error.InvalidNode;
    const elem = self.get(element_id) orelse return error.InvalidNode;
    if (elem.kind != .element) return error.InvalidNode;

    switch (position) {
        .beforebegin => {
            const parent_id = target.parent;
            if (parent_id == none) return error.HierarchyRequestError;
            const parent = self.get(parent_id) orelse return error.HierarchyRequestError;
            if (parent.kind == .document and !parent.is_document_fragment) return error.HierarchyRequestError;
            try self.insertBefore(parent_id, element_id, target_id);
        },
        .afterbegin => {
            try self.insertBefore(target_id, element_id, target.first_child);
        },
        .beforeend => {
            try self.appendChild(target_id, element_id);
        },
        .afterend => {
            const parent_id = target.parent;
            if (parent_id == none) return error.HierarchyRequestError;
            const parent = self.get(parent_id) orelse return error.HierarchyRequestError;
            if (parent.kind == .document and !parent.is_document_fragment) return error.HierarchyRequestError;
            try self.insertBefore(parent_id, element_id, target.next_sibling);
        },
    }
    return element_id;
}
