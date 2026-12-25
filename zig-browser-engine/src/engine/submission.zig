const std = @import("std");
const dom_runtime_mod = @import("dom_runtime");
const engine_mod = @import("../engine.zig");
const forms_mod = @import("../forms.zig");
const options_mod = @import("options.zig");
const state_mod = @import("state.zig");

const NodeId = dom_runtime_mod.NodeId;
const BrowserEngine = engine_mod.BrowserEngine;
const PendingNavigation = state_mod.PendingNavigation;
const SubmissionRecord = options_mod.SubmissionRecord;

pub fn lastSubmission(self: *const BrowserEngine) ?*const SubmissionRecord {
    if (self.state.last_submission) |*s| return s;
    return null;
}

pub fn submitForm(self: *BrowserEngine, selector: []const u8) !bool {
    const st = self.state;
    try st.bridge.syncWrappersToDom();
    const form_id = (try st.dom.querySelector(st.allocator, selector)) orelse return error.FormNotFound;
    const submitted = try self.submitFormNode(form_id, null);
    try self.flushPendingNavigation();
    return submitted;
}

/// Submits a form for the user. Must only be called when no script is running.
pub fn submitFormNode(self: *BrowserEngine, form_id: NodeId, submitter_id: ?NodeId) !bool {
    const nav = try self.prepareFormSubmission(form_id, submitter_id, false) orelse return false;
    defer nav.deinit(self.state.allocator);
    self.dropPendingNavigation();
    try self.navigateSubmission(nav.submission.url, nav.submission.method, nav.submission.body_len);
    return true;
}

/// Validates the form, fires `submit`, and records the submission. Returns the navigation
/// that completes it, or null when the page or the constraints stopped it.
pub fn prepareFormSubmission(
    self: *BrowserEngine,
    form_id: NodeId,
    submitter_id: ?NodeId,
    bypass_validation_and_event: bool,
) !?PendingNavigation {
    const st = self.state;
    if (!st.dom.isConnected(form_id)) return null;
    if (!bypass_validation_and_event) {
        if (!forms_mod.shouldSkipValidation(&st.dom, form_id, submitter_id)) {
            var unhandled: std.ArrayList(NodeId) = .empty;
            defer unhandled.deinit(st.allocator);
            const vres = try forms_mod.validateFormReporting(st.allocator, &st.dom, &st.events, form_id, true, &unhandled);
            try st.bridge.syncWrappersToDom();
            if (!vres.valid) {
                try self.reportInvalid(unhandled.items);
                return null;
            }
        }

        var ev = dom_runtime_mod.Event{
            .type_name = "submit",
            .bubbles = true,
            .cancelable = true,
            .is_trusted = true,
        };
        const not_prevented = try st.events.dispatch(&st.dom, form_id, &ev);
        try st.bridge.syncWrappersToDom();
        if (!not_prevented or !st.dom.isConnected(form_id)) return null;
    }

    const base_url = if (std.mem.indexOf(u8, st.current_url, "://") != null)
        st.current_url
    else
        "http://localhost/";

    var req = try forms_mod.prepareSubmission(
        st.allocator,
        &st.dom,
        form_id,
        submitter_id,
        base_url,
    );
    defer req.deinit(st.allocator);

    try self.checkUrlAllowed(req.url);
    if (!try self.checkCsp(.form_action, req.url, null, null)) {
        st.console.push(.err, "csp blocked form submission") catch {};
        return null;
    }

    const nav_url = try st.allocator.dupe(u8, req.url);
    errdefer st.allocator.free(nav_url);
    var committed = false;
    const url_dup = try st.allocator.dupe(u8, req.url);
    errdefer if (!committed) st.allocator.free(url_dup);
    const body_dup = try st.allocator.dupe(u8, req.body);
    errdefer if (!committed) st.allocator.free(body_dup);
    const ct_dup: ?[]u8 = if (req.content_type) |ct| try st.allocator.dupe(u8, ct) else null;
    errdefer if (!committed) if (ct_dup) |ct| st.allocator.free(ct);

    if (st.last_submission) |*old| old.deinit(st.allocator);
    st.last_submission = .{
        .method = req.method,
        .url = url_dup,
        .body = body_dup,
        .content_type = ct_dup,
    };
    committed = true;
    return .{ .submission = .{ .url = nav_url, .method = req.method, .body_len = req.body.len } };
}

/// Navigates if a registered route matches the submitted URL; otherwise leaves the submission
/// to the host and emits CDP Network events for it.
pub fn navigateSubmission(
    self: *BrowserEngine,
    url: []const u8,
    method: dom_runtime_mod.forms.FormMethod,
    body_len: usize,
) !void {
    const st = self.state;
    if (try self.navigateToRoute(url)) return;
    // Preparing a submission records it, and only the last one prepared is still pending.
    if (st.last_submission) |sent| try self.noteUnloadedNavigation(sent.method, sent.url, sent.body, sent.content_type);
    const req_id = st.devtools.nextRequestId();
    const method_name = if (method == .POST) "POST" else "GET";
    try st.devtools.noteNetworkRequestWillBeSent(st.epoch_s, st.timers.now_ms, req_id, url, method_name, "Document");
    try st.devtools.noteNetworkResponseReceived(st.epoch_s, st.timers.now_ms, req_id, url, 200, "OK", "text/html", &.{}, "Document");
    try st.devtools.noteNetworkLoadingFinished(st.epoch_s, st.timers.now_ms, req_id, body_len);
}
