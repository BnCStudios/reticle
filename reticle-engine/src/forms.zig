const std = @import("std");
const dom_runtime_mod = @import("dom_runtime");
const net_mod = @import("net");
const validation_mod = @import("validation.zig");

const Dom = dom_runtime_mod.Dom;
const NodeId = dom_runtime_mod.NodeId;
const none = dom_runtime_mod.none;
const EventDispatcher = dom_runtime_mod.EventDispatcher;

pub const ValidationReason = validation_mod.ValidationReason;
pub const ValidationResult = validation_mod.ValidationResult;
pub const validateControl = validation_mod.validateControl;

pub const max_form_entries: usize = 512;
pub const max_multipart_bytes: usize = 256 * 1024;
pub const multipart_boundary: []const u8 = "----ReticleFormBoundary7MA4YWxkTrZu0gW";

pub const FormEnctype = enum {
    urlencoded,
    multipart,
    text_plain,

    pub fn parse(raw: ?[]const u8) FormEnctype {
        const s = std.mem.trim(u8, raw orelse return .urlencoded, " \t\r\n");
        if (std.ascii.eqlIgnoreCase(s, "multipart/form-data")) return .multipart;
        if (std.ascii.eqlIgnoreCase(s, "text/plain")) return .text_plain;
        return .urlencoded;
    }

    pub fn mimeType(self: FormEnctype) []const u8 {
        return switch (self) {
            .urlencoded => "application/x-www-form-urlencoded",
            .multipart => "multipart/form-data; boundary=" ++ multipart_boundary,
            .text_plain => "text/plain",
        };
    }
};

pub const FormFieldEntry = struct {
    name: []u8,
    value: []u8,

    pub fn deinit(self: *FormFieldEntry, allocator: std.mem.Allocator) void {
        allocator.free(self.name);
        allocator.free(self.value);
    }
};

pub const PreparedSubmission = struct {
    method: dom_runtime_mod.forms.FormMethod,
    enctype: FormEnctype,
    url: []u8,
    body: []u8,
    content_type: ?[]u8,

    pub fn deinit(self: *PreparedSubmission, allocator: std.mem.Allocator) void {
        allocator.free(self.url);
        allocator.free(self.body);
        if (self.content_type) |ct| allocator.free(ct);
    }
};

pub fn freeEntries(allocator: std.mem.Allocator, entries: []FormFieldEntry) void {
    for (entries) |*e| e.deinit(allocator);
    allocator.free(entries);
}

fn isSubmittableControl(tag: []const u8) bool {
    return std.mem.eql(u8, tag, "input") or
        std.mem.eql(u8, tag, "textarea") or
        std.mem.eql(u8, tag, "select") or
        std.mem.eql(u8, tag, "button");
}

/// Validates all controls inside `form_id`. When `dispatch_invalid` is true,
/// dispatches a cancelable, non-bubbling `"invalid"` event on each invalid control.
pub fn validateForm(
    allocator: std.mem.Allocator,
    doc: *Dom,
    events: ?*EventDispatcher,
    form_id: NodeId,
    dispatch_invalid: bool,
) !ValidationResult {
    return validateFormReporting(allocator, doc, events, form_id, dispatch_invalid, null);
}

/// `validateForm` that also collects the invalid controls whose event no listener canceled.
pub fn validateFormReporting(
    allocator: std.mem.Allocator,
    doc: *Dom,
    events: ?*EventDispatcher,
    form_id: NodeId,
    dispatch_invalid: bool,
    unhandled: ?*std.ArrayList(NodeId),
) !ValidationResult {
    var controls: std.ArrayList(NodeId) = .empty;
    defer controls.deinit(allocator);
    try collectSubtreeControls(allocator, doc, form_id, 0, &controls);

    var first_failure: ValidationResult = .{};
    for (controls.items) |cid| {
        const res = try validateControl(allocator, doc, cid, form_id);
        if (!res.valid) {
            if (first_failure.valid) first_failure = res;
            if (dispatch_invalid) {
                if (events) |ev_disp| {
                    var ev = dom_runtime_mod.Event{
                        .type_name = "invalid",
                        .bubbles = false,
                        .cancelable = true,
                        .is_trusted = true,
                    };
                    if (try ev_disp.dispatch(doc, cid, &ev)) {
                        if (unhandled) |list| try list.append(allocator, cid);
                    }
                }
            }
        }
    }
    return first_failure;
}

fn collectSubtreeControls(
    allocator: std.mem.Allocator,
    doc: *const Dom,
    cur: NodeId,
    depth: usize,
    out: *std.ArrayList(NodeId),
) !void {
    if (depth > doc.limits.max_depth or out.items.len >= max_form_entries) return;
    const n = doc.get(cur) orelse return;
    if (n.kind == .element and isSubmittableControl(n.tag)) {
        try out.append(allocator, cur);
    }
    var ch = n.first_child;
    while (ch != none) : (ch = doc.nodes.at(ch).next_sibling) {
        try collectSubtreeControls(allocator, doc, ch, depth + 1, out);
    }
}

