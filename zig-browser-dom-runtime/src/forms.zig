const std = @import("std");
const dom = @import("dom.zig");
const net_mod = @import("net");
const text_edit = @import("text_edit.zig");

pub const FormMethod = net_mod.forms.FormMethod;

pub const FormSubmissionRequest = struct {
    method: FormMethod,
    url: []u8,
    body: []u8,
    content_type: ?[]const u8 = null,
    referer: ?[]u8 = null,

    pub fn deinit(self: *FormSubmissionRequest, allocator: std.mem.Allocator) void {
        allocator.free(self.url);
        allocator.free(self.body);
        if (self.referer) |r| allocator.free(r);
    }
};

pub fn isDisabled(doc: *const dom.Dom, id: dom.NodeId) bool {
    const n = doc.get(id) orelse return false;
    if (n.form_state.disabled) |d| return d;
    return doc.hasAttribute(id, "disabled");
}

pub fn setDisabled(doc: *dom.Dom, id: dom.NodeId, disabled: bool) void {
    const n = doc.getMut(id) orelse return;
    n.form_state.disabled = disabled;
    doc.markDirty();
}

pub fn isChecked(doc: *const dom.Dom, id: dom.NodeId) bool {
    const n = doc.get(id) orelse return false;
    if (n.form_state.checked) |c| return c;
    return doc.hasAttribute(id, "checked");
}

pub fn setChecked(doc: *dom.Dom, id: dom.NodeId, checked: bool) void {
    const n = doc.getMut(id) orelse return;
    n.form_state.checked = checked;
    doc.markDirty();
}

/// Sets the state as a script's `checked = ...` does: checking a radio button unchecks its group.
pub fn assignChecked(doc: *dom.Dom, id: dom.NodeId, checked: bool) void {
    if (checked and isInputOfType(doc, id, "radio")) _ = uncheckRadioGroup(doc, id);
    setChecked(doc, id, checked);
}

fn isInputOfType(doc: *const dom.Dom, id: dom.NodeId, type_name: []const u8) bool {
    const n = doc.get(id) orelse return false;
    return n.kind == .element and std.mem.eql(u8, n.tag, "input") and
        std.ascii.eqlIgnoreCase(doc.getAttribute(id, "type") orelse "text", type_name);
}

fn isCheckable(doc: *const dom.Dom, id: dom.NodeId) bool {
    return isInputOfType(doc, id, "checkbox") or isInputOfType(doc, id, "radio");
}

pub fn getValue(doc: *const dom.Dom, allocator: std.mem.Allocator, id: dom.NodeId) ![]u8 {
    const n = doc.get(id) orelse return error.InvalidNode;
    if (n.kind != .element) return error.InvalidNode;
    // Checkboxes and radio buttons have no value besides the attribute.
    if (isCheckable(doc, id)) return allocator.dupe(u8, doc.getAttribute(id, "value") orelse "on");

    if (std.mem.eql(u8, n.tag, "select")) {
        const sel_idx = getSelectedIndex(doc, id) orelse return allocator.dupe(u8, "");
        if (getOptionAt(doc, id, sel_idx)) |opt_id| {
            if (doc.getAttribute(opt_id, "value")) |v| {
                return allocator.dupe(u8, v);
            }
            return doc.getTextContent(allocator, opt_id);
        }
        return allocator.dupe(u8, "");
    }

    if (n.form_state.value) |v| {
        return allocator.dupe(u8, v);
    }

    if (std.mem.eql(u8, n.tag, "textarea")) {
        return doc.getTextContent(allocator, id);
    }

    return allocator.dupe(u8, doc.getAttribute(id, "value") orelse "");
}

/// Sets the value as a script's `value = ...` does.
pub fn setValue(doc: *dom.Dom, id: dom.NodeId, value: []const u8) !void {
    const n = doc.get(id) orelse return error.InvalidNode;
    if (n.kind != .element) return error.InvalidNode;
    if (isCheckable(doc, id)) return doc.setAttribute(id, "value", value);
    const line = std.mem.eql(u8, n.tag, "textarea");
    if ((line or text_edit.isTextInput(doc, id)) and std.mem.indexOfAny(u8, value, "\r\n") != null) {
        const clean = try normalizeLineBreaks(doc.allocator, value, line);
        defer doc.allocator.free(clean);
        return storeScriptValue(doc, id, clean);
    }
    return storeScriptValue(doc, id, value);
}

