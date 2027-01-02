const std = @import("std");
const dom_runtime_mod = @import("dom_runtime");
const render_mod = @import("render");
const devtools_mod = @import("../devtools.zig");
const engine_mod = @import("../engine.zig");
const options_mod = @import("options.zig");
const popups = @import("popups.zig");

const input = @import("devtools").input;
const Dom = dom_runtime_mod.Dom;
const NodeId = dom_runtime_mod.NodeId;
const none = dom_runtime_mod.none;
const BrowserEngine = engine_mod.BrowserEngine;
const ClickResult = options_mod.ClickResult;

/// Presses and releases the left button at a viewport point, as a human pointer.
pub fn click(self: *BrowserEngine, x: f32, y: f32) !ClickResult {
    return self.clickAs(x, y, .human);
}

pub fn clickAs(self: *BrowserEngine, x: f32, y: f32, origin: input.Origin) !ClickResult {
    const pressed = try self.dispatchMouseInput(.{ .kind = .pressed, .x = x, .y = y }, origin);
    var res = ClickResult{
        .hit = pressed.hit,
        .dom_node = if (pressed.hit) pressed.target else none,
        .navigated = pressed.navigated,
        .default_prevented = pressed.default_prevented,
    };
    if (pressed.navigated) return res;

    const released = try self.dispatchMouseInput(.{ .kind = .released, .x = x, .y = y }, origin);
    res.clicked = released.clicked;
    res.default_prevented = res.default_prevented or released.default_prevented;
    res.navigated = released.navigated;
    res.submitted = released.submitted;
    if (!released.navigated) {
        if (self.state.dom.activeElement()) |active| {
            if (active == res.dom_node or self.state.dom.isAncestor(active, res.dom_node)) res.focused_node = active;
        }
    }
    return res;
}

/// Types into the focused element, one key press per character, as a human keyboard.
pub fn typeText(self: *BrowserEngine, text: []const u8) !void {
    if (self.state.dom.activeElement() == null) return error.NoFocusedInput;
    _ = try self.typeTextAs(text, .human);
}

pub fn typeTextAs(self: *BrowserEngine, text: []const u8, origin: input.Origin) !input.Outcome {
    return self.typeTextInto(null, text, origin);
}

/// Types into the focused element. With `target`, typing stops once that element loses focus.
pub fn typeTextInto(self: *BrowserEngine, target: ?NodeId, text: []const u8, origin: input.Origin) !input.Outcome {
    const st = self.state;
    var buf: [48]u8 = undefined;
    // The text itself stays out of the trace because it may be a password.
    const detail = std.fmt.bufPrint(&buf, "bytes={d}", .{text.len}) catch unreachable;
    try traceInput(self, "typeText", detail, origin);
    const doc_id = st.current_doc_id;
    return settleInput(self, doc_id, input.typeText(InputHost{ .engine = self }, &st.input_states, text, origin, target));
}

pub fn dispatchMouseInput(self: *BrowserEngine, event: input.MouseInput, origin: input.Origin) !input.Outcome {
    const st = self.state;
    var buf: [1400]u8 = undefined;
    const detail = std.fmt.bufPrint(&buf, "x={d:.2} y={d:.2} button={s}", .{ event.x, event.y, @tagName(event.button) }) catch "";
    try traceInput(self, switch (event.kind) {
        .pressed => "mousePressed",
        .released => "mouseReleased",
        .moved => "mouseMoved",
        .wheel => "mouseWheel",
    }, detail, origin);
    const doc_id = st.current_doc_id;
    return settleInput(self, doc_id, input.dispatchMouse(InputHost{ .engine = self }, &st.input_states, event, origin));
}

pub fn dispatchKeyInput(self: *BrowserEngine, event: input.KeyInput, origin: input.Origin) !input.Outcome {
    const st = self.state;

    try traceInput(self, switch (event.kind) {
        .key_down => "keyDown",
        .raw_key_down => "rawKeyDown",
        .char => "char",
        .key_up => "keyUp",
    }, input.loggedKeyName(event), origin);
    const doc_id = st.current_doc_id;
    return settleInput(self, doc_id, input.dispatchKey(InputHost{ .engine = self }, &st.input_states, event, origin));
}

/// Inserts text at the focused field without key events (CDP `Input.insertText`).
pub fn insertText(self: *BrowserEngine, text: []const u8) !input.Outcome {
    const st = self.state;
    try traceInput(self, "insertText", "", .human);
    const doc_id = st.current_doc_id;
    return settleInput(self, doc_id, input.insertText(InputHost{ .engine = self }, text, .human));
}

/// Selects all text of the focused `field`, as Control+A does.
pub fn selectFieldText(self: *BrowserEngine, field: NodeId, origin: input.Origin) !void {
    input.selectAll(InputHost{ .engine = self }, field, origin) catch |err| if (err != error.InputDocumentReplaced) return err;
    try self.flushPendingNavigation();
}

/// Focuses a `select` and chooses its option number `index`, as a person does from the list.
pub fn chooseOption(self: *BrowserEngine, select: NodeId, index: usize, origin: input.Origin) !input.Outcome {
    const doc_id = self.state.current_doc_id;
    return settleInput(self, doc_id, input.chooseOption(InputHost{ .engine = self }, select, index, origin));
}

