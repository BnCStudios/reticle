//! What a page asks the user while its script waits: `alert`, `confirm`, `prompt`, and whether the user
//! wants to leave a page whose `beforeunload` listeners are against it (HTML, "prompt to unload").

const std = @import("std");
const Bridge = @import("../bridge.zig").Bridge;
const devtools_dialogs = @import("../devtools/dialogs.zig");
const popups = @import("popups.zig");
const window_mod = @import("../bridge/window.zig");
const BrowserEngine = @import("../engine.zig").BrowserEngine;
const EngineState = @import("state.zig").EngineState;

pub const Kind = enum { alert, confirm, prompt, beforeunload };

pub const Dialog = struct {
    kind: Kind,
    message: []const u8 = "",
    /// What `prompt` begins with.
    default: []const u8 = "",
};

pub const Answer = struct {
    is_accepted: bool = false,
    /// What was put in for `prompt`, made with the allocator of the engine.
    text: ?[]u8 = null,

    pub fn deinit(self: Answer, allocator: std.mem.Allocator) void {
        if (self.text) |text| allocator.free(text);
    }
};

/// Who answers dialogs. Clients of DevTools have heard of the dialog when `wait` is called; it returns
/// once there is an answer, or none is to come. A script waits meanwhile, so nothing of the page may
/// be used but what clients say about its requests.
pub const Asker = struct {
    ctx: *anyopaque,
    wait: *const fn (ctx: *anyopaque, kind: Kind) anyerror!Answer,
};

/// No longer text is shown.
const max_text = 256 << 10;

pub fn show(st: *EngineState, dialog: Dialog) !Answer {
    const page = st.page;
    if (st.bridge.sandbox.modals and dialog.kind != .beforeunload) {
        st.console.push(.err, "dialog blocked: the frame is sandboxed") catch {};
        return .{};
    }
    // As in Chrome, a page cannot hold the user up with others while it is asked whether it may be left.
    if (page.is_asking_to_leave and dialog.kind != .beforeunload) return .{};
    const asker = st.options.dialogs orelse return dismissed(dialog.kind);
    if (st.dom.is_closed or !st.devtools.page_enabled) return dismissed(dialog.kind);
    try devtools_dialogs.opening(st, .{ .kind = dialog.kind, .message = shortened(dialog.message), .default = shortened(dialog.default) });
    const answer = try asker.wait(asker.ctx, dialog.kind);
    errdefer answer.deinit(st.allocator);
    try devtools_dialogs.closed(st, &answer);
    return answer;
}

/// When nobody is there to ask, the page can be left.
fn dismissed(kind: Kind) Answer {
    return .{ .is_accepted = kind == .beforeunload };
}

fn shortened(text: []const u8) []const u8 {
    if (text.len <= max_text) return text;
    var end: usize = max_text;
    while (end > 0 and text[end] & 0xc0 == 0x80) end -= 1;
    return text[0..end];
}

/// A client lets its script count as something that the user did in the window.
pub fn noteGesture(window: *EngineState) void {
    window.gesture_document = window.current_doc_id;
    popups.noteActivation(window);
}

fn isUsed(window: *const EngineState) bool {
    return window.human_activated or window.gesture_document != null and window.gesture_document.? == window.current_doc_id;
}

/// Whether the user did something in the window or in a frame of it. Else its listeners are not heard.
fn isUsedWithin(window: *Bridge) bool {
    for (window.shared.bridges.items) |used| {
        if (!isUsed(.of(used))) continue;
        var around: ?*Bridge = used;
        while (around) |known| : (around = known.parent) if (known == window) return true;
    }
    return false;
}

/// Whether the page may give way to another document. Its listeners hear of that now and not once more
/// when the document is there. For hosts that answer dialogs; for others it is always so. No script may
/// be running.
pub fn mayLeave(self: *BrowserEngine) !bool {
    const page = self.state.page;
    if (page.options.dialogs == null or !page.has_loaded_document or page.is_asking_to_leave) return true;
    page.is_asking_to_leave = true;
    defer page.is_asking_to_leave = false;
    const document = page.current_doc_id;
    var is_refused = false;
    const windows = &page.bridge.shared.bridges;
    var i: usize = 0;
    while (i < windows.items.len) : (i += 1) {
        const window = windows.items[i];
        if (window.dom.is_closed or !window.isScripted()) continue;
        const is_canceled = tell(window) catch |err| canceled: {
            var own: BrowserEngine = .{ .state = .of(window) };
            try own.noteScriptFailure("beforeunload", err);
            break :canceled false;
        };
        is_refused = is_refused or is_canceled and isUsedWithin(window);
    }
    // They cannot send the page elsewhere.
    self.dropPendingNavigation();
    if (is_refused) {
        const answer = try show(page, .{ .kind = .beforeunload });
        answer.deinit(page.allocator);
        if (!answer.is_accepted) return false;
    }
    page.left_document = document;
    return true;
}

/// Whether a listener of the window is against it.
fn tell(window: *Bridge) !bool {
    if (window.event_model == null) return false;
    const before = window.enter();
    defer window.leave(before);
    return window_mod.dispatchLeaving(window);
}
