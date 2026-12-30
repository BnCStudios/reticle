const std = @import("std");
const dom_rt = @import("dom_runtime");

const FieldButton = @import("render").FieldButton;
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

pub const ButtonPress = struct {
    target: NodeId = none,
    epoch: u64 = 0,
};

/// A selection that the held button extends.
pub const Drag = struct {
    pub const Unit = enum { character, word, paragraph };

    field: NodeId = none,
    epoch: u64 = 0,
    unit: Unit = .character,
    /// What the press selected, which stays selected.
    anchor: [2]u32 = .{ 0, 0 },
    /// The press was on selected text. That stays selected until the release puts the caret there.
    on_selection: bool = false,
};

/// Input state that must survive between separate press/release or keydown/keyup messages.
pub const InputState = struct {
    buttons: u16 = 0,
    presses: std.EnumArray(MouseButton, ButtonPress) = .initFill(.{}),
    /// Set by a cancelled pointerdown until the last button is released. It drops the mouse events
    /// and, with mousedown, the focus change that is mousedown's default action.
    suppress_compat_mouse: bool = false,
    space_target: NodeId = none,
    drag: Drag = .{},
    /// The button of a field that was pressed.
    button: ?FieldButton = null,
    /// The number field whose buttons changed it since the press.
    stepped: NodeId = none,
    suppress_char: bool = false,

    pub fn reset(self: *InputState) void {
        self.* = .{};
    }
};

/// Where the caret would like to be sideways while it moves up and down. Any other change of the
/// selection ends that.
const Goal = struct {
    field: NodeId = none,
    selection: dom_rt.text_edit.Selection = .{},
    column: f32 = 0,
};

/// Input state kept per origin, so an agent action between a person's press and release (or the
/// other way round) cannot disturb the gesture in progress. They share the selection as they
/// share the focus, and with it how it moves on.
pub const InputStates = struct {
    /// A file input activated by the user, until the host takes it.
    file_chooser: ?NodeId = null,
    states: std.EnumArray(Origin, InputState) = .initFill(.{}),
    goal: Goal = .{},

    pub fn of(self: *InputStates, origin: Origin) *InputState {
        return self.states.getPtr(origin);
    }

    pub fn columnFor(self: *const InputStates, field: NodeId, selection: dom_rt.text_edit.Selection) ?f32 {
        return if (self.goal.field == field and std.meta.eql(self.goal.selection, selection)) self.goal.column else null;
    }

    pub fn reset(self: *InputStates) void {
        self.* = .{};
    }
};

pub const Outcome = struct {
    file_chooser: ?NodeId = null,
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
