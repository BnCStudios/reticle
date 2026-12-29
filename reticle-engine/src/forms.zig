const std = @import("std");
const dom_runtime_mod = @import("dom_runtime");
const net_mod = @import("net");
const validation_mod = @import("validation.zig");

const Dom = dom_runtime_mod.Dom;
const NodeId = dom_runtime_mod.NodeId;
const none = dom_runtime_mod.none;
const EventDispatcher = dom_runtime_mod.EventDispatcher;
const InputType = dom_runtime_mod.input_value.Type;
const charset_mod = net_mod.charset;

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
    /// Of a file its name.
    value: []u8,
    is_file: bool = false,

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
    const controls = try controlsOf(allocator, doc, form_id);
    defer allocator.free(controls);

    var first_failure: ValidationResult = .{};
    for (controls) |control| {
        const cid = control.node;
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

pub const Control = struct { node: NodeId, is_disabled: bool };

/// The controls that belong to a form, wherever in its tree they are, in tree order: the "submittable
/// elements whose form owner is form" of HTML. The caller frees them.
pub fn controlsOf(allocator: std.mem.Allocator, doc: *const Dom, form: NodeId) ![]Control {
    const root = doc.rootOfTree(form);
    var walk: Walk = .{ .allocator = allocator, .doc = doc, .form = form };
    errdefer walk.found.deinit(allocator);
    // Elsewhere the `form` attribute does not count.
    if (doc.isInDocument(form)) {
        walk.counts_attribute = true;
        if (doc.getAttribute(form, "id")) |id| if (id.len > 0 and doc.getElementByIdIn(root, id) == form) {
            walk.name = id;
        };
    }
    try walk.visit(root, none, false, 0);
    return walk.found.toOwnedSlice(allocator);
}

const Walk = struct {
    allocator: std.mem.Allocator,
    doc: *const Dom,
    form: NodeId,
    counts_attribute: bool = false,
    /// What a `form` attribute has to say for this form.
    name: ?[]const u8 = null,
    found: std.ArrayList(Control) = .empty,

    /// `around` is the nearest form around the node.
    fn visit(self: *Walk, id: NodeId, around: NodeId, is_disabled: bool, depth: usize) !void {
        const doc = self.doc;
        if (depth > doc.limits.max_depth or self.found.items.len >= max_form_entries) return;
        const n = doc.get(id) orelse return;
        var inside = around;
        var disables = false;
        if (n.kind == .element) {
            if (std.mem.eql(u8, n.tag, "form")) inside = id;
            if (std.mem.eql(u8, n.tag, "datalist")) return;
            if (std.mem.eql(u8, n.tag, "fieldset")) disables = dom_runtime_mod.forms.isDisabled(doc, id);
            for ([_][]const u8{ "input", "textarea", "select", "button" }) |tag| if (std.mem.eql(u8, n.tag, tag)) {
                if (self.owns(id, inside)) try self.found.append(self.allocator, .{ .node = id, .is_disabled = is_disabled or dom_runtime_mod.forms.isDisabled(doc, id) });
                break;
            };
        }
        // What is in the first legend of a disabled fieldset is not disabled by it.
        var is_legend_due = disables;
        var child = n.first_child;
        while (doc.get(child)) |c| : (child = c.next_sibling) {
            const is_free = is_legend_due and c.kind == .element and std.mem.eql(u8, c.tag, "legend");
            if (is_free) is_legend_due = false;
            try self.visit(child, inside, is_disabled or (disables and !is_free), depth + 1);
        }
    }

    fn owns(self: *const Walk, id: NodeId, inside: NodeId) bool {
        if (self.counts_attribute) if (self.doc.getAttribute(id, "form")) |wanted| {
            return std.mem.eql(u8, wanted, self.name orelse return false);
        };
        return inside == self.form;
    }
};

pub fn isSubmitButton(doc: *const Dom, id: NodeId) bool {
    const n = doc.get(id) orelse return false;
    if (n.kind != .element) return false;
    if (std.mem.eql(u8, n.tag, "button")) {
        const kind = doc.getAttribute(id, "type") orelse return true;
        return !std.ascii.eqlIgnoreCase(kind, "button") and !std.ascii.eqlIgnoreCase(kind, "reset");
    }
    const kind = InputType.of(doc, id) orelse return false;
    return kind == .submit or kind == .image;
}

/// The entries of a form in tree order: HTML, "constructing the entry list", but for what listeners of
/// `formdata` make of it. `charset` is the name that a field called `_charset_` tells.
pub fn collectFormEntries(
    allocator: std.mem.Allocator,
    doc: *const Dom,
    form_id: NodeId,
    submitter_id: ?NodeId,
    charset: []const u8,
) ![]FormFieldEntry {
    const controls = try controlsOf(allocator, doc, form_id);
    defer allocator.free(controls);
    var out: std.ArrayList(FormFieldEntry) = .empty;
    errdefer {
        for (out.items) |*e| e.deinit(allocator);
        out.deinit(allocator);
    }
    for (controls) |control| if (!control.is_disabled) try appendEntries(allocator, doc, control.node, control.node == submitter_id, charset, &out);
    return out.toOwnedSlice(allocator);
}

fn appendEntries(allocator: std.mem.Allocator, doc: *const Dom, id: NodeId, is_submitter: bool, charset: []const u8, out: *std.ArrayList(FormFieldEntry)) !void {
    const control = dom_runtime_mod.forms;
    const name = doc.getAttribute(id, "name") orelse "";
    const tag = doc.get(id).?.tag;
    const kind = InputType.of(doc, id);
    if (std.mem.eql(u8, tag, "button") and !is_submitter) return;
    if (kind) |known| switch (known) {
        .submit, .image, .reset, .button => if (!is_submitter) return,
        .checkbox, .radio => if (!control.isChecked(doc, id)) return,
        else => {},
    };
    if (kind == .image) {
        // Where the picture was clicked is not known here.
        for ([_][]const u8{ "x", "y" }) |side| {
            const full = try std.mem.concat(allocator, u8, &.{ name, if (name.len > 0) "." else "", side });
            defer allocator.free(full);
            try appendEntry(allocator, out, full, "0", false);
        }
        return;
    }
    if (name.len == 0) return;
    if (std.mem.eql(u8, tag, "select")) {
        var chosen = control.nextChosen(doc, id, null);
        while (chosen) |option| : (chosen = control.nextChosen(doc, id, option)) {
            if (out.items.len >= max_form_entries) return;
            if (control.isOptionDisabled(doc, option)) continue;
            const value = try control.optionValue(doc, allocator, option);
            defer allocator.free(value);
            try appendEntry(allocator, out, name, value, false);
        }
        return;
    }
    if (kind == .hidden and std.ascii.eqlIgnoreCase(name, "_charset_")) return appendEntry(allocator, out, name, charset, false);
    const value = try control.getValue(doc, allocator, id);
    defer allocator.free(value);
    try appendEntry(allocator, out, name, value, kind == .file);
}

fn appendEntry(allocator: std.mem.Allocator, out: *std.ArrayList(FormFieldEntry), name: []const u8, value: []const u8, is_file: bool) !void {
    try out.ensureUnusedCapacity(allocator, 1);
    const own_name = try allocator.dupe(u8, name);
    errdefer allocator.free(own_name);
    out.appendAssumeCapacity(.{ .name = own_name, .value = try allocator.dupe(u8, value), .is_file = is_file });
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
        try appendQuoted(allocator, &out, entry.name, true);
        if (entry.is_file) {
            try out.appendSlice(allocator, "\"; filename=\"");
            try appendQuoted(allocator, &out, entry.value, false);
            try out.appendSlice(allocator, "\"\r\nContent-Type: application/octet-stream\r\n\r\n");
        } else {
            try out.appendSlice(allocator, "\"\r\n\r\n");
            try appendSent(allocator, &out, entry.value);
        }
        try out.appendSlice(allocator, "\r\n");
    }
    try out.appendSlice(allocator, "--");
    try out.appendSlice(allocator, multipart_boundary);
    try out.appendSlice(allocator, "--\r\n");

    if (out.items.len > max_multipart_bytes) return error.FormTooLarge;
    return out.toOwnedSlice(allocator);
}

