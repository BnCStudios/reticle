//! Acting on a control that an observation named. All of it goes through the engine's `agent.zig`,
//! which looks once more before it does anything.

const std = @import("std");
const turret = @import("turret");
const engine_mod = @import("engine");
const devtools = @import("devtools");
const state_mod = @import("state.zig");

const agent = engine_mod.agent;
const Call = turret.registry.Call;
const Outcome = engine_mod.input.Outcome;
const Tab = state_mod.Tab;

pub const Done = struct {
    tab: u32,
    url: []const u8,
    title: []const u8,
    /// Another document is there now.
    navigated: bool,
    submitted: bool,
    settled: bool,
    /// Why the page that the action led to did not load.
    navigation_error: ?[]const u8,
};

/// The tab that was observed, if nothing changed on it since.
pub fn fresh(call: *Call, text: []const u8) !Tab {
    const at = state_mod.At.parse(text) orelse return call.raise(error.InvalidArguments, "`at` must come from page.observe", .{});
    const tab = state_mod.stateOf(call).find(at.tab) orelse return call.raise(error.NoTab, "tab {d} is not open", .{at.tab});
    const now: state_mod.At = try .of(tab);
    if (now.document != at.document) return call.raise(error.Stale, "the tab shows another document than the one that was observed; observe it again", .{});
    if (now.revision != at.revision) return call.raise(error.Stale, "the page changed since it was observed; observe it again", .{});
    return tab;
}

/// The page has to be as it was observed.
pub fn perform(call: *Call, tab: Tab, node: u32, action: agent.Action) !Outcome {
    const first = try request(tab, node, action);
    const reason = switch (first) {
        .performed => |outcome| return outcome,
        .refused => |reason| reason,
    };
    if (reason != .outside_viewport) return refuse(call, reason);
    const engine = tab.engine();
    const before = try identityOf(call, tab, node);
    try engine.scrollToElement(node);
    // Listeners hear of the scrolling and may change the control.
    try engine.fireTextEvents();
    if (before != try identityOf(call, tab, node)) return changed(call);
    return switch (try request(tab, node, action)) {
        .performed => |outcome| outcome,
        .refused => |still| refuse(call, still),
    };
}

fn request(tab: Tab, node: u32, action: agent.Action) !agent.Result {
    var buf: [32]u8 = undefined;
    const engine = tab.engine();
    return agent.act(engine, .{
        .document_id = std.fmt.bufPrint(&buf, "doc-{d}", .{engine.documentId()}) catch unreachable,
        .revision = try engine.documentRevision(),
        .node = node,
        .action = action,
    });
}

fn refuse(call: *Call, reason: agent.Refusal) anyerror {
    const message = std.mem.cutPrefix(u8, reason.message(), "Refused: ") orelse reason.message();
    return switch (reason) {
        .stale_document, .stale_revision => call.raise(error.Stale, "{s}", .{message}),
        .unknown_control => call.raise(error.UnknownControl, "{s}", .{message}),
        .disabled => call.raise(error.Disabled, "{s}", .{message}),
        .hidden => call.raise(error.Hidden, "{s}", .{message}),
        .outside_viewport => call.raise(error.OutsideViewport, "{s}", .{message}),
        .covered => call.raise(error.Covered, "{s}", .{message}),
        .not_editable => call.raise(error.NotEditable, "{s}", .{message}),
        .not_focusable => call.raise(error.NotFocusable, "{s}", .{message}),
        .no_such_option => call.raise(error.NoSuchOption, "{s}", .{message}),
    };
}

pub fn changed(call: *Call) anyerror {
    return call.raise(error.Stale, "the page changed this control during the call; observe it again", .{});
}

/// What makes a control the one that was observed: its document, element, type, role and name.
pub fn identityOf(call: *Call, tab: Tab, node: u32) !u64 {
    const doc = tab.engine().dom();
    var hash: std.hash.Wyhash = .init(0);
    hash.update(std.mem.asBytes(&tab.engine().documentId()));
    if (!doc.isConnected(node)) return hash.final();
    const n = doc.get(node).?;
    const name = try devtools.a11y.computeAccessibleName(call.arena, doc, node, n);
    for ([_][]const u8{ n.tag, doc.getAttribute(node, "type") orelse "", doc.getAttribute(node, "name") orelse "", devtools.a11y.computeRole(doc, node, n), name }) |part| {
        hash.update(std.mem.asBytes(&@as(u64, part.len)));
        hash.update(part);
    }
    return hash.final();
}

/// Lets the page do what follows from the action.
pub fn finish(call: *Call, tab: Tab, outcome: Outcome, timeout_ms: u32) !Done {
    const st = state_mod.stateOf(call);
    const document = tab.engine().documentId();
    // The action has happened, so a request without time left still gets its answer.
    const end = tab.page.settle(.{ .timeout_ms = @max(1, @min(timeout_ms, st.leftMs())) }) catch |err| return state_mod.loadFailed(call, err);
    const place = try state_mod.placeOf(call.arena, tab, end == .settled);
    return .{
        .tab = place.tab,
        .url = place.url,
        .title = place.title,
        .navigated = outcome.navigated or tab.engine().documentId() != document,
        .submitted = outcome.submitted,
        .settled = place.settled,
        .navigation_error = if (tab.page.navigation_error) |err| @errorName(err) else null,
    };
}
