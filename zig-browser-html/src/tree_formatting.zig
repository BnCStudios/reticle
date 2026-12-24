const std = @import("std");
const tokenizer = @import("tokenizer.zig");
const document = @import("document.zig");
const elements = @import("elements.zig");
const tree_builder = @import("tree_builder.zig");

const NodeId = document.NodeId;
const none = document.none;
const Error = document.Error;
const isSpecialElement = elements.isSpecialElement;
const Builder = tree_builder.Builder;

fn attrsEqual(a: []const tokenizer.Attribute, b: []const tokenizer.Attribute) bool {
    if (a.len != b.len) return false;
    for (a) |xa| {
        var found = false;
        for (b) |xb| {
            if (std.mem.eql(u8, xa.name, xb.name) and std.mem.eql(u8, xa.value, xb.value)) {
                found = true;
                break;
            }
        }
        if (!found) return false;
    }
    return true;
}

const FormattingElementData = struct {
    node_id: NodeId,
    tag: []const u8,
    attrs: []tokenizer.Attribute,
};

pub const FormattingEntry = union(enum) {
    marker,
    element: FormattingElementData,
};

pub fn pushActiveFormattingMarker(self: *Builder) Error!void {
    try self.active_formatting.append(self.arenaAlloc(), .marker);
}

pub fn pushActiveFormattingElement(self: *Builder, node_id: NodeId, tag: []const u8, attrs: []tokenizer.Attribute) Error!void {
    var match_count: usize = 0;
    var earliest_match: ?usize = null;
    var i = self.active_formatting.items.len;
    while (i > 0) {
        i -= 1;
        switch (self.active_formatting.items[i]) {
            .marker => break,
            .element => |el| {
                if (std.mem.eql(u8, el.tag, tag) and attrsEqual(el.attrs, attrs)) {
                    match_count += 1;
                    earliest_match = i;
                }
            },
        }
    }
    if (match_count >= 3) {
        if (earliest_match) |rm_idx| {
            _ = self.active_formatting.orderedRemove(rm_idx);
        }
    }

    if (self.active_formatting.items.len >= self.limits.max_active_formatting) {
        var evict_idx: usize = 0;
        for (self.active_formatting.items, 0..) |entry, idx| {
            if (entry == .element) {
                evict_idx = idx;
                break;
            }
        }
        _ = self.active_formatting.orderedRemove(evict_idx);
    }

    try self.active_formatting.append(self.arenaAlloc(), .{
        .element = .{
            .node_id = node_id,
            .tag = tag,
            .attrs = attrs,
        },
    });
}

pub fn clearActiveFormattingToLastMarker(self: *Builder) void {
    while (self.active_formatting.items.len > 0) {
        const entry = self.active_formatting.pop().?;
        if (entry == .marker) return;
    }
}

pub fn findActiveFormattingTag(self: *Builder, tag: []const u8) ?usize {
    var i = self.active_formatting.items.len;
    while (i > 0) {
        i -= 1;
        switch (self.active_formatting.items[i]) {
            .marker => return null,
            .element => |el| {
                if (std.mem.eql(u8, el.tag, tag)) return i;
            },
        }
    }
    return null;
}

pub fn findActiveFormattingNode(self: *Builder, node_id: NodeId) ?usize {
    var i = self.active_formatting.items.len;
    while (i > 0) {
        i -= 1;
        switch (self.active_formatting.items[i]) {
            .marker => {},
            .element => |el| {
                if (el.node_id == node_id) return i;
            },
        }
    }
    return null;
}

pub fn reconstructActiveFormattingElements(self: *Builder) Error!void {
    if (self.active_formatting.items.len == 0) return;
    var entry_idx = self.active_formatting.items.len - 1;
    switch (self.active_formatting.items[entry_idx]) {
        .marker => return,
        .element => |el| {
            if (self.stackIndexOf(el.node_id) != null) return;
        },
    }

    while (entry_idx > 0) {
        const prev = self.active_formatting.items[entry_idx - 1];
        switch (prev) {
            .marker => break,
            .element => |el| {
                if (self.stackIndexOf(el.node_id) != null) break;
            },
        }
        entry_idx -= 1;
    }

    while (entry_idx < self.active_formatting.items.len) : (entry_idx += 1) {
        switch (self.active_formatting.items[entry_idx]) {
            .marker => {},
            .element => |*el| {
                const cloned_tag = try self.arenaAlloc().dupe(u8, el.tag);
                const cloned_attrs = try self.cloneAttrs(el.attrs);
                const new_id = try self.insertHtmlElement(cloned_tag, cloned_attrs, false);
                el.node_id = new_id;
                el.tag = cloned_tag;
                el.attrs = cloned_attrs;
            },
        }
    }
}

