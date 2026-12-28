const std = @import("std");
const dom = @import("dom.zig");
const node_mod = @import("node.zig");
const changed_files = @import("changed_files.zig");
const changed_scripts = @import("changed_scripts.zig");
const changed_styles = @import("changed_styles.zig");
const mutation_notify = @import("mutation_notify.zig");
const names = @import("names.zig");
const style_attributes = @import("style_attributes.zig");
const style_sheets = @import("style_sheets.zig");
const text_edit = @import("text_edit.zig");
const input_value = @import("input_value.zig");
const text_limit = @import("text_limit.zig");

const Attr = node_mod.Attr;
const Dom = dom.Dom;
const Node = node_mod.Node;
const NodeId = node_mod.NodeId;
const DomError = node_mod.DomError;
const noteMetaChange = changed_styles.noteMetaChange;
const noteTypeChange = changed_styles.noteTypeChange;
const styleChanged = style_attributes.changed;
const notifyAttribute = mutation_notify.notifyAttribute;

/// The place of the attribute that the engine means by `name`: only one without a namespace unless the
/// name has a prefix. As for scripts, the case of the letters only does not matter in HTML.
fn placeOf(n: *const Node, name: []const u8) ?usize {
    const any_namespace = std.mem.indexOfScalar(u8, name, ':') != null;
    const in_small_letters = names.foldsCase(n);
    for (n.attrs.items, 0..) |a, i| {
        if (a.namespace != null and !any_namespace) continue;
        if (if (in_small_letters) std.ascii.eqlIgnoreCase(a.name, name) else std.mem.eql(u8, a.name, name)) return i;
    }
    return null;
}

/// The place of the attribute that script means by `name`, whatever its namespace. As in Chrome, one
/// with a prefix comes last and only by its exact name.
pub fn find(n: *const Node, name: []const u8) ?usize {
    const in_small_letters = names.foldsCase(n);
    var prefixed: ?usize = null;
    for (n.attrs.items, 0..) |a, i| {
        if (a.name.len != name.len) continue;
        if (a.prefix() != null) {
            if (prefixed == null and std.mem.eql(u8, a.name, name)) prefixed = i;
        } else if (if (in_small_letters) isLowered(a.name, name) else std.mem.eql(u8, a.name, name)) return i;
    }
    return prefixed;
}

fn isLowered(lower: []const u8, name: []const u8) bool {
    for (lower, name) |own, wanted| if (own != std.ascii.toLower(wanted)) return false;
    return true;
}

pub fn findNs(n: *const Node, namespace: ?[]const u8, local: []const u8) ?usize {
    for (n.attrs.items, 0..) |a, i| {
        const uri = a.uri() orelse {
            if (namespace == null and std.mem.eql(u8, a.name, local)) return i;
            continue;
        };
        if (std.mem.eql(u8, a.localName(), local) and std.mem.eql(u8, uri, namespace orelse continue)) return i;
    }
    return null;
}

pub fn getAttribute(self: *const Dom, id: NodeId, name: []const u8) ?[]const u8 {
    const n = self.get(id) orelse return null;
    if (n.kind != .element) return null;
    return n.attrs.items[placeOf(n, name) orelse return null].value;
}

pub fn hasAttribute(self: *const Dom, id: NodeId, name: []const u8) bool {
    return self.getAttribute(id, name) != null;
}

fn noteChange(self: *Dom) void {
    self.markDirty();
    self.attribute_changes +%= 1;
    self.nodes.attribute_changes +%= 1;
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
    const n = self.get(id) orelse return error.InvalidNode;
    if (n.kind != .element) return error.InvalidNode;
    if (placeOf(n, name)) |i| return setAttributeAt(self, id, i, value);
    if (!names.foldsCase(n)) return add(self, id, name, value, null);
    const lower = try std.ascii.allocLowerString(self.allocator, name);
    defer self.allocator.free(lower);
    try add(self, id, lower, value, null);
}

/// The attribute keeps the prefix that it has.
pub fn setAttributeNs(self: *Dom, id: NodeId, namespace: ?[]const u8, name: []const u8, value: []const u8) DomError!void {
    const n = self.get(id) orelse return error.InvalidNode;
    if (n.kind != .element) return error.InvalidNode;
    const local = if (namespace == null) name else name[if (std.mem.indexOfScalar(u8, name, ':')) |colon| colon + 1 else 0..];
    if (findNs(n, namespace, local)) |i| return setAttributeAt(self, id, i, value);
    try add(self, id, name, value, namespace);
}