/// The name of a file keeps its line breaks as they are.
fn appendQuoted(allocator: std.mem.Allocator, out: *std.ArrayList(u8), text: []const u8, is_name: bool) !void {
    var sent: net_mod.forms.Sent = .{ .text = text };
    for (0..2 * text.len) |i| {
        const c = if (is_name) sent.next() orelse return else if (i < text.len) text[i] else return;
        switch (c) {
            '"' => try out.appendSlice(allocator, "%22"),
            '\r' => try out.appendSlice(allocator, "%0D"),
            '\n' => try out.appendSlice(allocator, "%0A"),
            else => try out.append(allocator, c),
        }
    }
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

/// What a form and the button that sends it say about where and how: HTML, "attributes for form
/// submission". The texts belong to the document.
pub const Choices = struct {
    method: enum { get, post, dialog },
    enctype: FormEnctype,
    action: []const u8,
    /// Null when neither says anything.
    target: ?[]const u8,

    pub fn of(doc: *const Dom, form: NodeId, submitter: ?NodeId) Choices {
        const method = std.mem.trim(u8, said(doc, form, submitter, "method", "formmethod") orelse "", " \t\r\n");
        return .{
            .method = if (std.ascii.eqlIgnoreCase(method, "post")) .post else if (std.ascii.eqlIgnoreCase(method, "dialog")) .dialog else .get,
            .enctype = .parse(said(doc, form, submitter, "enctype", "formenctype")),
            .action = said(doc, form, submitter, "action", "formaction") orelse "",
            .target = said(doc, form, submitter, "target", "formtarget"),
        };
    }

    fn said(doc: *const Dom, form: NodeId, submitter: ?NodeId, attribute: []const u8, of_button: []const u8) ?[]const u8 {
        if (submitter) |button| if (doc.getAttribute(button, of_button)) |text| return text;
        return doc.getAttribute(form, attribute);
    }
};

/// "Pick an encoding for the form". `usual` is that of the document.
pub fn encodingOf(doc: *const Dom, form: NodeId, usual: charset_mod.Encoding) charset_mod.Encoding {
    const text = doc.getAttribute(form, "accept-charset") orelse return charset_mod.outputOf(usual);
    var labels = std.mem.tokenizeAny(u8, text, " \t\r\n\x0c");
    while (labels.next()) |label| if (charset_mod.named(label)) |found| return charset_mod.outputOf(found);
    return .utf8;
}

/// What is sent to `action`, the absolute address without the entries.
pub fn encodeSubmission(allocator: std.mem.Allocator, entries: []const FormFieldEntry, choices: *const Choices, action: []const u8, encoding: charset_mod.Encoding) !PreparedSubmission {
    var arena_state: std.heap.ArenaAllocator = .init(allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const encoded = try arena.alloc(FormFieldEntry, entries.len);
    const fields = try arena.alloc(net_mod.forms.FormField, entries.len);
    for (entries, encoded, fields) |entry, *to, *field| {
        to.* = .{ .name = try charset_mod.encodeForForm(arena, entry.name, encoding), .value = try charset_mod.encodeForForm(arena, entry.value, encoding), .is_file = entry.is_file };
        field.* = .{ .name = to.name, .value = to.value };
    }
    if (choices.method != .post) {
        const query = try net_mod.forms.encodeFormUrlEncodedAlloc(arena, fields, net_mod.url.max_query_bytes);
        const url = try withQuery(allocator, action, query);
        errdefer allocator.free(url);
        if (url.len > net_mod.url.max_url_bytes) return error.FormTooLarge;
        return .{ .method = .GET, .enctype = choices.enctype, .url = url, .body = try allocator.dupe(u8, ""), .content_type = null };
    }
    const url = try allocator.dupe(u8, action);
    errdefer allocator.free(url);
    const body = switch (choices.enctype) {
        .urlencoded => try net_mod.forms.encodeFormUrlEncodedAlloc(allocator, fields, net_mod.forms.max_form_encoded_bytes),
        .multipart => try encodeMultipartAlloc(allocator, encoded),
        .text_plain => try encodeTextPlainAlloc(allocator, encoded),
    };
    errdefer allocator.free(body);
    return .{ .method = .POST, .enctype = choices.enctype, .url = url, .body = body, .content_type = try allocator.dupe(u8, choices.enctype.mimeType()) };
}

/// "Mutate action URL": the query is another one, also when it is empty, and the fragment stays.
fn withQuery(allocator: std.mem.Allocator, url: []const u8, query: []const u8) ![]u8 {
    const hash = std.mem.indexOfScalar(u8, url, '#') orelse url.len;
    const start = std.mem.indexOfScalar(u8, url[0..hash], '?') orelse hash;
    return std.mem.concat(allocator, u8, &.{ url[0..start], "?", query, url[hash..] });
}

/// What a form in a document at `base_url_raw` sends when no script has a say in it.
pub fn prepareSubmission(
    allocator: std.mem.Allocator,
    doc: *const Dom,
    form_id: NodeId,
    submitter_id: ?NodeId,
    base_url_raw: []const u8,
) !PreparedSubmission {
    const choices: Choices = .of(doc, form_id, submitter_id);
    const encoding = encodingOf(doc, form_id, .utf8);
    const entries = try collectFormEntries(allocator, doc, form_id, submitter_id, charset_mod.nameOf(encoding));
    defer freeEntries(allocator, entries);
    const base: net_mod.url.Url = try .parse(base_url_raw);
    const resolved = try base.resolve(choices.action);
    var buf: [net_mod.url.max_url_bytes]u8 = undefined;
    return encodeSubmission(allocator, entries, &choices, try resolved.formatHrefWithFragment(&buf), encoding);
}

pub fn shouldSkipValidation(doc: *const Dom, form_id: NodeId, submitter_id: ?NodeId) bool {
    if (doc.getAttribute(form_id, "novalidate") != null) return true;
    if (submitter_id) |sid| {
        if (doc.getAttribute(sid, "formnovalidate") != null) return true;
    }
    return false;
}