/// Focuses an element with focus events. Returns false when it cannot take focus.
pub fn focusNode(self: *BrowserEngine, node: NodeId) !bool {
    const moved = input.moveFocus(InputHost{ .engine = self }, node) catch |err| switch (err) {
        error.InputDocumentReplaced => return true,
        else => return err,
    };
    try self.flushPendingNavigation();
    return moved;
}

/// Sends a click that a script makes and does what follows from it. Returns whether nothing canceled it.
pub fn clickFromScript(self: *BrowserEngine, target: NodeId, event: *dom_runtime_mod.Event) !bool {
    const st = self.state;
    // Groups of radio buttons and labels are looked for in the whole document.
    if (input.findActivation(&st.dom, target, event).kind != .none) try st.js.inner.chargeElements(st.dom.nodes.count);
    var out: input.Outcome = .{};
    const doc_id = st.current_doc_id;
    try input.sendClick(InputHost{ .engine = self, .is_script = true }, target, event, &out);
    if (out.file_chooser) |node| {
        if (st.current_doc_id == doc_id and popups.activatedFor(&st.bridge)) st.input_states.file_chooser = node;
    }
    return !event.default_prevented;
}

/// Finishes one input action: runs any navigation its listeners requested.
fn settleInput(self: *BrowserEngine, doc_id: u64, result: anyerror!input.Outcome) !input.Outcome {
    var outcome = result catch |err| {
        // A navigation asked for before the failure must not run during a later call.
        if (err != error.OutOfMemory) self.flushPendingNavigation() catch {};
        return err;
    };
    try self.flushPendingNavigation();
    if (self.state.current_doc_id != doc_id) outcome.navigated = true;
    return outcome;
}

fn traceInput(self: *BrowserEngine, name: []const u8, detail: []const u8, origin: input.Origin) !void {
    const st = self.state;
    try st.devtools.trace.recordWithOrigin(st.epoch_s, st.timers.now_ms, .input, name, detail, origin);
}

/// Number of human presses and key presses so far. Agent input never changes this.
pub fn humanGestureCount(self: *const BrowserEngine) u64 {
    return self.state.human_gestures;
}

/// Whether a human has interacted with the current document.
pub fn hasHumanActivation(self: *const BrowserEngine) bool {
    return self.state.human_activated;
}

/// Takes the focus from an element that was disabled or hidden since the last frame. Whether a style
/// hides it is known only once the page is laid out again.
fn leaveLostFocus(self: *BrowserEngine) !void {
    const st = self.state;
    const active = st.dom.active_element;
    if (active == none) return;
    const laid_out = !st.layout_dirty and st.cached_page != null and st.rendered_generation == st.dom.generation;
    if (st.dom.isFocusable(active) and (!laid_out or try self.mayShowFocus(active))) return;
    try self.moveScriptFocus(null);
}

/// Fires the events that a frame does: about focus that an element could not keep, and about
/// selections and scrolling that changed since the last one.
pub fn fireTextEvents(self: *BrowserEngine) !void {
    try leaveLostFocus(self);
    if (self.state.dom.text_events.items.len == 0) return;
    input.fireTextEvents(InputHost{ .engine = self }) catch |err| switch (err) {
        error.InputDocumentReplaced => {},
        else => return err,
    };
}

/// Focuses the first of `nodes` that can take focus, with focus events.
pub fn focusFirst(self: *BrowserEngine, nodes: []const NodeId) !void {
    for (nodes) |node| {
        if (!self.state.dom.isFocusable(node) or !try self.mayShowFocus(node)) continue;
        return self.moveScriptFocus(node);
    }
}

/// Focuses the first of these invalid controls that can take focus and tells the user about it.
pub fn reportInvalid(self: *BrowserEngine, nodes: []const NodeId) !void {
    try self.focusFirst(nodes);
    const doc = &self.state.dom;
    const active = doc.activeElement() orelse return;
    if (std.mem.indexOfScalar(NodeId, nodes, active) == null) return;
    doc.reported_control = active;
    doc.text_state_generation +%= 1;
}

pub fn moveScriptFocus(self: *BrowserEngine, target: ?NodeId) !void {
    const moved = input.moveFocus(InputHost{ .engine = self }, target) catch |err| switch (err) {
        error.InputDocumentReplaced => return,
        else => return err,
    };
    const doc = &self.state.dom;
    if (target) |field| if (moved and doc.activeElement() == field) dom_runtime_mod.text_edit.reveal(doc, field);
}

/// How far the text of a field is scrolled, after scrolling it to where a number is given.
pub fn scrollField(self: *BrowserEngine, node: NodeId, to: [2]?f32) ![2]f32 {
    const host = InputHost{ .engine = self };
    if (try host.inputFieldView(node) == null) return .{ 0, 0 };
    if (to[0] != null or to[1] != null) {
        dom_runtime_mod.text_edit.scrollTo(&self.state.dom, node, to);
        _ = try self.ensureLayout();
    }
    return self.state.dom.get(node).?.form_state.text.scroll;
}