/// Collects successful form field `(name, value)` entries in tree order per HTML form
/// submission semantics, suitable for both `new FormData(form)` and `<form>` submission.
pub fn collectFormEntries(
    allocator: std.mem.Allocator,
    doc: *const Dom,
    form_id: NodeId,
    submitter_id: ?NodeId,
) ![]FormFieldEntry {
    var out: std.ArrayList(FormFieldEntry) = .empty;
    errdefer {
        for (out.items) |*e| e.deinit(allocator);
        out.deinit(allocator);
    }
    try collectEntriesRec(allocator, doc, form_id, submitter_id, 0, &out);
    return out.toOwnedSlice(allocator);
}

fn collectEntriesRec(
    allocator: std.mem.Allocator,
    doc: *const Dom,
    cur: NodeId,
    submitter_id: ?NodeId,
    depth: usize,
    out: *std.ArrayList(FormFieldEntry),
) !void {
    if (depth > doc.limits.max_depth or out.items.len >= max_form_entries) return;
    const n = doc.get(cur) orelse return;
    if (n.kind == .element and isSubmittableControl(n.tag) and !dom_runtime_mod.forms.isDisabled(doc, cur)) {
        const name = doc.getAttribute(cur, "name") orelse "";
        if (name.len > 0) {
            var include = false;
            var value_override: ?[]const u8 = null;

            if (std.mem.eql(u8, n.tag, "input")) {
                const t = doc.getAttribute(cur, "type") orelse "text";
                if (std.ascii.eqlIgnoreCase(t, "checkbox") or std.ascii.eqlIgnoreCase(t, "radio")) {
                    if (dom_runtime_mod.forms.isChecked(doc, cur)) {
                        include = true;
                        if (doc.getAttribute(cur, "value") == null and n.form_state.value == null) {
                            value_override = "on";
                        }
                    }
                } else if (std.ascii.eqlIgnoreCase(t, "submit") or std.ascii.eqlIgnoreCase(t, "button") or std.ascii.eqlIgnoreCase(t, "reset")) {
                    if (submitter_id != null and submitter_id.? == cur) {
                        include = true;
                    }
                } else {
                    include = true;
                }
            } else if (std.mem.eql(u8, n.tag, "button")) {
                if (submitter_id != null and submitter_id.? == cur) {
                    include = true;
                }
            } else if (std.mem.eql(u8, n.tag, "select")) {
                var chosen = dom_runtime_mod.forms.nextChosen(doc, cur, null);
                while (chosen) |option| : (chosen = dom_runtime_mod.forms.nextChosen(doc, cur, option)) {
                    if (dom_runtime_mod.forms.isOptionDisabled(doc, option)) continue;
                    const name_dup = try allocator.dupe(u8, name);
                    errdefer allocator.free(name_dup);
                    const val_dup = try dom_runtime_mod.forms.optionValue(doc, allocator, option);
                    errdefer allocator.free(val_dup);
                    try out.append(allocator, .{ .name = name_dup, .value = val_dup });
                }
            } else {
                include = true;
            }

            if (include) {
                const name_dup = try allocator.dupe(u8, name);
                errdefer allocator.free(name_dup);
                const val_dup = if (value_override) |vo|
                    try allocator.dupe(u8, vo)
                else
                    try dom_runtime_mod.forms.getValue(doc, allocator, cur);
                errdefer allocator.free(val_dup);
                try out.append(allocator, .{ .name = name_dup, .value = val_dup });
            }
        }
    }

    var ch = n.first_child;
    while (ch != none) : (ch = doc.nodes.at(ch).next_sibling) {
        try collectEntriesRec(allocator, doc, ch, submitter_id, depth + 1, out);
    }
}

/// Encodes entries as deterministic `multipart/form-data` using `multipart_boundary`.
pub fn encodeMultipartAlloc(
    allocator: std.mem.Allocator,
    entries: []const FormFieldEntry,
) ![]u8 {
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(allocator);

    for (entries) |entry| {
        if (out.items.len > max_multipart_bytes) return error.FormTooLarge;
        try out.appendSlice(allocator, "--");
        try out.appendSlice(allocator, multipart_boundary);
        try out.appendSlice(allocator, "\r\nContent-Disposition: form-data; name=\"");
        var name: net_mod.forms.Sent = .{ .text = entry.name };
        while (name.next()) |c| {
            switch (c) {
                '"' => try out.appendSlice(allocator, "%22"),
                '\r' => try out.appendSlice(allocator, "%0D"),
                '\n' => try out.appendSlice(allocator, "%0A"),
                else => try out.append(allocator, c),
            }
        }
        try out.appendSlice(allocator, "\"\r\n\r\n");
        try appendSent(allocator, &out, entry.value);
        try out.appendSlice(allocator, "\r\n");
    }
    try out.appendSlice(allocator, "--");
    try out.appendSlice(allocator, multipart_boundary);
    try out.appendSlice(allocator, "--\r\n");

    if (out.items.len > max_multipart_bytes) return error.FormTooLarge;
    return out.toOwnedSlice(allocator);
}

