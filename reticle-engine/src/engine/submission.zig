const std = @import("std");
const dom_runtime_mod = @import("dom_runtime");
const engine_mod = @import("../engine.zig");
const forms_mod = @import("../forms.zig");
const options_mod = @import("options.zig");
const net_mod = @import("net");
const form_entries = @import("../bridge/form_entries.zig");
const shared_mod = @import("../bridge/shared.zig");
const data_url = @import("data_url.zig");
const loads_mod = @import("loads.zig");
const popups = @import("popups.zig");
const SentForm = @import("sent_form.zig").SentForm;

const NodeId = dom_runtime_mod.NodeId;
const BrowserEngine = engine_mod.BrowserEngine;
const charset = net_mod.charset;
const SubmissionRecord = options_mod.SubmissionRecord;

pub fn lastSubmission(self: *const BrowserEngine) ?*const SubmissionRecord {
    if (self.state.last_submission) |*s| return s;
    return null;
}

pub fn submitForm(self: *BrowserEngine, selector: []const u8) !bool {
    const st = self.state;
    const form_id = (try st.dom.querySelector(st.allocator, selector)) orelse return error.FormNotFound;
    const submitted = try self.submitFormNode(form_id, null);
    try self.flushPendingNavigation();
    return submitted;
}

/// Submits a form for the user. Must only be called when no script is running.
pub fn submitFormNode(self: *BrowserEngine, form_id: NodeId, submitter_id: ?NodeId) !bool {
    if (!try self.planSubmission(form_id, submitter_id, false)) return false;
    try self.flushPendingNavigation();
    return true;
}

/// HTML, "submit": validates the form, fires `submit` and `formdata`, and lets the window that the form
/// names go there once no script runs. Returns whether it will. `is_by_method` is for `submit()`, which
/// asks neither the rules of the controls nor listeners.
pub fn planSubmission(self: *BrowserEngine, form_id: NodeId, submitter_id: ?NodeId, is_by_method: bool) !bool {
    const st = self.state;
    const own = shared_mod.at(&st.bridge, form_id).main();
    if (own != &st.bridge) {
        var other: BrowserEngine = .{ .state = .of(own) };
        return other.planSubmission(form_id, submitter_id, is_by_method);
    }
    if (!isThere(self, form_id) or form_entries.isTelling(&st.bridge, form_id, "formdata")) return false;
    if (st.bridge.sandbox.forms) {
        st.console.push(.err, "form blocked: the frame is sandboxed") catch {};
        return false;
    }
    if (!is_by_method and !try mayGo(self, form_id, submitter_id)) return false;

    const encoding = forms_mod.encodingOf(&st.dom, form_id, st.bridge.encoding);
    const entries = try form_entries.construct(&st.bridge, form_id, submitter_id, charset.nameOf(encoding)) orelse return false;
    defer forms_mod.freeEntries(st.allocator, entries);
    if (!isThere(self, form_id)) return false;

    const choices: forms_mod.Choices = .of(&st.dom, form_id, submitter_id);
    // No dialog can be shown yet, and nothing else follows from such a form.
    if (choices.method == .dialog) return false;
    const action = try actionOf(self, choices.action) orelse return false;
    defer st.allocator.free(action);
    if (std.ascii.startsWithIgnoreCase(action, "javascript:")) return false;
    const name = choices.target orelse baseTarget(self) orelse "";
    const target = popups.choose(own, name);
    if (target == .refused) {
        st.console.push(.err, "form blocked: the frame may not go there") catch {};
        return false;
    }

    var prepared = try forms_mod.encodeSubmission(st.allocator, entries, &choices, action, encoding);
    defer prepared.deinit(st.allocator);
    // An address with its content in it is nobody's, and only a frame can go there.
    if (target != .window or target.window.parent == null or !data_url.isDataUrl(prepared.url)) try self.checkUrlAllowed(prepared.url);
    if (!try self.checkCsp(.form_action, prepared.url, null, null)) {
        st.console.push(.err, "csp blocked form submission") catch {};
        return false;
    }
    const window = switch (target) {
        .window => |window| window,
        .popup, .new => return sendAway(self, form_id, target, name, &prepared, is_by_method),
        .refused => unreachable,
    };
    const sent = try SentForm.create(st, form_id, &prepared);
    errdefer sent.destroy();
    try record(self, &prepared);
    // What a listener sent with `submit()` does not go when the form does.
    if (!is_by_method) dropPlanned(self, form_id);
    var there: BrowserEngine = .{ .state = .of(window) };
    there.queueNavigation(.{ .submission = sent });
    return true;
}

