//! The boxes of frames in the documents around them, which are the viewports of the documents in them.

const std = @import("std");
const render_mod = @import("render");
const bridge_frames = @import("../bridge/frames.zig");
const Bridge = @import("../bridge.zig").Bridge;
const engine_mod = @import("../engine.zig");
const style_images = @import("style_images.zig");

const BrowserEngine = engine_mod.BrowserEngine;
const EngineState = engine_mod.EngineState;
const NodeId = @import("dom_runtime").NodeId;

/// The content box of an element in whole pixels, as it is painted. Null if it has none.
pub fn sizeOf(page: *const render_mod.PageContext, element: NodeId) ?[2]u32 {
    const id = page.boxes.get(element) orelse return null;
    const content = render_mod.snapToPixels(page.tree.nodes.items[id].geom.content);
    if (!(content.w >= 1 and content.h >= 1)) return null;
    return .{ std.math.lossyCast(u32, content.w), std.math.lossyCast(u32, content.h) };
}

/// Gives the document in a frame the size of its box, which needs a layout of the documents around it.
/// Returns false for one that has no box, whose size stays.
pub fn fit(self: *BrowserEngine) error{OutOfMemory}!bool {
    const window = &self.state.bridge;
    const parent = window.parent orelse return true;
    const frame = bridge_frames.holding(window) orelse return true;
    const element = frame.element;
    var around: BrowserEngine = .{ .state = .of(parent) };
    const page = around.ensureLayout() catch |err| return if (err == error.OutOfMemory) error.OutOfMemory else true;
    setSize(self.state, sizeOf(page, element) orelse return false);
    return true;
}

/// `fit` for a window that script asks for its size.
pub fn fitWindow(window: *Bridge) error{OutOfMemory}!bool {
    if (window.parent == null) return true;
    var self: BrowserEngine = .{ .state = .of(window) };
    return fit(&self);
}

pub fn setSize(st: *EngineState, size: [2]u32) void {
    const most = engine_mod.max_viewport_dim;
    const width = @min(size[0], most);
    const height = @min(size[1], most);
    const is_first = !st.has_box;
    st.has_box = true;
    if (st.options.viewport_width == width and st.options.viewport_height == height) return;
    st.options.viewport_width = width;
    st.options.viewport_height = height;
    st.layout_dirty = true;
    style_images.noteMedia(st);
    if (!is_first) st.is_resized = true;
}

/// Tells the windows of frames that have another size than before. No script may be running.
pub fn tellResized(self: *BrowserEngine) !void {
    const st = self.state;
    const window: *Bridge = &st.bridge;
    if (window.parent == null or !st.events.hears(st.dom.window_id, "resize")) {
        st.is_resized = false;
        return;
    }
    _ = try fit(self);
    if (!st.is_resized) return;
    st.is_resized = false;
    st.js.resetInstructionCount();
    window.dispatchWindowEvent("resize", null) catch |err| try self.noteScriptFailure("resize", err);
    st.js.drainMicrotasks() catch |err| try self.noteScriptFailure("microtask", err);
}
