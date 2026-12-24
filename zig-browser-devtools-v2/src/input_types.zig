const std = @import("std");
const dom_rt = @import("dom_runtime_v2");

const NodeId = dom_rt.NodeId;
const none = dom_rt.none;
const Origin = dom_rt.EventOrigin;
const Modifiers = dom_rt.Modifiers;

pub const MouseKind = enum { pressed, released, moved, wheel };

pub const MouseButton = enum {
    none,
    left,
    middle,
    right,
    back,
    forward,

    pub fn domButton(self: MouseButton) i8 {
        return switch (self) {
            .none => -1,
            .left => 0,
            .middle => 1,
            .right => 2,
            .back => 3,
            .forward => 4,
        };
    }

    pub fn mask(self: MouseButton) u16 {
        return switch (self) {
            .none => 0,
            .left => 1,
            .right => 2,
            .middle => 4,
            .back => 8,
            .forward => 16,
        };
    }
};

pub const MouseInput = struct {
    kind: MouseKind,
    x: f64,
    y: f64,
    button: MouseButton = .left,
    /// Overrides the tracked button bitmask when the caller supplies one.
    buttons: ?u16 = null,
    click_count: u32 = 1,
    modifiers: Modifiers = .{},
    delta_x: f64 = 0,
    delta_y: f64 = 0,
};

pub const KeyKind = enum { key_down, raw_key_down, char, key_up };

pub const KeyInput = struct {
    kind: KeyKind,
    key: []const u8,
    code: []const u8 = "",
    text: []const u8 = "",
    modifiers: Modifiers = .{},
    location: u8 = 0,
    repeat: bool = false,
    /// When set, the key has no effect once a listener moved focus away from this element.
    only_target: NodeId = none,
};

const ButtonPress = struct {
    target: NodeId = none,
    epoch: u64 = 0,
};

/// Input state that must survive between separate press/release or keydown/keyup messages.
pub const InputState = struct {
    buttons: u16 = 0,
    presses: std.EnumArray(MouseButton, ButtonPress) = .initFill(.{}),
    /// Set by a cancelled pointerdown until the last button is released. It drops the mouse events
    /// and, with mousedown, the focus change that is mousedown's default action.
    suppress_compat_mouse: bool = false,
    space_target: NodeId = none,
    suppress_char: bool = false,

    pub fn reset(self: *InputState) void {
        self.* = .{};
    }
};

/// All text of one field. Without it the caret is at the end of the focused field; no other
/// selection exists yet.
pub const TextSelection = struct {
    field: NodeId = none,
    epoch: u64 = 0,
    /// A script that changes the value moves the caret to its end, even if it then puts the old
    /// value back.
    value_revision: u64 = 0,
    /// Notices a new default value, which has no revision.
    value_hash: u64 = 0,

    pub fn of(host: anytype, field: NodeId, value: []const u8) TextSelection {
        return .{
            .field = field,
            .epoch = host.inputEpoch(),
            .value_revision = host.inputDom().get(field).?.form_state.value_revision,
            .value_hash = std.hash.Wyhash.hash(0, value),
        };
    }

    pub fn covers(self: TextSelection, host: anytype, field: NodeId, value: []const u8) bool {
        return self.field == field and std.meta.eql(self, of(host, field, value));
    }
};

/// Input state kept per origin, so an agent action between a person's press and release (or the
/// other way round) cannot disturb the gesture in progress. They share the selection as they
/// share the focus.
pub const InputStates = struct {
    states: std.EnumArray(Origin, InputState) = .initFill(.{}),
    selection: TextSelection = .{},

    pub fn of(self: *InputStates, origin: Origin) *InputState {
        return self.states.getPtr(origin);
    }

    pub fn reset(self: *InputStates) void {
        self.* = .{};
    }
};

pub const Outcome = struct {
    hit: bool = false,
    target: NodeId = none,
    clicked: bool = false,
    default_prevented: bool = false,
    text_inserted: bool = false,
    /// Enter in a text area inserted no line break.
    line_break_rejected: bool = false,
    navigated: bool = false,
    submitted: bool = false,
    /// Characters of `typeText` that took effect.
    typed_characters: usize = 0,
};