/// Sends the form to a window of another page, or to a new one. Its address says nothing to a policy of
/// this page any more once a server sends it on.
fn sendAway(self: *BrowserEngine, form_id: NodeId, target: popups.Choice, name: []const u8, prepared: *const forms_mod.PreparedSubmission, is_by_method: bool) !bool {
    const st = self.state;
    try record(self, prepared);
    if (!is_by_method) dropPlanned(self, form_id);
    const relation: popups.Relation = .of(st.dom.getAttribute(form_id, "rel") orelse "", name);
    const wanted: popups.Wanted = .{
        .url = prepared.url,
        .name = name,
        .has_opener = relation.has_opener,
        .has_referrer = relation.has_referrer,
        .method = prepared.method,
        .body = prepared.body,
        .content_type = prepared.content_type,
    };
    if (target == .popup) {
        try popups.send(st, target.popup, &wanted);
        return true;
    }
    return try popups.open(st, &wanted) != null;
}

fn isThere(self: *const BrowserEngine, form_id: NodeId) bool {
    const dom = &self.state.dom;
    const n = dom.get(form_id) orelse return false;
    return !dom.is_closed and std.mem.eql(u8, n.tag, "form") and dom.isConnected(form_id);
}

/// Whether neither the rules of the controls nor a listener keep the form from being sent.
fn mayGo(self: *BrowserEngine, form_id: NodeId, submitter_id: ?NodeId) !bool {
    const st = self.state;
    for ([_][]const u8{ "invalid", "submit" }) |name| if (form_entries.isTelling(&st.bridge, form_id, name)) return false;
    if (!forms_mod.shouldSkipValidation(&st.dom, form_id, submitter_id)) {
        var unhandled: std.ArrayList(NodeId) = .empty;
        defer unhandled.deinit(st.allocator);
        const found = try forms_mod.validateFormReporting(st.allocator, &st.dom, st.events, form_id, true, &unhandled);
        if (!found.valid) {
            if (!st.dom.is_closed) try self.reportInvalid(unhandled.items);
            return false;
        }
    }
    var event: dom_runtime_mod.Event = .{
        .type_name = "submit",
        .bubbles = true,
        .cancelable = true,
        .composed = true,
        .is_trusted = true,
        .detail = if (submitter_id) |id| .{ .integer = id } else .none,
    };
    return try st.events.dispatch(&st.dom, form_id, &event) and isThere(self, form_id);
}

/// The absolute address that `action` stands for, which the caller frees. Null when it is none.
fn actionOf(self: *BrowserEngine, raw: []const u8) !?[]u8 {
    const st = self.state;
    const text = std.mem.trim(u8, raw, " \t\r\n\x0c");
    const has_address = !st.isPage() or std.mem.indexOf(u8, st.current_url, "://") != null;
    const own = if (has_address) st.current_url else "http://localhost/";
    if (text.len == 0) return try st.allocator.dupe(u8, own);
    return if (has_address) self.resolveUrl(text) else loads_mod.resolveAgainst(st.allocator, own, text);
}

/// What the first `<base>` with a target says.
pub fn baseTarget(self: *const BrowserEngine) ?[]const u8 {
    const doc = &self.state.dom;
    var id = if (doc.get(doc.head_id)) |head| head.first_child else return null;
    while (doc.get(id)) |n| : (id = n.next_sibling) {
        if (n.kind == .element and std.mem.eql(u8, n.tag, "base")) if (doc.getAttribute(id, "target")) |name| return name;
    }
    return null;
}

/// Wherever the form was about to go, it does not.
fn dropPlanned(self: *BrowserEngine, form_id: NodeId) void {
    for (self.state.bridge.shared.bridges.items) |bridge| {
        if (bridge.dom.is_closed) continue;
        var window: BrowserEngine = .{ .state = .of(bridge) };
        const planned = window.state.pending_nav orelse continue;
        if (planned == .submission and planned.submission.form == form_id) window.dropPendingNavigation();
    }
}

fn record(self: *BrowserEngine, prepared: *const forms_mod.PreparedSubmission) !void {
    const st = self.state;
    var made: SubmissionRecord = .{ .method = prepared.method, .url = &.{}, .body = &.{} };
    errdefer made.deinit(st.allocator);
    try made.remember(st.allocator, loads_mod.senderOf(st));
    made.url = try st.allocator.dupe(u8, prepared.url);
    made.body = try st.allocator.dupe(u8, prepared.body);
    if (prepared.content_type) |text| made.content_type = try st.allocator.dupe(u8, text);
    if (st.last_submission) |*old| old.deinit(st.allocator);
    st.last_submission = made;
}

/// Takes the page to the answer if a registered route has one; otherwise leaves the submission to the
/// host. Takes `sent`.
pub fn navigateSubmission(self: *BrowserEngine, sent: *SentForm) !void {
    var is_kept = false;
    defer if (!is_kept) sent.destroy();
    if (self.findRouteEntry(loads_mod.withoutFragment(sent.url))) |route| return self.navigateMatchedRoute(sent.url, route);
    if (try self.navigateToRoute(sent.url)) return;
    try self.noteUnloadedNavigation(sent.method, sent.url, sent.body, sent.content_type);
    errdefer self.dropUnloadedNavigation();
    try self.state.unloaded.?.remember(self.state.allocator, sent.from);
    self.state.unloaded_form = sent;
    is_kept = true;
}