pub fn setAttributeAt(self: *Dom, id: NodeId, index: usize, value: []const u8) DomError!void {
    const a = &self.getMut(id).?.attrs.items[index];
    const namespace = a.uri();
    const plain = namespace == null;
    var typed = if (plain) try beforeRuleChange(self, id, a.name) else null;
    defer if (typed) |*before| before.deinit(self.allocator);

    try text_limit.reserve(self, value.len);
    self.nodes.used_names.note(a.name, value);
    const new_val = try self.allocator.dupe(u8, value);
    const old_val = a.value;
    const attr_name = a.name;
    a.value = new_val;
    defer self.allocator.free(old_val);
    noteChange(self);
    noteAddress(self, id, attr_name);
    if (plain) {
        changed_files.noteAttribute(self, id, attr_name);
        forgetNonce(self, id, attr_name);
        if (std.mem.eql(u8, attr_name, "type")) noteTypeChange(self, id);
        style_sheets.attributeChanged(self, id, attr_name);
        if (std.mem.eql(u8, attr_name, "style") and !std.mem.eql(u8, old_val, value)) styleChanged(self, id);
        noteMetaChange(self, id);
        try afterRuleChange(self, id, typed);
        noteDefaultValue(self, id, attr_name, !std.mem.eql(u8, old_val, value));
    }
    try notifyAttribute(self, id, attr_name, namespace, old_val);
}

/// HTML, "[[CryptographicNonce]]": what the policies of the page compare.
pub fn getNonce(self: *const Dom, id: NodeId) ?[]const u8 {
    const n = self.get(id) orelse return null;
    return n.nonce orelse getAttribute(self, id, "nonce");
}

pub fn setNonce(self: *Dom, id: NodeId, value: []const u8) DomError!void {
    try text_limit.reserve(self, value.len);
    const own = try self.allocator.dupe(u8, value);
    const n = self.getMut(id).?;
    if (n.nonce) |old| self.allocator.free(old);
    n.nonce = own;
}

fn forgetNonce(self: *Dom, id: NodeId, name: []const u8) void {
    const n = self.getMut(id).?;
    const own = n.nonce orelse return;
    if (!std.mem.eql(u8, name, "nonce")) return;
    self.allocator.free(own);
    n.nonce = null;
}

/// A script that did not run yet can run with another address. For SVG that is also `xlink:href`.
fn noteAddress(self: *Dom, id: NodeId, name: []const u8) void {
    if (std.mem.eql(u8, name, "src") or std.mem.endsWith(u8, name, "href")) changed_scripts.noteChange(self, id);
}

fn add(self: *Dom, id: NodeId, name: []const u8, value: []const u8, namespace: ?[]const u8) DomError!void {
    const n = self.getMut(id).?;
    if (n.attrs.items.len >= self.limits.max_attrs_per_node) return error.AttrLimitExceeded;
    const plain = namespace == null;
    var typed = if (plain) try beforeRuleChange(self, id, name) else null;
    defer if (typed) |*before| before.deinit(self.allocator);

    try text_limit.reserve(self, name.len +| value.len +| text_limit.lengthOf(namespace));
    self.nodes.used_names.note(name, value);
    const new = try Attr.init(self.allocator, name, value, namespace);
    {
        errdefer new.deinit(self.allocator);
        try n.attrs.append(self.allocator, new);
    }
    noteChange(self);
    noteAddress(self, id, new.name);
    if (plain) {
        changed_files.noteAttribute(self, id, new.name);
        forgetNonce(self, id, new.name);
        if (std.mem.eql(u8, new.name, "type")) noteTypeChange(self, id);
        style_sheets.attributeChanged(self, id, new.name);
        if (std.mem.eql(u8, new.name, "async")) self.getMut(id).?.script.is_ordered = true;
        if (std.mem.eql(u8, new.name, "style")) styleChanged(self, id);
        noteMetaChange(self, id);
        try afterRuleChange(self, id, typed);
        noteDefaultValue(self, id, new.name, value.len > 0);
    }
    try notifyAttribute(self, id, new.name, namespace, null);
}

pub fn removeAttribute(self: *Dom, id: NodeId, name: []const u8) bool {
    const n = self.get(id) orelse return false;
    if (n.kind != .element) return false;
    return removeAttributeAt(self, id, placeOf(n, name) orelse return false);
}

pub fn removeAttributeAt(self: *Dom, id: NodeId, index: usize) bool {
    const n = self.getMut(id).?;
    const plain = n.attrs.items[index].namespace == null;
    var typed = if (plain) beforeRuleChange(self, id, n.attrs.items[index].name) catch return false else null;
    defer if (typed) |*before| before.deinit(self.allocator);
    const old = n.attrs.orderedRemove(index);
    defer old.deinit(self.allocator);
    noteChange(self);
    if (plain) {
        changed_files.noteAttribute(self, id, old.name);
        forgetNonce(self, id, old.name);
        if (std.mem.eql(u8, old.name, "type")) noteTypeChange(self, id);
        style_sheets.attributeChanged(self, id, old.name);
        if (std.mem.eql(u8, old.name, "style")) styleChanged(self, id);
        afterRuleChange(self, id, typed) catch {};
        noteDefaultValue(self, id, old.name, old.value.len > 0);
    }
    notifyAttribute(self, id, old.name, old.uri(), old.value) catch |err| mutation_notify.noteLateError(self, err);
    return true;
}
