//! `online` and `offline`: the windows of a page hear when the network comes and goes.

const bridge_mod = @import("../bridge.zig");
const engine_mod = @import("../engine.zig");

const Bridge = bridge_mod.Bridge;
const BrowserEngine = engine_mod.BrowserEngine;

/// No script may be running.
pub fn noteNetwork(self: *BrowserEngine, is_online: bool) !void {
    const name = if (is_online) "online" else "offline";
    const windows = &self.state.bridge.shared.bridges;
    // A listener can open and close frames.
    var i: usize = 0;
    while (i < windows.items.len) : (i += 1) {
        const window = windows.items[i];
        if (window.dom.is_closed or !window.isScripted()) continue;
        tell(window, name) catch |err| {
            var own: BrowserEngine = .{ .state = .of(window) };
            try own.noteScriptFailure(name, err);
        };
    }
    self.state.js.drainMicrotasks() catch |err| try self.noteScriptFailure("microtask", err);
    try self.flushPendingNavigation();
}

fn tell(window: *Bridge, name: []const u8) !void {
    const before = window.enter();
    defer window.leave(before);
    try window.dispatchWindowEvent(name, null);
}
