const std = @import("std");
const dom = @import("dom.zig");
const net_v1 = @import("net_v1");

pub const FormMethod = net_v1.forms.FormMethod;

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

pub fn getValue(doc: *const dom.Dom, allocator: std.mem.Allocator, id: dom.NodeId) ![]u8 {
    const n = doc.get(id) orelse return error.InvalidNode;
    if (n.kind != .element) return error.InvalidNode;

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

pub fn setValue(doc: *dom.Dom, id: dom.NodeId, value: []const u8) !void {
    const n = doc.getMut(id) orelse return error.InvalidNode;
    if (n.kind != .element) return error.InvalidNode;
    const dup = try doc.allocator.dupe(u8, value);
    if (n.form_state.value) |old| doc.allocator.free(old);
    n.form_state.value = dup;
    doc.markDirty();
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
        if (doc.getAttribute(id, "name")) |radio_name| {
            const scope = findAncestorForm(doc, id) orelse doc.root;
            if (scope != dom.none) {
                uncheckRadiosInScope(doc, scope, radio_name, id, 0);
            }
        }
        setChecked(doc, id, true);
        return true;
    }
    return false;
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

fn uncheckRadiosInScope(doc: *dom.Dom, cur: dom.NodeId, name: []const u8, keep_id: dom.NodeId, depth: usize) void {
    if (depth > doc.limits.max_depth) return;
    const n = doc.get(cur) orelse return;
    if (cur != keep_id and n.kind == .element and std.mem.eql(u8, n.tag, "input")) {
        const t = doc.getAttribute(cur, "type") orelse "";
        if (std.ascii.eqlIgnoreCase(t, "radio")) {
            if (doc.getAttribute(cur, "name")) |rn| {
                if (std.mem.eql(u8, rn, name)) {
                    doc.getMut(cur).?.form_state.checked = false;
                }
            }
        }
    }
    var child = n.first_child;
    while (child != dom.none) {
        const next = doc.nodes.items[child].next_sibling;
        uncheckRadiosInScope(doc, child, name, keep_id, depth + 1);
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

    var fields: std.ArrayList(net_v1.forms.FormField) = .empty;
    var owned_vals: std.ArrayList([]u8) = .empty;
    defer {
        for (owned_vals.items) |v| allocator.free(v);
        owned_vals.deinit(allocator);
        fields.deinit(allocator);
    }

    try collectFormFields(allocator, doc, form_id, submitter_id, &fields, &owned_vals, 0);

    const doc_url = try net_v1.url.Url.parse(doc_url_raw);
    const target_url = try net_v1.url.Url.resolveWithBaseHref(&doc_url, base_href, action);

    var ref_buf: [net_v1.url.max_url_bytes]u8 = undefined;
    const ref_opt = try net_v1.url.computeReferer(&doc_url, &target_url, &ref_buf);
    const referer: ?[]u8 = if (ref_opt) |r| try allocator.dupe(u8, r) else null;
    errdefer if (referer) |r| allocator.free(r);

    var url_buf: [net_v1.url.max_url_bytes]u8 = undefined;
    switch (method) {
        .GET => {
            const get_url = try net_v1.forms.buildFormGetUrl(&doc_url, base_href, action, fields.items, &url_buf);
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
            const encoded = try net_v1.forms.encodeFormUrlEncodedAlloc(
                allocator,
                fields.items,
                net_v1.forms.max_form_encoded_bytes,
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
    fields: *std.ArrayList(net_v1.forms.FormField),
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
    fields: *std.ArrayList(net_v1.forms.FormField),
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
                            const raw_val = doc.getAttribute(cur, "value") orelse "on";
                            const val = try allocator.dupe(u8, raw_val);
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