/// Adapts the engine to the shared input translator in the devtools package.
pub const InputHost = struct {
    engine: *BrowserEngine,
    /// A script is running, so the document stays until it ends.
    is_script: bool = false,

    pub fn inputDom(self: InputHost) *Dom {
        return &self.engine.state.dom;
    }

    pub fn inputDispatcher(self: InputHost) *dom_runtime_mod.EventDispatcher {
        return self.engine.state.events;
    }

    pub fn inputEpoch(self: InputHost) u64 {
        return self.engine.state.current_doc_id;
    }

    pub fn inputHitTest(self: InputHost, x: f32, y: f32) anyerror!?NodeId {
        return self.engine.hitTestDom(x, y);
    }

    pub fn inputIsRendered(self: InputHost, id: NodeId) anyerror!bool {
        const page = try self.engine.ensureLayout();
        const li = devtools_mod.findLayoutNodeForDom(page, id) orelse return false;
        const ln = page.tree.getNode(li) orelse return false;
        if (!ln.style.visible) return false;
        const rect = try render_mod.client_rects.bounds(page, li, .document);
        return rect.w > 0 and rect.h > 0;
    }

    pub fn inputIsVisible(self: InputHost, id: NodeId) anyerror!bool {
        return self.engine.mayShowFocus(id);
    }

    pub fn inputFieldView(self: InputHost, id: NodeId) anyerror!?render_mod.FieldView {
        const page = try self.engine.ensureLayout();
        return render_mod.FieldView.of(page, devtools_mod.findLayoutNodeForDom(page, id) orelse return null);
    }

    pub fn inputClipboardRead(self: InputHost, allocator: std.mem.Allocator, origin: input.Origin) anyerror!?[]u8 {
        const st = self.engine.state;
        const text = if (st.options.clipboard) |clipboard|
            try clipboard.read(clipboard.ctx, allocator, origin) orelse return null
        else
            return st.own_clipboard.read(allocator, origin);
        if (std.unicode.utf8ValidateSlice(text)) return text;
        allocator.free(text);
        return null;
    }

    pub fn inputClipboardWrite(self: InputHost, text: []const u8, origin: input.Origin) anyerror!void {
        const st = self.engine.state;
        if (st.options.clipboard) |clipboard| return clipboard.write(clipboard.ctx, text, origin);
        try st.own_clipboard.write(st.allocator, text, origin);
    }

    pub fn inputScrollOffset(self: InputHost) [2]f64 {
        return .{ self.engine.state.scroll_x, self.engine.state.scroll_y };
    }

    pub fn inputScroll(self: InputHost, dx: f64, dy: f64) anyerror!void {
        _ = try self.engine.scroll(@floatCast(dx), @floatCast(dy));
    }

    /// To be called before the whole document is looked through, which a script pays for.
    pub fn inputSearch(self: InputHost) anyerror!void {
        if (self.is_script) try self.engine.state.js.inner.chargeElements(self.engine.state.dom.nodes.count);
    }

    pub fn inputSettle(self: InputHost) anyerror!void {
        try self.engine.state.bridge.documentChanged(.undefined);
    }

    pub fn inputMutated(self: InputHost) anyerror!void {
        try self.engine.state.bridge.documentChanged(.undefined);
    }

    pub fn inputHumanGesture(self: InputHost) void {
        self.engine.state.human_gestures += 1;
        self.engine.state.human_activated = true;
        popups.noteActivation(self.engine.state);
    }

    pub fn inputSubmit(self: InputHost, form: NodeId, submitter: ?NodeId) anyerror!bool {
        if (!self.is_script) return self.engine.submitFormNode(form, submitter);
        const st = self.engine.state;
        if (st.dom.isInert(form)) return false;
        return self.engine.planSubmission(form, submitter, false) catch |err| self.refused(err);
    }

    pub fn inputFollowLink(self: InputHost, link: NodeId) anyerror!bool {
        if (self.engine.state.dom.isInert(link)) return false;
        if (self.engine.followDownload(link) catch |err| return self.refused(err)) return false;
        const href = self.engine.state.dom.getAttribute(link, "href") orelse return false;
        if (popups.followLink(self.engine, link, href) catch |err| return self.refused(err)) return false;
        // A navigation that a listener asked for stays queued unless the link replaces the document.
        if (!self.is_script) return self.engine.followHref(href, false, @import("loads.zig").senderOf(self.engine.state));
        const st = self.engine.state;
        const url = try self.engine.resolveUrl(href) orelse return false;
        defer st.allocator.free(url);
        st.bridge.host.location_assign.?(st.bridge.host.ctx, url, false, &st.bridge) catch |err| return self.refused(err);
        return true;
    }

    /// A page does not hear why it may not go somewhere.
    fn refused(self: InputHost, err: anyerror) anyerror!bool {
        _ = try self.engine.state.bridge.refused(err, .undefined);
        return false;
    }

    pub fn inputFollowPending(self: InputHost) anyerror!void {
        try self.engine.flushPendingNavigation();
    }
};
