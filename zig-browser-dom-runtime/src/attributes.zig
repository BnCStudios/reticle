const std = @import("std");
const dom = @import("dom.zig");
const node_mod = @import("node.zig");
const changed_styles = @import("changed_styles.zig");
const mutation_notify = @import("mutation_notify.zig");
const text_edit = @import("text_edit.zig");
const input_value = @import("input_value.zig");

const Dom = dom.Dom;
const NodeId = node_mod.NodeId;
const DomError = node_mod.DomError;
const noteMetaChange = changed_styles.noteMetaChange;
const noteStyleChange = changed_styles.noteStyleChange;
const notifyAttribute = mutation_notify.notifyAttribute;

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

fn noteDefaultValue(self: *Dom, id: NodeId, name: []const u8, changed: bool) void {
    const n = self.getMut(id) orelse return;
    // A field that got a value of its own does not show the attribute.
    if (!std.mem.eql(u8, name, "value")) return;
    if (n.form_state.value_is_default) n.form_state.forgetValue(self.allocator);
    if (!changed or n.form_state.value != null) return;
    if (text_edit.isTextInput(self, id)) text_edit.defaultValueSet(self, id);
}

/// What an `input` holds, when `name` is an attribute that decides over it.
fn beforeRuleChange(self: *const Dom, id: NodeId, name: []const u8) DomError!?input_value.Before {
    if (!std.ascii.eqlIgnoreCase(name, "type")) {
        for ([_][]const u8{ "min", "max", "step" }) |limit| {
            if (std.ascii.eqlIgnoreCase(name, limit)) break;
        } else return null;
        if (input_value.Type.of(self, id) != .range) return null;
    }
    return input_value.Before.take(self, id);
}

fn afterRuleChange(self: *Dom, id: NodeId, before: ?input_value.Before) DomError!void {
    if (before) |b| try input_value.rulesChanged(self, id, b);
}

pub fn setAttribute(self: *Dom, id: NodeId, name: []const u8, value: []const u8) DomError!void {
    const n = self.getMut(id) orelse return error.InvalidNode;
    if (n.kind != .element) return error.InvalidNode;
    var typed = try beforeRuleChange(self, id, name);
    defer if (typed) |*before| before.deinit(self.allocator);

    for (n.attrs.items) |*a| {
        if (std.ascii.eqlIgnoreCase(a.name, name)) {
            const new_val = try self.allocator.dupe(u8, value);
            const old_val = a.value;
            const attr_name = a.name;
            a.value = new_val;
            defer self.allocator.free(old_val);
            self.markDirty();
            if (std.mem.eql(u8, attr_name, "type")) noteStyleChange(self, id);
            noteMetaChange(self, id);
            try afterRuleChange(self, id, typed);
            noteDefaultValue(self, id, attr_name, !std.mem.eql(u8, old_val, value));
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
    self.markDirty();
    if (std.mem.eql(u8, attr_name, "type")) noteStyleChange(self, id);
    noteMetaChange(self, id);
    try afterRuleChange(self, id, typed);
    noteDefaultValue(self, id, attr_name, value.len > 0);
    try notifyAttribute(self, id, attr_name, null);
}

pub fn removeAttribute(self: *Dom, id: NodeId, name: []const u8) bool {
    const n = self.getMut(id) orelse return false;
    if (n.kind != .element) return false;
    var typed = beforeRuleChange(self, id, name) catch return false;
    defer if (typed) |*before| before.deinit(self.allocator);
    for (n.attrs.items, 0..) |a, idx| {
        if (std.ascii.eqlIgnoreCase(a.name, name)) {
            const old_name = a.name;
            const old_val = a.value;
            _ = n.attrs.orderedRemove(idx);
            defer {
                self.allocator.free(old_name);
                self.allocator.free(old_val);
            }
            self.markDirty();
            if (std.mem.eql(u8, old_name, "type")) noteStyleChange(self, id);
            afterRuleChange(self, id, typed) catch {};
            noteDefaultValue(self, id, old_name, old_val.len > 0);
            notifyAttribute(self, id, old_name, old_val) catch {};
            return true;
        }
    }
    return false;
}