/// Line breaks as fields hold them: line feeds, or none in a field of a single line.
pub fn normalizeLineBreaks(allocator: std.mem.Allocator, text: []const u8, multiline: bool) std.mem.Allocator.Error![]u8 {
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(allocator);
    for (text, 0..) |c, i| {
        if (c != '\r' and c != '\n') {
            try out.append(allocator, c);
        } else if (multiline and !(c == '\n' and i > 0 and text[i - 1] == '\r')) {
            try out.append(allocator, '\n');
        }
    }
    return out.toOwnedSlice(allocator);
}

fn storeScriptValue(doc: *dom.Dom, id: dom.NodeId, value: []const u8) !void {
    if (try storeValue(doc, id, value)) try text_edit.valueSet(doc, id, value);
}

/// Sets the value and leaves the selection to the caller. Returns whether it is another one now.
pub fn storeValue(doc: *dom.Dom, id: dom.NodeId, value: []const u8) !bool {
    const n = doc.getMut(id) orelse return error.InvalidNode;
    const before = try getValue(doc, doc.allocator, id);
    defer doc.allocator.free(before);
    const dup = try doc.allocator.dupe(u8, value);
    if (n.form_state.value) |old| doc.allocator.free(old);
    n.form_state.value = dup;
    const changed = !std.mem.eql(u8, before, value);
    n.form_state.user_edited = false;
    doc.markDirty();
    return changed;
}

/// Sets the value on behalf of the user and remembers the value from before the first edit,
/// so the matching `change` event can fire later.
pub fn editValue(doc: *dom.Dom, id: dom.NodeId, value: []const u8) !void {
    const n = doc.get(id) orelse return error.InvalidNode;
    if (n.form_state.value_before_edit == null) {
        const before = try getValue(doc, doc.allocator, id);
        doc.getMut(id).?.form_state.value_before_edit = before;
    }
    _ = try storeValue(doc, id, value);
    doc.getMut(id).?.form_state.user_edited = true;
}

/// Restores every control in the form to its default value and checked state.
pub fn resetForm(doc: *dom.Dom, form_id: dom.NodeId) void {
    resetControls(doc, form_id, 0);
    doc.markDirty();
}

fn isDefaultValue(doc: *const dom.Dom, id: dom.NodeId, value: []const u8) bool {
    if (!std.mem.eql(u8, doc.get(id).?.tag, "textarea")) {
        return std.mem.eql(u8, value, doc.getAttribute(id, "value") orelse "");
    }
    const text = doc.getTextContent(doc.allocator, id) catch return false;
    defer doc.allocator.free(text);
    return std.mem.eql(u8, value, text);
}

fn resetControls(doc: *dom.Dom, cur: dom.NodeId, depth: usize) void {
    if (depth > doc.limits.max_depth) return;
    const n = doc.getMut(cur) orelse return;
    const changed = if (n.form_state.value) |value| !isDefaultValue(doc, cur, value) else false;
    const selection = n.form_state.text.selection;
    n.form_state.deinit(doc.allocator);
    n.form_state = .{ .disabled = n.form_state.disabled, .text = .{ .selection = selection } };
    if (changed) resetSelection(doc, cur);
    var child = n.first_child;
    while (child != dom.none) : (child = doc.nodes.items[child].next_sibling) {
        resetControls(doc, child, depth + 1);
    }
}

fn resetSelection(doc: *dom.Dom, field: dom.NodeId) void {
    const value = getValue(doc, doc.allocator, field) catch return;
    defer doc.allocator.free(value);
    text_edit.valueSet(doc, field, value) catch {};
}

fn isLabelable(doc: *const dom.Dom, id: dom.NodeId) bool {
    const n = doc.get(id) orelse return false;
    if (n.kind != .element) return false;
    if (std.mem.eql(u8, n.tag, "input")) {
        return !std.ascii.eqlIgnoreCase(doc.getAttribute(id, "type") orelse "text", "hidden");
    }
    return std.mem.eql(u8, n.tag, "button") or std.mem.eql(u8, n.tag, "select") or std.mem.eql(u8, n.tag, "textarea");
}

