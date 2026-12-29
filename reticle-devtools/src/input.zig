//! Single translator from raw pointer/keyboard input to trusted DOM events and default actions.
//!
//! `DevToolsSession` and the unified engine both drive this module, so protocol input, native
//! `click()`/`typeText()` calls, and agent actions all share one event order.
//!
//! The `host` argument of every dispatch function must provide what `dispatchMouse` lists.

const std = @import("std");
const dom_rt = @import("dom_runtime");
const input_types = @import("input_types.zig");
const input_parse = @import("input_parse.zig");
const input_keys = @import("input_keys.zig");
const input_targets = @import("input_targets.zig");
const text_units = @import("text_units.zig");
pub const text_boundaries = @import("text_boundaries.zig");
const input_fire = @import("input_fire.zig");
const input_mouse = @import("input_mouse.zig");
const input_keyboard = @import("input_keyboard.zig");
const input_edit = @import("input_edit.zig");

const Dom = dom_rt.Dom;
const NodeId = dom_rt.NodeId;
const none = dom_rt.none;
const Event = dom_rt.Event;
pub const Origin = dom_rt.EventOrigin;
pub const Modifiers = dom_rt.Modifiers;
pub const MouseButton = input_types.MouseButton;
pub const MouseInput = input_types.MouseInput;
pub const KeyInput = input_types.KeyInput;
pub const InputState = input_types.InputState;
pub const InputStates = input_types.InputStates;
pub const Outcome = input_types.Outcome;
pub const Parsed = input_parse.Parsed;
pub const parseMouse = input_parse.parseMouse;
pub const parseKey = input_parse.parseKey;
pub const loggedKeyName = input_keys.loggedKeyName;
pub const codeForKey = input_keys.codeForKey;
pub const keyDownFor = input_keys.keyDownFor;
pub const isFormControl = input_targets.isFormControl;
pub const isTextEditable = input_targets.isTextEditable;
pub const acceptedText = @import("input_number.zig").acceptedText;
pub const lengthLimit = input_targets.lengthLimit;
pub const utf16Length = text_units.utf16Length;
pub const backspaceEnd = text_units.backspaceEnd;
pub const moveFocus = input_fire.moveFocus;
pub const fireTextEvents = input_fire.fireTextEvents;
pub const isDisabledControl = input_targets.isDisabledControl;
pub const findActivation = input_targets.findActivation;
pub const sendClick = input_mouse.sendClick;
/// The `host` of this and of every other dispatch function must provide:
///
///     inputDom() *Dom
///     inputDispatcher() *EventDispatcher
///     inputEpoch() u64                      changes whenever the document is replaced
///     inputHitTest(x: f32, y: f32) !?NodeId topmost element whose box is at a viewport point
///     inputIsRendered(id: NodeId) !bool     whether the element has a visible box
///     inputIsVisible(id: NodeId) !bool      the same, but the box may be empty
///     inputScrollOffset() [2]f64            current document scroll offset
///     inputScroll(dx: f64, dy: f64) !void
///     inputFieldView(id: NodeId) !?FieldView the text of a field as it is laid out, until the next change
///     inputClipboardRead(allocator, origin) !?[]u8
///     inputClipboardWrite(text: []const u8, origin) !void
///     inputSettle() !void                   called after each event so script mutations land
///     inputMutated() !void                  called after the translator mutates the DOM itself
///     inputHumanGesture() void              called only for human-origin activation input
///     inputSubmit(form: NodeId, submitter: ?NodeId) !bool
///     inputFollowLink(href: []const u8) !bool
///     inputFollowPending() !void            runs any navigation that scripts asked for
pub const dispatchMouse = input_mouse.dispatchMouse;
pub const dispatchKey = input_keyboard.dispatchKey;
pub const insertText = input_edit.insertText;
pub const typeText = input_edit.typeText;
pub const selectAll = input_edit.selectAll;
pub const chooseOption = @import("input_options.zig").chooseOption;

pub fn isEnter(in: KeyInput) bool {
    return std.mem.eql(u8, in.key, "Enter") or std.mem.eql(u8, in.text, "\r") or std.mem.eql(u8, in.text, "\n");
}

pub fn isSpace(in: KeyInput) bool {
    return std.mem.eql(u8, in.key, " ");
}

/// Ctrl/Meta chords are shortcuts; Ctrl+Alt is AltGr and still produces text.
pub fn isShortcut(in: KeyInput) bool {
    return in.modifiers.meta or (in.modifiers.ctrl and !in.modifiers.alt);
}

/// Control characters other than a line break are never typed.
pub fn makesCharacter(in: KeyInput) bool {
    return in.text.len > 0 and (isEnter(in) or !std.ascii.isControl(in.text[0]));
}
