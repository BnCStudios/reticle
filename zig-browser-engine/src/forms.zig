const std = @import("std");
const dom_runtime_mod = @import("dom_runtime");
const js_mod = @import("js");
const net_mod = @import("net");
const input = @import("devtools").input;

const Dom = dom_runtime_mod.Dom;
const NodeId = dom_runtime_mod.NodeId;
const none = dom_runtime_mod.none;
const EventDispatcher = dom_runtime_mod.EventDispatcher;

pub const max_form_entries: usize = 512;
pub const max_multipart_bytes: usize = 256 * 1024;
pub const multipart_boundary: []const u8 = "----ZigBrowserFormBoundary7MA4YWxkTrZu0gW";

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

pub const ValidationReason = enum {
    none,
    value_missing,
    pattern_mismatch,
    range_underflow,
    range_overflow,
    too_short,
    too_long,
};

pub const ValidationResult = struct {
    valid: bool = true,
    invalid_node: NodeId = none,
    reason: ValidationReason = .none,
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

fn hasAttr(doc: *const Dom, id: NodeId, attr_name: []const u8) bool {
    return doc.getAttribute(id, attr_name) != null;
}

fn isSubmittableControl(tag: []const u8) bool {
    return std.mem.eql(u8, tag, "input") or
        std.mem.eql(u8, tag, "textarea") or
        std.mem.eql(u8, tag, "select") or
        std.mem.eql(u8, tag, "button");
}

fn isExcludedFromValidation(doc: *const Dom, id: NodeId) bool {
    const n = doc.get(id) orelse return true;
    if (n.kind != .element) return true;
    if (!isSubmittableControl(n.tag)) return true;
    if (dom_runtime_mod.forms.isDisabled(doc, id)) return true;
    if (std.mem.eql(u8, n.tag, "button")) return true;
    if (std.mem.eql(u8, n.tag, "input")) {
        const t = doc.getAttribute(id, "type") orelse "text";
        if (std.ascii.eqlIgnoreCase(t, "hidden") or
            std.ascii.eqlIgnoreCase(t, "submit") or
            std.ascii.eqlIgnoreCase(t, "reset") or
            std.ascii.eqlIgnoreCase(t, "button"))
        {
            return true;
        }
    }
    return false;
}

fn radioGroupHasChecked(doc: *const Dom, form_id: NodeId, radio_name: []const u8) bool {
    if (radio_name.len == 0) return false;
    var found = false;
    checkRadioRec(doc, form_id, radio_name, 0, &found);
    return found;
}

fn checkRadioRec(doc: *const Dom, cur: NodeId, radio_name: []const u8, depth: usize, found: *bool) void {
    if (found.* or depth > doc.limits.max_depth) return;
    const n = doc.get(cur) orelse return;
    if (n.kind == .element and std.mem.eql(u8, n.tag, "input")) {
        const t = doc.getAttribute(cur, "type") orelse "text";
        if (std.ascii.eqlIgnoreCase(t, "radio")) {
            if (doc.getAttribute(cur, "name")) |nm| {
                if (std.mem.eql(u8, nm, radio_name) and dom_runtime_mod.forms.isChecked(doc, cur)) {
                    found.* = true;
                    return;
                }
            }
        }
    }
    var ch = n.first_child;
    while (ch != none) : (ch = doc.nodes.items[ch].next_sibling) {
        checkRadioRec(doc, ch, radio_name, depth + 1, found);
        if (found.*) return;
    }
}

/// Validates a single form control against HTML constraint attributes:
/// `required`, `minlength`, `maxlength`, `min`, `max`, and `pattern` (via `js_mod.regexp`).
pub fn validateControl(
    allocator: std.mem.Allocator,
    doc: *const Dom,
    control_id: NodeId,
    form_id: ?NodeId,
) !ValidationResult {
    if (isExcludedFromValidation(doc, control_id)) return .{};
    const n = doc.get(control_id) orelse return .{};

    const is_input = std.mem.eql(u8, n.tag, "input");
    const input_type = if (is_input) (doc.getAttribute(control_id, "type") orelse "text") else "";
    const is_checkbox = is_input and std.ascii.eqlIgnoreCase(input_type, "checkbox");
    const is_radio = is_input and std.ascii.eqlIgnoreCase(input_type, "radio");
    const is_numeric = is_input and (std.ascii.eqlIgnoreCase(input_type, "number") or std.ascii.eqlIgnoreCase(input_type, "range"));

    const val = try dom_runtime_mod.forms.getValue(doc, allocator, control_id);
    defer allocator.free(val);

    // 1. required
    if (hasAttr(doc, control_id, "required")) {
        if (is_checkbox) {
            if (!dom_runtime_mod.forms.isChecked(doc, control_id)) {
                return .{ .valid = false, .invalid_node = control_id, .reason = .value_missing };
            }
        } else if (is_radio) {
            const nm = doc.getAttribute(control_id, "name") orelse "";
            const checked = if (form_id) |fid|
                radioGroupHasChecked(doc, fid, nm)
            else
                dom_runtime_mod.forms.isChecked(doc, control_id);
            if (!checked) {
                return .{ .valid = false, .invalid_node = control_id, .reason = .value_missing };
            }
        } else if (val.len == 0) {
            return .{ .valid = false, .invalid_node = control_id, .reason = .value_missing };
        }
    }

    // Empty non-required fields pass remaining constraints per HTML spec.
    if (val.len == 0 or is_checkbox or is_radio) return .{};

    // 2. minlength and maxlength, only for a value that the user changed last. Typing never
    // exceeds maxlength, but deleting can leave a longer value from the page above it.
    if (n.form_state.user_edited) {
        const units = input.utf16Length(val);
        if (input.lengthLimit(doc, control_id, "minlength")) |limit| {
            if (units < limit) return .{ .valid = false, .invalid_node = control_id, .reason = .too_short };
        }
        if (input.lengthLimit(doc, control_id, "maxlength")) |limit| {
            if (units > limit) return .{ .valid = false, .invalid_node = control_id, .reason = .too_long };
        }
    }

    // 3. min / max (numeric inputs)
    if (is_numeric) {
        const num_val = std.fmt.parseFloat(f64, std.mem.trim(u8, val, " \t\r\n")) catch null;
        if (num_val) |nv| {
            if (doc.getAttribute(control_id, "min")) |raw_min| {
                if (std.fmt.parseFloat(f64, std.mem.trim(u8, raw_min, " \t\r\n"))) |min_v| {
                    if (nv < min_v) {
                        return .{ .valid = false, .invalid_node = control_id, .reason = .range_underflow };
                    }
                } else |_| {}
            }
            if (doc.getAttribute(control_id, "max")) |raw_max| {
                if (std.fmt.parseFloat(f64, std.mem.trim(u8, raw_max, " \t\r\n"))) |max_v| {
                    if (nv > max_v) {
                        return .{ .valid = false, .invalid_node = control_id, .reason = .range_overflow };
                    }
                } else |_| {}
            }
        }
    }

    // 4. pattern (anchored full-string match per HTML §4.10.5.3.6 `^(?:pattern)$`)
    if (doc.getAttribute(control_id, "pattern")) |pat| {
        if (pat.len > 0) {
            const anchored = try std.fmt.allocPrint(allocator, "^(?:{s})$", .{pat});
            defer allocator.free(anchored);
            var compiled = js_mod.regexp.compile(allocator, anchored, "") catch |err| switch (err) {
                error.OutOfMemory => return error.OutOfMemory,
                else => return .{}, // Invalid regex pattern is ignored per HTML spec
            };
            defer compiled.deinit(allocator);
            const match_res = js_mod.regexp.exec(allocator, &compiled, val, 0, .{}) catch |err| switch (err) {
                error.OutOfMemory => return error.OutOfMemory,
                else => null,
            };
            if (match_res == null) {
                return .{ .valid = false, .invalid_node = control_id, .reason = .pattern_mismatch };
            }
        }
    }

    return .{};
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
    while (ch != none) : (ch = doc.nodes.items[ch].next_sibling) {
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
    while (ch != none) : (ch = doc.nodes.items[ch].next_sibling) {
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
        for (entry.name) |c| {
            switch (c) {
                '"' => try out.appendSlice(allocator, "%22"),
                '\r' => try out.appendSlice(allocator, "%0D"),
                '\n' => try out.appendSlice(allocator, "%0A"),
                else => try out.append(allocator, c),
            }
        }
        try out.appendSlice(allocator, "\"\r\n\r\n");
        try out.appendSlice(allocator, entry.value);
        try out.appendSlice(allocator, "\r\n");
    }
    try out.appendSlice(allocator, "--");
    try out.appendSlice(allocator, multipart_boundary);
    try out.appendSlice(allocator, "--\r\n");

    if (out.items.len > max_multipart_bytes) return error.FormTooLarge;
    return out.toOwnedSlice(allocator);
}

pub fn encodeTextPlainAlloc(
    allocator: std.mem.Allocator,
    entries: []const FormFieldEntry,
) ![]u8 {
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(allocator);
    for (entries) |entry| {
        if (out.items.len > max_multipart_bytes) return error.FormTooLarge;
        try out.appendSlice(allocator, entry.name);
        try out.append(allocator, '=');
        try out.appendSlice(allocator, entry.value);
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
    if (hasAttr(doc, form_id, "novalidate")) return true;
    if (submitter_id) |sid| {
        if (hasAttr(doc, sid, "formnovalidate")) return true;
    }
    return false;
}