/// The control a `<label>` names: the element its `for` attribute identifies, or without that
/// attribute the first labelable descendant.
pub fn labeledControl(doc: *const dom.Dom, label_id: dom.NodeId) ?dom.NodeId {
    if (doc.getAttribute(label_id, "for")) |target_id| {
        const id = doc.getElementById(target_id) orelse return null;
        return if (isLabelable(doc, id)) id else null;
    }
    return firstLabelable(doc, label_id, 0);
}

fn firstLabelable(doc: *const dom.Dom, cur: dom.NodeId, depth: usize) ?dom.NodeId {
    if (depth > doc.limits.max_depth) return null;
    const n = doc.get(cur) orelse return null;
    if (isLabelable(doc, cur)) return cur;
    var child = n.first_child;
    while (child != dom.none) : (child = doc.nodes.items[child].next_sibling) {
        if (firstLabelable(doc, child, depth + 1)) |found| return found;
    }
    return null;
}

pub fn getSelectedIndex(doc: *const dom.Dom, select_id: dom.NodeId) ?usize {
    const n = doc.get(select_id) orelse return null;
    if (n.kind != .element or !std.mem.eql(u8, n.tag, "select")) return null;
    if (n.form_state.selected_index) |idx| return idx;

    var idx: usize = 0;
    var first_found = false;
    var child = n.first_child;
    while (child != dom.none) : (child = doc.nodes.items[child].next_sibling) {
        const cn = doc.get(child) orelse break;
        if (cn.kind == .element and std.mem.eql(u8, cn.tag, "option")) {
            first_found = true;
            if (doc.hasAttribute(child, "selected")) return idx;
            idx += 1;
        }
    }
    return if (first_found) 0 else null;
}

pub fn setSelectedIndex(doc: *dom.Dom, select_id: dom.NodeId, index: usize) bool {
    const n = doc.get(select_id) orelse return false;
    if (n.kind != .element or !std.mem.eql(u8, n.tag, "select")) return false;
    if (getOptionAt(doc, select_id, index) == null) return false;
    doc.getMut(select_id).?.form_state.selected_index = index;
    doc.markDirty();
    return true;
}

fn getOptionAt(doc: *const dom.Dom, select_id: dom.NodeId, target: usize) ?dom.NodeId {
    const n = doc.get(select_id) orelse return null;
    var idx: usize = 0;
    var child = n.first_child;
    while (child != dom.none) : (child = doc.nodes.items[child].next_sibling) {
        const cn = doc.get(child) orelse break;
        if (cn.kind == .element and std.mem.eql(u8, cn.tag, "option")) {
            if (idx == target) return child;
            idx += 1;
        }
    }
    return null;
}

/// Toggles a checkbox or selects a radio button (unchecking sibling radios with the same `name`
/// in the enclosing `<form>` or document). Returns the new `checked` state.
pub fn toggleControl(doc: *dom.Dom, id: dom.NodeId) bool {
    const n = doc.get(id) orelse return false;
    if (n.kind != .element or !std.mem.eql(u8, n.tag, "input")) return false;
    if (isDisabled(doc, id)) return isChecked(doc, id);

    const input_type = doc.getAttribute(id, "type") orelse "text";
    if (std.ascii.eqlIgnoreCase(input_type, "checkbox")) {
        const next = !isChecked(doc, id);
        setChecked(doc, id, next);
        return next;
    }
    if (std.ascii.eqlIgnoreCase(input_type, "radio")) {
        _ = uncheckRadioGroup(doc, id);
        setChecked(doc, id, true);
        return true;
    }
    return false;
}

/// A checkbox or radio change that can be taken back when its click event is cancelled.
pub const Toggle = struct {
    node: dom.NodeId,
    was_checked: bool,
    /// Radio button that was checked in the same group before.
    group_checked: dom.NodeId = dom.none,

    pub fn apply(doc: *dom.Dom, id: dom.NodeId) Toggle {
        var self = Toggle{ .node = id, .was_checked = isChecked(doc, id) };
        if (std.ascii.eqlIgnoreCase(doc.getAttribute(id, "type") orelse "", "radio")) {
            self.group_checked = uncheckRadioGroup(doc, id);
        }
        _ = toggleControl(doc, id);
        return self;
    }

    pub fn revert(self: Toggle, doc: *dom.Dom) void {
        setChecked(doc, self.node, self.was_checked);
        if (self.group_checked != dom.none) setChecked(doc, self.group_checked, true);
    }
};