fn appendSent(allocator: std.mem.Allocator, out: *std.ArrayList(u8), text: []const u8) !void {
    var sent: net_mod.forms.Sent = .{ .text = text };
    while (sent.next()) |c| try out.append(allocator, c);
}

pub fn encodeTextPlainAlloc(
    allocator: std.mem.Allocator,
    entries: []const FormFieldEntry,
) ![]u8 {
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(allocator);
    for (entries) |entry| {
        if (out.items.len > max_multipart_bytes) return error.FormTooLarge;
        try appendSent(allocator, &out, entry.name);
        try out.append(allocator, '=');
        try appendSent(allocator, &out, entry.value);
        try out.appendSlice(allocator, "\r\n");
    }
    return out.toOwnedSlice(allocator);
}

/// Builds a complete submission payload (`GET` query URL, `POST` urlencoded,
/// `POST` `multipart/form-data`, or `POST` `text/plain`), respecting submitter
/// `formaction`, `formmethod`, and `formenctype` overrides.
pub fn prepareSubmission(
    allocator: std.mem.Allocator,
    doc: *const Dom,
    form_id: NodeId,
    submitter_id: ?NodeId,
    base_url_raw: []const u8,
) !PreparedSubmission {
    const method_str = blk: {
        if (submitter_id) |sid| {
            if (doc.getAttribute(sid, "formmethod")) |fm| break :blk fm;
        }
        break :blk doc.getAttribute(form_id, "method") orelse "get";
    };
    const method: dom_runtime_mod.forms.FormMethod = if (std.ascii.eqlIgnoreCase(std.mem.trim(u8, method_str, " \t\r\n"), "post"))
        .POST
    else
        .GET;

    const enctype_raw: ?[]const u8 = blk: {
        if (submitter_id) |sid| {
            if (doc.getAttribute(sid, "formenctype")) |fe| break :blk fe;
        }
        break :blk doc.getAttribute(form_id, "enctype");
    };
    const enctype = FormEnctype.parse(enctype_raw);

    const action = blk: {
        if (submitter_id) |sid| {
            if (doc.getAttribute(sid, "formaction")) |fa| break :blk fa;
        }
        break :blk doc.getAttribute(form_id, "action") orelse "";
    };

    const entries = try collectFormEntries(allocator, doc, form_id, submitter_id);
    defer freeEntries(allocator, entries);

    const net_fields = try allocator.alloc(net_mod.forms.FormField, entries.len);
    defer allocator.free(net_fields);
    for (entries, 0..) |e, i| {
        net_fields[i] = .{ .name = e.name, .value = e.value };
    }

    const base_url = net_mod.url.Url.parse(base_url_raw) catch
        (net_mod.url.Url.parse("http://localhost/") catch unreachable);

    var url_buf: [net_mod.url.max_url_bytes]u8 = undefined;
    switch (method) {
        .GET => {
            const get_url = try net_mod.forms.buildFormGetUrl(&base_url, null, action, net_fields, &url_buf);
            const url_dup = try allocator.dupe(u8, get_url);
            errdefer allocator.free(url_dup);
            const body_dup = try allocator.dupe(u8, "");
            return .{
                .method = .GET,
                .enctype = enctype,
                .url = url_dup,
                .body = body_dup,
                .content_type = null,
            };
        },
        .POST => {
            const resolved = try net_mod.url.Url.resolveWithBaseHref(&base_url, null, action);
            const post_url = try resolved.formatHref(&url_buf);
            const url_dup = try allocator.dupe(u8, post_url);
            errdefer allocator.free(url_dup);

            const body_dup = switch (enctype) {
                .urlencoded => try net_mod.forms.encodeFormUrlEncodedAlloc(allocator, net_fields, net_mod.forms.max_form_encoded_bytes),
                .multipart => try encodeMultipartAlloc(allocator, entries),
                .text_plain => try encodeTextPlainAlloc(allocator, entries),
            };
            errdefer allocator.free(body_dup);

            const ct_dup = try allocator.dupe(u8, enctype.mimeType());
            return .{
                .method = .POST,
                .enctype = enctype,
                .url = url_dup,
                .body = body_dup,
                .content_type = ct_dup,
            };
        },
    }
}

pub fn shouldSkipValidation(doc: *const Dom, form_id: NodeId, submitter_id: ?NodeId) bool {
    if (doc.getAttribute(form_id, "novalidate") != null) return true;
    if (submitter_id) |sid| {
        if (doc.getAttribute(sid, "formnovalidate") != null) return true;
    }
    return false;
}
