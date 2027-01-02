const std = @import("std");
const dom_rt = @import("dom_runtime");
const render_mod = @import("render");
const json_rpc = @import("json_rpc.zig");
const input = @import("input.zig");
const session = @import("session.zig");
const session_layout = @import("session_layout.zig");

const DevToolsSession = session.DevToolsSession;
const ensureLayout = session_layout.ensureLayout;
const findLayoutNodeForDom = session_layout.findLayoutNodeForDom;
const mapRenderDomToLiveDom = session_layout.mapRenderDomToLiveDom;

/// Adapts the session to the shared translator in `input.zig`. The session has no form
/// submission or link navigation, so those default actions report `false`.
const InputHost = struct {
    sess: *DevToolsSession,

    pub fn inputDom(self: InputHost) *dom_rt.Dom {
        return &self.sess.doc;
    }

    pub fn inputDispatcher(self: InputHost) *dom_rt.EventDispatcher {
        return &self.sess.dispatcher;
    }

    pub fn inputEpoch(self: InputHost) u64 {
        return self.sess.loader_seq;
    }

    pub fn inputHitTest(self: InputHost, x: f32, y: f32) !?dom_rt.NodeId {
        const page = try ensureLayout(self.sess);
        const hit = render_mod.hitTestPage(page, x, y) orelse return null;
        return mapRenderDomToLiveDom(self.sess, page, hit.dom_node);
    }

    pub fn inputIsRendered(self: InputHost, id: dom_rt.NodeId) !bool {
        const page = try ensureLayout(self.sess);
        const li = findLayoutNodeForDom(self.sess, page, id) orelse return false;
        const ln = page.tree.getNode(li) orelse return false;
        if (!ln.style.visible) return false;
        const rect = try render_mod.client_rects.bounds(page, li, .document);
        return rect.w > 0 and rect.h > 0;
    }

    pub fn inputIsVisible(self: InputHost, id: dom_rt.NodeId) !bool {
        const page = try ensureLayout(self.sess);
        const li = findLayoutNodeForDom(self.sess, page, id) orelse return false;
        const ln = page.tree.getNode(li) orelse return false;
        return ln.style.visible;
    }

    pub fn inputFieldView(self: InputHost, id: dom_rt.NodeId) !?render_mod.FieldView {
        const page = try ensureLayout(self.sess);
        return render_mod.FieldView.of(page, findLayoutNodeForDom(self.sess, page, id) orelse return null);
    }

    pub fn inputClipboardRead(self: InputHost, allocator: std.mem.Allocator, origin: input.Origin) !?[]u8 {
        return self.sess.clipboard.read(allocator, origin);
    }

    pub fn inputClipboardWrite(self: InputHost, text: []const u8, origin: input.Origin) anyerror!void {
        try self.sess.clipboard.write(self.sess.allocator, text, origin);
    }

    pub fn inputScrollOffset(_: InputHost) [2]f64 {
        return .{ 0, 0 };
    }

    pub fn inputScroll(_: InputHost, _: f64, _: f64) !void {}

    pub fn inputSearch(_: InputHost) !void {}

    pub fn inputSettle(self: InputHost) !void {
        self.sess.focused_node = self.sess.doc.activeElement();
    }

    pub fn inputMutated(_: InputHost) !void {}

    pub fn inputHumanGesture(_: InputHost) void {}

    pub fn inputSubmit(_: InputHost, _: dom_rt.NodeId, _: ?dom_rt.NodeId) !bool {
        return false;
    }

    pub fn inputFollowLink(_: InputHost, _: dom_rt.NodeId) !bool {
        return false;
    }

    pub fn inputFollowPending(_: InputHost) !void {}
};

/// `focused_node` is a public field that callers may set directly, so make the document
/// agree with it before translating input.
fn inputHost(self: *DevToolsSession) InputHost {
    if (self.focused_node != self.doc.activeElement()) {
        if (self.focused_node) |id| {
            _ = self.doc.focus(id);
        } else {
            _ = self.doc.blur();
        }
    }
    return .{ .sess = self };
}

fn inputResponse(self: *DevToolsSession, req_id: ?i64, result: anyerror!input.Outcome) ![]u8 {
    const fired: anyerror!void = if (result) |_| input.fireTextEvents(InputHost{ .sess = self }) else |err| err;
    fired catch |err| {
        if (err == error.OutOfMemory) return error.OutOfMemory;
        return json_rpc.formatError(self.allocator, req_id, json_rpc.ErrorCode.server_error, @errorName(err));
    };
    return json_rpc.formatResponse(self.allocator, req_id, "{}");
}

pub fn handleInputMouse(self: *DevToolsSession, req_id: ?i64, params: ?std.json.ObjectMap) ![]u8 {
    return switch (input.parseMouse(params)) {
        .invalid => |msg| json_rpc.formatError(self.allocator, req_id, json_rpc.ErrorCode.invalid_params, msg),
        .ok => |ev| inputResponse(self, req_id, input.dispatchMouse(inputHost(self), &self.input_states, ev, .human)),
    };
}

pub fn handleInputKey(self: *DevToolsSession, req_id: ?i64, params: ?std.json.ObjectMap) ![]u8 {
    return switch (input.parseKey(params)) {
        .invalid => |msg| json_rpc.formatError(self.allocator, req_id, json_rpc.ErrorCode.invalid_params, msg),
        .ok => |ev| inputResponse(self, req_id, input.dispatchKey(inputHost(self), &self.input_states, ev, .human)),
    };
}

pub fn handleInputInsertText(self: *DevToolsSession, req_id: ?i64, params: ?std.json.ObjectMap) ![]u8 {
    const text = json_rpc.getStringParam(params, "text") orelse {
        return json_rpc.formatError(self.allocator, req_id, json_rpc.ErrorCode.invalid_params, "Missing text");
    };
    return inputResponse(self, req_id, input.insertText(inputHost(self), text, .human));
}

pub fn handleDomFocus(self: *DevToolsSession, req_id: ?i64, params: ?std.json.ObjectMap) ![]u8 {
    const nid_i = json_rpc.getIntParam(params, "nodeId") orelse json_rpc.getIntParam(params, "backendNodeId") orelse {
        return json_rpc.formatError(self.allocator, req_id, json_rpc.ErrorCode.invalid_params, "Missing nodeId");
    };
    const nid = std.math.cast(dom_rt.NodeId, nid_i) orelse {
        return json_rpc.formatError(self.allocator, req_id, json_rpc.ErrorCode.invalid_params, "Invalid nodeId");
    };
    const focused = input.moveFocus(inputHost(self), nid) catch |err| {
        if (err == error.OutOfMemory) return error.OutOfMemory;
        return json_rpc.formatError(self.allocator, req_id, json_rpc.ErrorCode.server_error, @errorName(err));
    };
    if (!focused) {
        return json_rpc.formatError(self.allocator, req_id, json_rpc.ErrorCode.server_error, "Element is not focusable");
    }
    return json_rpc.formatResponse(self.allocator, req_id, "{}");
}