/// Unchecks the other radio buttons in the group of `id` and returns the one that was checked.
fn uncheckRadioGroup(doc: *dom.Dom, id: dom.NodeId) dom.NodeId {
    var was_checked: dom.NodeId = dom.none;
    const name = doc.getAttribute(id, "name") orelse return was_checked;
    if (name.len == 0) return was_checked;
    const scope = findAncestorForm(doc, id) orelse doc.root;
    uncheckRadiosInScope(doc, scope, scope, name, id, &was_checked, 0);
    return was_checked;
}

pub fn findAncestorForm(doc: *const dom.Dom, id: dom.NodeId) ?dom.NodeId {
    var cur = id;
    var steps: usize = 0;
    while (cur != dom.none and steps <= doc.limits.max_depth) : (steps += 1) {
        const n = doc.get(cur) orelse break;
        if (n.kind == .element and std.mem.eql(u8, n.tag, "form")) return cur;
        cur = n.parent;
    }
    return null;
}

fn uncheckRadiosInScope(
    doc: *dom.Dom,
    scope: dom.NodeId,
    cur: dom.NodeId,
    name: []const u8,
    keep_id: dom.NodeId,
    was_checked: *dom.NodeId,
    depth: usize,
) void {
    if (depth > doc.limits.max_depth) return;
    const n = doc.get(cur) orelse return;
    // Radio buttons in a form never share a group with those outside it.
    if (cur != scope and n.kind == .element and std.mem.eql(u8, n.tag, "form")) return;
    if (cur != keep_id and n.kind == .element and std.mem.eql(u8, n.tag, "input")) {
        const t = doc.getAttribute(cur, "type") orelse "";
        if (std.ascii.eqlIgnoreCase(t, "radio")) {
            if (doc.getAttribute(cur, "name")) |rn| {
                if (std.mem.eql(u8, rn, name)) {
                    if (isChecked(doc, cur)) was_checked.* = cur;
                    doc.getMut(cur).?.form_state.checked = false;
                }
            }
        }
    }
    var child = n.first_child;
    while (child != dom.none) {
        const next = doc.nodes.items[child].next_sibling;
        uncheckRadiosInScope(doc, scope, child, name, keep_id, was_checked, depth + 1);
        child = next;
    }
}

pub fn buildSubmission(
    allocator: std.mem.Allocator,
    doc: *const dom.Dom,
    form_id: dom.NodeId,
    submitter_id: ?dom.NodeId,
    doc_url_raw: []const u8,
    base_href: ?[]const u8,
) !FormSubmissionRequest {
    const form_node = doc.get(form_id) orelse return error.InvalidNode;
    if (form_node.kind != .element or !std.mem.eql(u8, form_node.tag, "form")) {
        return error.InvalidNode;
    }

    const method_str = doc.getAttribute(form_id, "method") orelse "get";
    const method: FormMethod = if (std.ascii.eqlIgnoreCase(method_str, "post")) .POST else .GET;
    const action = doc.getAttribute(form_id, "action") orelse "";

    var fields: std.ArrayList(net_mod.forms.FormField) = .empty;
    var owned_vals: std.ArrayList([]u8) = .empty;
    defer {
        for (owned_vals.items) |v| allocator.free(v);
        owned_vals.deinit(allocator);
        fields.deinit(allocator);
    }

    try collectFormFields(allocator, doc, form_id, submitter_id, &fields, &owned_vals, 0);

    const doc_url = try net_mod.url.Url.parse(doc_url_raw);
    const target_url = try net_mod.url.Url.resolveWithBaseHref(&doc_url, base_href, action);

    var ref_buf: [net_mod.url.max_url_bytes]u8 = undefined;
    const ref_opt = try net_mod.url.computeReferer(&doc_url, &target_url, &ref_buf);
    const referer: ?[]u8 = if (ref_opt) |r| try allocator.dupe(u8, r) else null;
    errdefer if (referer) |r| allocator.free(r);

    var url_buf: [net_mod.url.max_url_bytes]u8 = undefined;
    switch (method) {
        .GET => {
            const get_url = try net_mod.forms.buildFormGetUrl(&doc_url, base_href, action, fields.items, &url_buf);
            const url_dup = try allocator.dupe(u8, get_url);
            errdefer allocator.free(url_dup);
            const body_dup = try allocator.dupe(u8, "");
            return .{
                .method = .GET,
                .url = url_dup,
                .body = body_dup,
                .content_type = null,
                .referer = referer,
            };
        },
        .POST => {
            const post_url = try target_url.formatHref(&url_buf);
            const url_dup = try allocator.dupe(u8, post_url);
            errdefer allocator.free(url_dup);
            const encoded = try net_mod.forms.encodeFormUrlEncodedAlloc(
                allocator,
                fields.items,
                net_mod.forms.max_form_encoded_bytes,
            );
            return .{
                .method = .POST,
                .url = url_dup,
                .body = encoded,
                .content_type = "application/x-www-form-urlencoded",
                .referer = referer,
            };
        },
    }
}

