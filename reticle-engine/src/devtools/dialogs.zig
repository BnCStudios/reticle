//! `Page.javascriptDialogOpening` and `Page.javascriptDialogClosed`. The host answers
//! `Page.handleJavaScriptDialog`, as the script waits there.

const dialogs = @import("../engine/dialogs.zig");
const EngineState = @import("../engine/state.zig").EngineState;
const frames = @import("frames.zig");

pub fn opening(st: *EngineState, dialog: dialogs.Dialog) !void {
    try st.devtools.events.pushValue("Page.javascriptDialogOpening", .{
        .url = st.current_url,
        .frameId = frames.nameOf(st.devtools, st.place.frame),
        .message = dialog.message,
        .type = @tagName(dialog.kind),
        .hasBrowserHandler = false,
        .defaultPrompt = dialog.default,
    });
}

pub fn closed(st: *EngineState, answer: *const dialogs.Answer) !void {
    try st.devtools.events.pushValue("Page.javascriptDialogClosed", .{
        .frameId = frames.nameOf(st.devtools, st.place.frame),
        .result = answer.is_accepted,
        .userInput = answer.text orelse "",
    });
}
