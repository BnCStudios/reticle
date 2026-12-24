const std = @import("std");
const dom = @import("dom.zig");
const node_mod = @import("node.zig");
const changed_styles = @import("changed_styles.zig");
const mutation_notify = @import("mutation_notify.zig");
const focus_mod = @import("focus.zig");

const Dom = dom.Dom;
const NodeId = node_mod.NodeId;
const DomError = node_mod.DomError;
const noteStyleChange = changed_styles.noteStyleChange;
const notifyAttribute = mutation_notify.notifyAttribute;
const revalidateFocus = focus_mod.revalidateFocus;

pub fn getAttribute(self: *const Dom, id: NodeId, name: []const u8) ?[]const u8 {
    const n = self.get(id) orelse return null;
    if (n.kind != .element) return null;
    for (n.attrs.items) |a| {
        if (std.ascii.eqlIgnoreCase(a.name, name)) return a.value;
    }
    return null;
}

pub fn hasAttribute(self: *const Dom, id: NodeId, name: []const u8) bool {
    return self.getAttribute(id, name) != null;
}

pub fn setAttribute(self: *Dom, id: NodeId, name: []const u8, value: []const u8) DomError!void {
    const n = self.getMut(id) orelse return error.InvalidNode;
    if (n.kind != .element) return error.InvalidNode;

    for (n.attrs.items) |*a| {
        if (std.ascii.eqlIgnoreCase(a.name, name)) {
            const new_val = try self.allocator.dupe(u8, value);
            const old_val = a.value;
            const attr_name = a.name;
            a.value = new_val;
            defer self.allocator.free(old_val);
            if (std.ascii.eqlIgnoreCase(attr_name, "disabled") or std.ascii.eqlIgnoreCase(attr_name, "hidden")) {
                revalidateFocus(self);
            }
            self.markDirty();
            if (std.mem.eql(u8, attr_name, "type")) noteStyleChange(self, id);
            try notifyAttribute(self, id, attr_name, old_val);
            return;
        }
    }

    if (n.attrs.items.len >= self.limits.max_attrs_per_node) return error.AttrLimitExceeded;
    const attr_name = blk: {
        const lower_name = try self.allocator.alloc(u8, name.len);
        errdefer self.allocator.free(lower_name);
        for (name, 0..) |c, i| lower_name[i] = std.ascii.toLower(c);
        const dup_val = try self.allocator.dupe(u8, value);
        errdefer self.allocator.free(dup_val);
        try n.attrs.append(self.allocator, .{ .name = lower_name, .value = dup_val });
        break :blk lower_name;
    };
    if (std.ascii.eqlIgnoreCase(attr_name, "disabled") or std.ascii.eqlIgnoreCase(attr_name, "hidden")) {
        revalidateFocus(self);
    }
    self.markDirty();
    if (std.mem.eql(u8, attr_name, "type")) noteStyleChange(self, id);
    try notifyAttribute(self, id, attr_name, null);
}

pub fn removeAttribute(self: *Dom, id: NodeId, name: []const u8) bool {
    const n = self.getMut(id) orelse return false;
    if (n.kind != .element) return false;
    for (n.attrs.items, 0..) |a, idx| {
        if (std.ascii.eqlIgnoreCase(a.name, name)) {
            const old_name = a.name;
            const old_val = a.value;
            _ = n.attrs.orderedRemove(idx);
            defer {
                self.allocator.free(old_name);
                self.allocator.free(old_val);
            }
            revalidateFocus(self);
            self.markDirty();
            if (std.mem.eql(u8, old_name, "type")) noteStyleChange(self, id);
            notifyAttribute(self, id, old_name, old_val) catch {};
            return true;
        }
    }
    return false;
}