fn appendOwnedField(
    allocator: std.mem.Allocator,
    fields: *std.ArrayList(net_mod.forms.FormField),
    owned_vals: *std.ArrayList([]u8),
    name: []const u8,
    val: []u8,
) !void {
    try owned_vals.ensureUnusedCapacity(allocator, 1);
    try fields.ensureUnusedCapacity(allocator, 1);
    owned_vals.appendAssumeCapacity(val);
    fields.appendAssumeCapacity(.{ .name = name, .value = val });
}

fn collectFormFields(
    allocator: std.mem.Allocator,
    doc: *const dom.Dom,
    cur: dom.NodeId,
    submitter_id: ?dom.NodeId,
    fields: *std.ArrayList(net_mod.forms.FormField),
    owned_vals: *std.ArrayList([]u8),
    depth: usize,
) !void {
    if (depth > doc.limits.max_depth or fields.items.len >= 256) return;
    const n = doc.get(cur) orelse return;

    if (n.kind == .element and !isDisabled(doc, cur)) {
        if (doc.getAttribute(cur, "name")) |name| {
            if (name.len > 0) {
                if (std.mem.eql(u8, n.tag, "input")) {
                    const t = doc.getAttribute(cur, "type") orelse "text";
                    if (std.ascii.eqlIgnoreCase(t, "checkbox") or std.ascii.eqlIgnoreCase(t, "radio")) {
                        if (isChecked(doc, cur)) {
                            const val = try getValue(doc, allocator, cur);
                            errdefer allocator.free(val);
                            try appendOwnedField(allocator, fields, owned_vals, name, val);
                        }
                    } else if (std.ascii.eqlIgnoreCase(t, "submit")) {
                        if (submitter_id != null and submitter_id.? == cur) {
                            const val = try getValue(doc, allocator, cur);
                            errdefer allocator.free(val);
                            try appendOwnedField(allocator, fields, owned_vals, name, val);
                        }
                    } else if (!std.ascii.eqlIgnoreCase(t, "button") and !std.ascii.eqlIgnoreCase(t, "reset")) {
                        const val = try getValue(doc, allocator, cur);
                        errdefer allocator.free(val);
                        try appendOwnedField(allocator, fields, owned_vals, name, val);
                    }
                } else if (std.mem.eql(u8, n.tag, "textarea") or std.mem.eql(u8, n.tag, "select")) {
                    const val = try getValue(doc, allocator, cur);
                    errdefer allocator.free(val);
                    try appendOwnedField(allocator, fields, owned_vals, name, val);
                } else if (std.mem.eql(u8, n.tag, "button")) {
                    if (submitter_id != null and submitter_id.? == cur) {
                        const val = try getValue(doc, allocator, cur);
                        errdefer allocator.free(val);
                        try appendOwnedField(allocator, fields, owned_vals, name, val);
                    }
                }
            }
        }
    }

    var child = n.first_child;
    while (child != dom.none) {
        try collectFormFields(allocator, doc, child, submitter_id, fields, owned_vals, depth + 1);
        child = doc.nodes.items[child].next_sibling;
    }
}