pub fn runAdoptionAgency(self: *Builder, subject: []const u8) Error!void {
    if (self.currentIsHtml(subject) and self.findActiveFormattingNode(self.current()) == null) {
        _ = self.popStack();
        return;
    }

    var outer_loop: usize = 0;
    while (outer_loop < 8) : (outer_loop += 1) {
        const fe_af_idx = self.findActiveFormattingTag(subject) orelse {
            self.anyOtherEndTagInBody(subject);
            return;
        };
        const fe_data = self.active_formatting.items[fe_af_idx].element;
        const fe_id = fe_data.node_id;

        const fe_stack_idx = self.stackIndexOf(fe_id) orelse {
            _ = self.active_formatting.orderedRemove(fe_af_idx);
            return;
        };

        if (!self.hasNodeInDefaultScope(fe_id)) return;

        var fb_stack_idx: ?usize = null;
        var scan = fe_stack_idx + 1;
        while (scan < self.stack.items.len) : (scan += 1) {
            if (isSpecialElement(self.doc.get(self.stack.items[scan]))) {
                fb_stack_idx = scan;
                break;
            }
        }

        if (fb_stack_idx == null) {
            while (self.stack.items.len > fe_stack_idx) {
                _ = self.stack.pop();
            }
            _ = self.active_formatting.orderedRemove(fe_af_idx);
            return;
        }

        const fb_idx = fb_stack_idx.?;
        const furthest_block = self.stack.items[fb_idx];
        const common_ancestor = if (fe_stack_idx > 0) self.stack.items[fe_stack_idx - 1] else self.doc.root;
        var bookmark: usize = fe_af_idx;

        var node_stack_idx = fb_idx;
        var last_node = furthest_block;
        var inner_loop: usize = 0;

        while (true) {
            inner_loop += 1;
            if (node_stack_idx == 0) break;
            node_stack_idx -= 1;
            var node_id = self.stack.items[node_stack_idx];
            if (node_id == fe_id) break;

            var node_af_idx = self.findActiveFormattingNode(node_id);
            if (inner_loop > 3) {
                if (node_af_idx) |rm_idx| {
                    _ = self.active_formatting.orderedRemove(rm_idx);
                    if (rm_idx < bookmark) bookmark -= 1;
                    node_af_idx = null;
                }
            }
            if (node_af_idx == null) {
                _ = self.stack.orderedRemove(node_stack_idx);
                continue;
            }

            const old_af = self.active_formatting.items[node_af_idx.?].element;
            const cloned_tag = try self.arenaAlloc().dupe(u8, old_af.tag);
            const cloned_attrs = try self.cloneAttrs(old_af.attrs);
            const new_el_id = try self.createNode(.{
                .kind = .element,
                .namespace = .html,
                .tag = cloned_tag,
                .attrs = cloned_attrs,
            });
            self.active_formatting.items[node_af_idx.?] = .{
                .element = .{
                    .node_id = new_el_id,
                    .tag = cloned_tag,
                    .attrs = cloned_attrs,
                },
            };
            self.stack.items[node_stack_idx] = new_el_id;
            node_id = new_el_id;

            if (last_node == furthest_block) {
                bookmark = node_af_idx.? + 1;
            }

            self.doc.appendChild(node_id, last_node);
            last_node = node_id;
        }

        const ca_loc = self.appropriateInsertionLocation(common_ancestor);
        self.insertNodeAt(ca_loc, last_node);

        const new_fe_tag = try self.arenaAlloc().dupe(u8, fe_data.tag);
        const new_fe_attrs = try self.cloneAttrs(fe_data.attrs);
        const new_fe_id = try self.createNode(.{
            .kind = .element,
            .namespace = .html,
            .tag = new_fe_tag,
            .attrs = new_fe_attrs,
        });

        while (self.doc.get(furthest_block).first_child != none) {
            const ch = self.doc.get(furthest_block).first_child;
            self.doc.appendChild(new_fe_id, ch);
        }
        self.doc.appendChild(furthest_block, new_fe_id);

        if (self.findActiveFormattingNode(fe_id)) |cur_fe_af_idx| {
            _ = self.active_formatting.orderedRemove(cur_fe_af_idx);
            if (cur_fe_af_idx < bookmark) bookmark -= 1;
        }
        if (bookmark > self.active_formatting.items.len) {
            bookmark = self.active_formatting.items.len;
        }
        try self.active_formatting.insert(self.arenaAlloc(), bookmark, .{
            .element = .{
                .node_id = new_fe_id,
                .tag = new_fe_tag,
                .attrs = new_fe_attrs,
            },
        });

        if (self.stackIndexOf(fe_id)) |cur_fe_s_idx| {
            _ = self.stack.orderedRemove(cur_fe_s_idx);
        }
        if (self.stackIndexOf(furthest_block)) |cur_fb_s_idx| {
            if (self.stack.items.len >= self.limits.max_depth) return error.MaxDepthExceeded;
            try self.stack.insert(self.arenaAlloc(), cur_fb_s_idx + 1, new_fe_id);
        }
    }
}

pub fn anyOtherEndTagInBody(self: *Builder, tag: []const u8) void {
    var idx = self.stack.items.len;
    while (idx > 0) {
        idx -= 1;
        const node_id = self.stack.items[idx];
        const node = self.doc.get(node_id);
        if (node.kind == .element and node.namespace == .html and std.mem.eql(u8, node.tag, tag)) {
            self.generateImpliedEndTags(tag);
            while (self.stack.items.len > 0) {
                const popped = self.stack.pop().?;
                if (popped == node_id) return;
            }
            return;
        }
        if (isSpecialElement(node)) return;
    }
}
