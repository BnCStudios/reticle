const Bridge = @import("../bridge.zig").Bridge;

/// Every API family that scripts see. Each entry adds its own properties and may add to the objects
/// that earlier entries made, so the order here is the order in which scripts enumerate them.
const families = .{
    @import("console_api.zig"),
    @import("timers_api.zig"),
    @import("event_object.zig"),
    @import("nodes.zig"),
    @import("wrappers.zig"),
    @import("event_target.zig"),
    @import("handlers.zig"),
    @import("markup.zig"),
    @import("shadow.zig"),
    @import("focus.zig"),
    @import("form_api.zig"),
    @import("content.zig"),
    @import("controls.zig"),
    @import("reflected.zig"),
    @import("text_selection.zig"),
    @import("document.zig"),
    @import("web_storage.zig"),
    @import("location.zig"),
    @import("history.zig"),
    @import("window.zig"),
    @import("frames.zig"),
    @import("dialogs.zig"),
    @import("popups.zig"),
    @import("css_namespace.zig"),
    @import("viewport_api.zig"),
    @import("crypto.zig"),
    @import("navigator.zig"),
    @import("performance.zig"),
    @import("hosted_apis.zig"),
    @import("interfaces.zig"),
};

pub fn install(self: *Bridge) !void {
    try @import("collection.zig").install(self);
    inline for (families) |family| try family.install(self);
}
