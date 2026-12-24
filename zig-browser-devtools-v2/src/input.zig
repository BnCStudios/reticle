//! Single translator from raw pointer/keyboard input to trusted DOM events and default actions.
//!
//! `DevToolsSession` and the unified engine both drive this module, so protocol input, native
//! `click()`/`typeText()` calls, and agent actions all share one event order.
//!
//! The `host` argument of every dispatch function must provide:
//!   inputDom() *Dom
//!   inputDispatcher() *EventDispatcher
//!   inputEpoch() u64                      changes whenever the document is replaced
//!   inputHitTest(x: f32, y: f32) !?NodeId topmost element whose box is at a viewport point
//!   inputIsRendered(id: NodeId) !bool     whether the element has a visible box
//!   inputIsVisible(id: NodeId) !bool      the same, but the box may be empty
//!   inputScrollOffset() [2]f64            current document scroll offset
//!   inputScroll(dx: f64, dy: f64) !void
//!   inputSettle() !void                   called after each event so script mutations land
//!   inputMutated() !void                  called after the translator mutates the DOM itself
//!   inputHumanGesture() void              called only for human-origin activation input
//!   inputSubmit(form: NodeId, submitter: ?NodeId) !bool
//!   inputFollowLink(href: []const u8) !bool
//!   inputFollowPending() !void            runs any navigation that scripts asked for

const std = @import("std");
const dom_rt = @import("dom_runtime_v2");
const json_rpc = @import("json_rpc.zig");

const Dom = dom_rt.Dom;
const NodeId = dom_rt.NodeId;
const none = dom_rt.none;
const Event = dom_rt.Event;

pub const Origin = dom_rt.EventOrigin;
pub const Modifiers = dom_rt.Modifiers;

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

    fn of(host: anytype, field: NodeId, value: []const u8) TextSelection {
        return .{
            .field = field,
            .epoch = host.inputEpoch(),
            .value_revision = host.inputDom().get(field).?.form_state.value_revision,
            .value_hash = std.hash.Wyhash.hash(0, value),
        };
    }

    fn covers(self: TextSelection, host: anytype, field: NodeId, value: []const u8) bool {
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

pub fn Parsed(comptime T: type) type {
    return union(enum) {
        ok: T,
        invalid: []const u8,
    };
}

// ---------------------------------------------------------------------------
// CDP parameter translation
// ---------------------------------------------------------------------------

fn parseModifiers(params: ?std.json.ObjectMap) Modifiers {
    const raw = json_rpc.getIntParam(params, "modifiers") orelse return .{};
    return @bitCast(@as(u8, @intCast(raw & 0x0f)));
}

pub fn parseMouse(params: ?std.json.ObjectMap) Parsed(MouseInput) {
    const type_name = json_rpc.getStringParam(params, "type") orelse return .{ .invalid = "Missing type" };
    const kind: MouseKind = if (std.mem.eql(u8, type_name, "mousePressed"))
        .pressed
    else if (std.mem.eql(u8, type_name, "mouseReleased"))
        .released
    else if (std.mem.eql(u8, type_name, "mouseMoved"))
        .moved
    else if (std.mem.eql(u8, type_name, "mouseWheel"))
        .wheel
    else
        return .{ .invalid = "Unsupported mouse event type" };

    const x = json_rpc.getFloatParam(params, "x") orelse return .{ .invalid = "Missing x" };
    const y = json_rpc.getFloatParam(params, "y") orelse return .{ .invalid = "Missing y" };

    const default_button: MouseButton = if (kind == .pressed or kind == .released) .left else .none;
    const button: MouseButton = if (json_rpc.getStringParam(params, "button")) |name|
        std.meta.stringToEnum(MouseButton, name) orelse return .{ .invalid = "Unknown button" }
    else
        default_button;

    const buttons: ?u16 = if (json_rpc.getIntParam(params, "buttons")) |raw|
        std.math.cast(u16, raw) orelse return .{ .invalid = "Invalid buttons" }
    else
        null;
    const click_count: u32 = if (json_rpc.getIntParam(params, "clickCount")) |raw|
        std.math.cast(u32, raw) orelse return .{ .invalid = "Invalid clickCount" }
    else
        1;

    return .{ .ok = .{
        .kind = kind,
        .x = x,
        .y = y,
        .button = button,
        .buttons = buttons,
        .click_count = click_count,
        .modifiers = parseModifiers(params),
        .delta_x = json_rpc.getFloatParam(params, "deltaX") orelse 0,
        .delta_y = json_rpc.getFloatParam(params, "deltaY") orelse 0,
    } };
}

pub fn parseKey(params: ?std.json.ObjectMap) Parsed(KeyInput) {
    const type_name = json_rpc.getStringParam(params, "type") orelse return .{ .invalid = "Missing type" };
    const kind: KeyKind = if (std.mem.eql(u8, type_name, "keyDown"))
        .key_down
    else if (std.mem.eql(u8, type_name, "rawKeyDown"))
        .raw_key_down
    else if (std.mem.eql(u8, type_name, "char"))
        .char
    else if (std.mem.eql(u8, type_name, "keyUp"))
        .key_up
    else
        return .{ .invalid = "Unsupported key event type" };

    const text = json_rpc.getStringParam(params, "text") orelse "";
    var code = json_rpc.getStringParam(params, "code") orelse "";
    var key = json_rpc.getStringParam(params, "key") orelse "";
    if (key.len == 0) {
        key = if (std.mem.eql(u8, code, "Space"))
            " "
        else if (std.mem.eql(u8, code, "Tab") or std.mem.eql(u8, code, "Enter") or
            std.mem.eql(u8, code, "Backspace") or std.mem.eql(u8, code, "Delete"))
            code
        else if (std.mem.eql(u8, text, "\r") or std.mem.eql(u8, text, "\n"))
            "Enter"
        else if (isSingleCharacter(text))
            text
        else
            "Unidentified";
    } else if (std.mem.eql(u8, key, "Space")) {
        key = " ";
    }
    if (code.len == 0) code = codeForKey(key);

    const location: u8 = if (json_rpc.getIntParam(params, "location")) |raw|
        (if (raw >= 0 and raw <= 3) @intCast(raw) else return .{ .invalid = "Invalid location" })
    else
        0;

    return .{ .ok = .{
        .kind = kind,
        .key = key,
        .code = code,
        .text = text,
        .modifiers = parseModifiers(params),
        .location = location,
        .repeat = json_rpc.getBoolParam(params, "autoRepeat") orelse false,
    } };
}

fn isSingleCharacter(text: []const u8) bool {
    if (text.len == 0) return false;
    const len = std.unicode.utf8ByteSequenceLength(text[0]) catch return false;
    return len == text.len;
}

/// Name of the pressed key for logs. Anything that could be typed text becomes "character",
/// because it may be part of a password.
pub fn loggedKeyName(in: KeyInput) []const u8 {
    if (in.text.len > 0 and !std.ascii.isControl(in.text[0])) return "character";
    const named = [_][]const u8{
        "Enter",   "Tab",   "Escape", "Backspace",   "Delete",   "Insert",     "Home",
        "End",     "Shift", "PageUp", "PageDown",    "ArrowUp",  "ArrowDown",  "ArrowLeft",
        "Control", "Alt",   "Meta",   "ContextMenu", "CapsLock", "ArrowRight", "Unidentified",
        "F1",      "F2",    "F3",     "F4",          "F5",       "F6",         "F7",
        "F8",      "F9",    "F10",    "F11",         "F12",
    };
    for (named) |name| {
        if (std.mem.eql(u8, in.key, name)) return name;
    }
    return "character";
}

const letter_codes: [26][4]u8 = blk: {
    var out: [26][4]u8 = undefined;
    for (&out, 0..) |*c, i| c.* = .{ 'K', 'e', 'y', 'A' + @as(u8, @intCast(i)) };
    break :blk out;
};
const digit_codes: [10][6]u8 = blk: {
    var out: [10][6]u8 = undefined;
    for (&out, 0..) |*c, i| c.* = .{ 'D', 'i', 'g', 'i', 't', '0' + @as(u8, @intCast(i)) };
    break :blk out;
};

/// Physical key `code` for a key value on a US layout; empty when there is no such key.
pub fn codeForKey(key: []const u8) []const u8 {
    for ([_][]const u8{ "Tab", "Enter", "Escape", "Backspace", "Delete" }) |name| {
        if (std.mem.eql(u8, key, name)) return name;
    }
    if (key.len != 1) return "";
    const c = key[0];
    if (std.ascii.isAlphabetic(c)) return &letter_codes[std.ascii.toUpper(c) - 'A'];
    if (std.ascii.isDigit(c)) return &digit_codes[c - '0'];
    return switch (c) {
        ' ' => "Space",
        ')' => &digit_codes[0],
        '!' => &digit_codes[1],
        '@' => &digit_codes[2],
        '#' => &digit_codes[3],
        '$' => &digit_codes[4],
        '%' => &digit_codes[5],
        '^' => &digit_codes[6],
        '&' => &digit_codes[7],
        '*' => &digit_codes[8],
        '(' => &digit_codes[9],
        '-', '_' => "Minus",
        '=', '+' => "Equal",
        '[', '{' => "BracketLeft",
        ']', '}' => "BracketRight",
        '\\', '|' => "Backslash",
        ';', ':' => "Semicolon",
        '\'', '"' => "Quote",
        '`', '~' => "Backquote",
        ',', '<' => "Comma",
        '.', '>' => "Period",
        '/', '?' => "Slash",
        else => "",
    };
}

fn needsShift(key: []const u8) bool {
    if (key.len != 1) return false;
    return std.ascii.isUpper(key[0]) or std.mem.indexOfScalar(u8, "~!@#$%^&*()_+{}|:\"<>?", key[0]) != null;
}

/// Builds the keydown for one named key ("Enter", "Tab", "Space", "Backspace", "Delete"), one
/// printable character, or the select-all chord "Control+A" or "Meta+A".
pub fn keyDownFor(key: []const u8) ?KeyInput {
    if (std.mem.eql(u8, key, "Backspace")) return .{ .kind = .key_down, .key = "Backspace", .code = "Backspace" };
    if (std.mem.eql(u8, key, "Delete")) return .{ .kind = .key_down, .key = "Delete", .code = "Delete" };
    if (std.ascii.eqlIgnoreCase(key, "Control+A")) return .{ .kind = .key_down, .key = "a", .code = "KeyA", .modifiers = .{ .ctrl = true } };
    if (std.ascii.eqlIgnoreCase(key, "Meta+A")) return .{ .kind = .key_down, .key = "a", .code = "KeyA", .modifiers = .{ .meta = true } };
    if (std.mem.eql(u8, key, "Tab")) return .{ .kind = .key_down, .key = "Tab", .code = "Tab" };
    if (std.mem.eql(u8, key, "Escape")) return .{ .kind = .key_down, .key = "Escape", .code = "Escape" };
    if (std.mem.eql(u8, key, "Enter")) return .{ .kind = .key_down, .key = "Enter", .code = "Enter", .text = "\r" };
    if (std.mem.eql(u8, key, "Space")) return .{ .kind = .key_down, .key = " ", .code = "Space", .text = " " };
    if (key.len == 0) return null;
    const len = std.unicode.utf8ByteSequenceLength(key[0]) catch return null;
    if (len != key.len or !std.unicode.utf8ValidateSlice(key)) return null;
    if (key.len == 1 and std.ascii.isControl(key[0])) return null;
    return .{
        .kind = .key_down,
        .key = key,
        .code = codeForKey(key),
        .text = key,
        .modifiers = .{ .shift = needsShift(key) },
    };
}

// ---------------------------------------------------------------------------
// Element queries
// ---------------------------------------------------------------------------

fn isTag(doc: *const Dom, id: NodeId, tag: []const u8) bool {
    const n = doc.get(id) orelse return false;
    return n.kind == .element and std.ascii.eqlIgnoreCase(n.tag, tag);
}

fn inputType(doc: *const Dom, id: NodeId) []const u8 {
    return std.mem.trim(u8, doc.getAttribute(id, "type") orelse "text", " \t\r\n");
}

fn inputTypeIs(doc: *const Dom, id: NodeId, comptime names: []const []const u8) bool {
    if (!isTag(doc, id, "input")) return false;
    const t = inputType(doc, id);
    inline for (names) |name| {
        if (std.ascii.eqlIgnoreCase(t, name)) return true;
    }
    return false;
}

pub fn isFormControl(doc: *const Dom, id: NodeId) bool {
    return isTag(doc, id, "input") or isTag(doc, id, "button") or
        isTag(doc, id, "select") or isTag(doc, id, "textarea");
}

pub fn isDisabledControl(doc: *const Dom, id: NodeId) bool {
    return isFormControl(doc, id) and doc.isElementDisabled(id);
}

fn isTextInput(doc: *const Dom, id: NodeId) bool {
    return isTag(doc, id, "input") and !inputTypeIs(doc, id, &.{
        "checkbox", "radio", "submit", "button", "reset", "image", "file", "hidden", "range", "color",
    });
}

/// Whether the whole text of `id` can be selected, which read-only fields allow too.
fn isTextField(doc: *const Dom, id: NodeId) bool {
    return isTag(doc, id, "textarea") or isTextInput(doc, id);
}

/// True when text typed at `id` changes its value.
pub fn isTextEditable(doc: *const Dom, id: NodeId) bool {
    if (!isTextField(doc, id)) return false;
    return !doc.isElementDisabled(id) and !doc.hasAttribute(id, "readonly");
}

/// The `maxlength` or `minlength` of a field in UTF-16 units, when it has one that applies.
pub fn lengthLimit(doc: *const Dom, id: NodeId, attribute: []const u8) ?usize {
    if (inputTypeIs(doc, id, &.{ "number", "date", "month", "week", "time", "datetime-local" })) return null;
    var digits = std.mem.trimStart(u8, doc.getAttribute(id, attribute) orelse return null, " \t\r\n\x0c");
    if (std.mem.startsWith(u8, digits, "+")) digits = digits[1..];
    var len: usize = 0;
    while (len < digits.len and std.ascii.isDigit(digits[len])) len += 1;
    return std.fmt.parseInt(usize, digits[0..len], 10) catch null;
}

fn isSubmitButton(doc: *const Dom, id: NodeId) bool {
    if (isTag(doc, id, "button")) {
        const t = doc.getAttribute(id, "type") orelse "submit";
        return !std.ascii.eqlIgnoreCase(t, "button") and !std.ascii.eqlIgnoreCase(t, "reset");
    }
    return inputTypeIs(doc, id, &.{ "submit", "image" });
}

fn isResetButton(doc: *const Dom, id: NodeId) bool {
    if (isTag(doc, id, "button")) return std.ascii.eqlIgnoreCase(doc.getAttribute(id, "type") orelse "", "reset");
    return inputTypeIs(doc, id, &.{"reset"});
}

const Activation = struct {
    kind: enum { none, submit, reset, toggle, link, label } = .none,
    node: NodeId = none,
};

/// The default action of a click at `target`: that of the nearest activatable element around it.
fn findActivation(doc: *const Dom, target: NodeId) Activation {
    var cur = target;
    var steps: usize = 0;
    while (cur != none and steps <= doc.limits.max_depth) : (steps += 1) {
        const n = doc.get(cur) orelse return .{};
        if (isFormControl(doc, cur)) {
            if (isDisabledControl(doc, cur)) return .{};
            if (isSubmitButton(doc, cur)) return .{ .kind = .submit, .node = cur };
            if (isResetButton(doc, cur)) return .{ .kind = .reset, .node = cur };
            if (inputTypeIs(doc, cur, &.{ "checkbox", "radio" })) return .{ .kind = .toggle, .node = cur };
            return .{};
        }
        if (isLink(doc, cur)) return .{ .kind = .link, .node = cur };
        if (isTag(doc, cur, "label")) return .{ .kind = .label, .node = cur };
        cur = n.parent;
    }
    return .{};
}

fn activatesOnSpace(doc: *const Dom, id: NodeId) bool {
    return isTag(doc, id, "button") or
        inputTypeIs(doc, id, &.{ "checkbox", "radio", "submit", "button", "reset", "image" });
}

fn activatesOnEnter(doc: *const Dom, id: NodeId) bool {
    return isTag(doc, id, "button") or
        inputTypeIs(doc, id, &.{ "submit", "button", "reset", "image" });
}

fn isLink(doc: *const Dom, id: NodeId) bool {
    return isTag(doc, id, "a") and doc.hasAttribute(id, "href");
}

fn hasDisabledControlAncestor(doc: *const Dom, id: NodeId) bool {
    var cur = id;
    var steps: usize = 0;
    while (cur != none and steps <= doc.limits.max_depth) : (steps += 1) {
        const n = doc.get(cur) orelse return false;
        if (isDisabledControl(doc, cur)) return true;
        cur = n.parent;
    }
    return false;
}

fn nearestFocusable(host: anytype, id: NodeId) !?NodeId {
    const doc = host.inputDom();
    var cur = id;
    var steps: usize = 0;
    while (cur != none and steps <= doc.limits.max_depth) : (steps += 1) {
        const n = doc.get(cur) orelse return null;
        if (doc.isFocusable(cur) and try host.inputIsVisible(cur)) return cur;
        cur = n.parent;
    }
    return null;
}

fn commonAncestor(doc: *const Dom, a: NodeId, b: NodeId) ?NodeId {
    var cur = a;
    var steps: usize = 0;
    while (cur != none and steps <= doc.limits.max_depth) : (steps += 1) {
        const n = doc.get(cur) orelse return null;
        if (cur == b or doc.isAncestor(cur, b)) return if (n.kind == .element) cur else null;
        cur = n.parent;
    }
    return null;
}

fn fallbackTarget(doc: *const Dom) NodeId {
    return if (doc.body_id != none and doc.isConnected(doc.body_id)) doc.body_id else doc.root;
}

fn keyTarget(doc: *const Dom) NodeId {
    return doc.activeElement() orelse fallbackTarget(doc);
}

fn findSubmitButton(doc: *const Dom, cur: NodeId, depth: usize) ?NodeId {
    if (depth > doc.limits.max_depth) return null;
    const n = doc.get(cur) orelse return null;
    if (isSubmitButton(doc, cur)) return cur;
    var child = n.first_child;
    while (child != none) : (child = doc.nodes.items[child].next_sibling) {
        if (findSubmitButton(doc, child, depth + 1)) |found| return found;
    }
    return null;
}

fn countTextFields(doc: *const Dom, cur: NodeId, depth: usize) usize {
    if (depth > doc.limits.max_depth) return 0;
    const n = doc.get(cur) orelse return 0;
    var total: usize = @intFromBool(isTextInput(doc, cur));
    var child = n.first_child;
    while (child != none) : (child = doc.nodes.items[child].next_sibling) {
        total += countTextFields(doc, child, depth + 1);
    }
    return total;
}

// ---------------------------------------------------------------------------
// Text
// ---------------------------------------------------------------------------

/// Length of `text` in UTF-16 units, the way scripts and length limits count it.
pub fn utf16Length(text: []const u8) usize {
    var units: usize = 0;
    for (text) |c| units += if (c >= 0xf0) 2 else @intFromBool(c & 0xc0 != 0x80);
    return units;
}

/// The longest start of `text` within `limit` UTF-16 units that splits no character.
fn withinUnits(text: []const u8, limit: usize) []const u8 {
    var units: usize = 0;
    for (text, 0..) |c, i| {
        units += if (c >= 0xf0) 2 else @intFromBool(c & 0xc0 != 0x80);
        if (units > limit) return text[0..i];
    }
    return text;
}

const CodePoint = struct { start: usize, value: u21 };

/// The code point that ends at `end`, or 0 at the start of the text.
fn codePointBefore(text: []const u8, end: usize) CodePoint {
    if (end == 0) return .{ .start = 0, .value = 0 };
    var start = end - 1;
    while (start > 0 and end - start < 4 and text[start] & 0xc0 == 0x80) start -= 1;
    const len = std.unicode.utf8ByteSequenceLength(text[start]) catch 0;
    // A stray continuation byte stands alone; a cut sequence goes as one.
    if (len != end - start) return .{ .start = if (len < end - start) end - 1 else start, .value = std.unicode.replacement_character };
    return .{ .start = start, .value = std.unicode.utf8Decode(text[start..end]) catch std.unicode.replacement_character };
}

fn isVariationSelector(cp: u21) bool {
    return cp == 0xfe0e or cp == 0xfe0f;
}

fn isRegionalIndicator(cp: u21) bool {
    return cp >= 0x1f1e6 and cp <= 0x1f1ff;
}

/// Code points that emoji are made of, by block rather than by exact property.
fn isEmoji(cp: u21) bool {
    return switch (cp) {
        0xa9, 0xae, 0x203c, 0x2049, 0x2122, 0x2139, 0x2190...0x2bff, 0x3030, 0x303d, 0x3297, 0x3299, 0x1f000...0x1faff => true,
        else => false,
    };
}

/// Where the tag characters that end at `end` start, when a cancel tag completes them.
fn tagSequenceStart(text: []const u8, end: usize) ?usize {
    const cancel = codePointBefore(text, end);
    if (cancel.value != 0xe007f) return null;
    var start = cancel.start;
    while (true) {
        const tag = codePointBefore(text, start);
        if (tag.value < 0xe0020 or tag.value > 0xe007e) break;
        start = tag.start;
    }
    return if (start < cancel.start) start else null;
}

/// The code point before `end` without the variation selector and skin tone that follow it.
fn styledCodePointBefore(text: []const u8, end: usize) CodePoint {
    var cur = codePointBefore(text, end);
    if (isVariationSelector(cur.value)) cur = codePointBefore(text, cur.start);
    if (cur.value >= 0x1f3fb and cur.value <= 0x1f3ff) {
        var base = codePointBefore(text, cur.start);
        if (isVariationSelector(base.value)) base = codePointBefore(text, base.start);
        if (isEmoji(base.value)) return base;
    }
    return cur;
}

/// Where the text ends after one Backspace. As in Chrome, that removes one code point, but a
/// whole emoji, flag or keycap.
pub fn backspaceEnd(text: []const u8) usize {
    const last = codePointBefore(text, text.len);
    if (last.value == '\n') {
        const before = codePointBefore(text, last.start);
        return if (before.value == '\r') before.start else last.start;
    }
    if (last.value == 0x20e3) {
        const base = styledCodePointBefore(text, last.start);
        return switch (base.value) {
            '0'...'9', '#', '*' => base.start,
            else => last.start,
        };
    }
    if (isRegionalIndicator(last.value)) {
        // Flags are pairs, counted from the first indicator of the run.
        var count: usize = 1;
        var cur = codePointBefore(text, last.start);
        while (isRegionalIndicator(cur.value)) : (cur = codePointBefore(text, cur.start)) count += 1;
        return if (count % 2 == 0) codePointBefore(text, last.start).start else last.start;
    }
    if (tagSequenceStart(text, text.len)) |tags| {
        // The flags of England, Scotland and Wales. As in Chrome, tags go together after any
        // other character too, which then stays.
        const base = styledCodePointBefore(text, tags);
        return if (isEmoji(base.value)) base.start else tags;
    }
    var cur = styledCodePointBefore(text, text.len);
    while (isEmoji(cur.value)) {
        const joiner = codePointBefore(text, cur.start);
        if (joiner.value != 0x200d) break;
        const joined = styledCodePointBefore(text, joiner.start);
        if (!isEmoji(joined.value)) break;
        cur = joined;
    }
    return cur.start;
}

// ---------------------------------------------------------------------------
// Dispatch
// ---------------------------------------------------------------------------

/// Dispatches one event. Returns `error.InputDocumentReplaced` when a listener replaced the
/// document, because the remaining events of the gesture then have no valid target. The public
/// dispatch functions turn that error into `Outcome.navigated`.
fn fire(host: anytype, target: NodeId, event: *Event) anyerror!bool {
    const epoch = host.inputEpoch();
    const not_prevented = try host.inputDispatcher().dispatch(host.inputDom(), target, event);
    try host.inputSettle();
    if (host.inputEpoch() != epoch) return error.InputDocumentReplaced;
    return not_prevented;
}

fn firePointer(
    host: anytype,
    target: NodeId,
    type_name: []const u8,
    data: dom_rt.PointerData,
    origin: Origin,
) anyerror!bool {
    var ev = Event{
        .type_name = type_name,
        .composed = true,
        .payload = .{ .pointer = data },
        .is_trusted = true,
        .origin = origin,
    };
    return fire(host, target, &ev);
}

/// Fires a non-cancelable `input` or `change` event without extra data at `target`.
fn fireValueEvent(host: anytype, target: NodeId, type_name: []const u8, origin: Origin) anyerror!void {
    if (!host.inputDom().isConnected(target)) return;
    var ev = Event{
        .type_name = type_name,
        .cancelable = false,
        .composed = std.mem.eql(u8, type_name, "input"),
        .is_trusted = true,
        .origin = origin,
    };
    _ = try fire(host, target, &ev);
}

/// Moves focus to `target`, or clears it when `target` is null, firing the focus events. An element
/// without a visible box cannot take the focus, also when a listener hides it on the way.
pub fn moveFocus(host: anytype, target: ?NodeId) anyerror!bool {
    const doc = host.inputDom();
    const epoch = host.inputEpoch();
    const Host = @TypeOf(host);
    const visibility = Dom.Visibility{
        .ctx = &host,
        .ask = struct {
            fn ask(ctx: *const anyopaque, id: NodeId) anyerror!bool {
                return @as(*const Host, @ptrCast(@alignCast(ctx))).inputIsVisible(id);
            }
        }.ask,
    };
    const moved = if (target) |id|
        try doc.focusVisibleWithEvents(id, host.inputDispatcher(), visibility)
    else
        try doc.blurWithEvents(host.inputDispatcher());
    try host.inputSettle();
    if (host.inputEpoch() != epoch) return error.InputDocumentReplaced;
    return moved;
}

fn finish(host: anytype, epoch: u64, out: *Outcome, result: anyerror!void) anyerror!void {
    result catch |err| switch (err) {
        error.InputDocumentReplaced => {},
        else => return err,
    };
    if (host.inputEpoch() != epoch) out.navigated = true;
}

pub fn dispatchMouse(host: anytype, states: *InputStates, in: MouseInput, origin: Origin) anyerror!Outcome {
    var out = Outcome{};
    const epoch = host.inputEpoch();
    try finish(host, epoch, &out, runMouse(host, states, in, origin, &out));
    return out;
}

fn runMouse(host: anytype, states: *InputStates, in: MouseInput, origin: Origin, out: *Outcome) anyerror!void {
    const state = states.of(origin);
    if (in.kind == .pressed and origin == .human) host.inputHumanGesture();

    const hit = try host.inputHitTest(@floatCast(in.x), @floatCast(in.y));
    const doc = host.inputDom();
    const target = hit orelse fallbackTarget(doc);
    if (target == none or doc.get(target) == null) return;
    out.hit = hit != null;
    out.target = target;

    const scroll = host.inputScrollOffset();
    var data = dom_rt.PointerData{
        .client_x = in.x,
        .client_y = in.y,
        .page_x = in.x + scroll[0],
        .page_y = in.y + scroll[1],
        .modifiers = in.modifiers,
    };

    switch (in.kind) {
        .moved => {
            if (in.buttons) |b| state.buttons = b;
            data.button = -1;
            data.buttons = state.buttons;
            _ = try firePointer(host, target, "pointermove", data, origin);
            if (state.suppress_compat_mouse) return;
            // A disabled control gets mousemove, unlike mousedown, mouseup and click.
            data.button = 0;
            out.default_prevented = !try firePointer(host, target, "mousemove", data, origin);
        },
        .wheel => {
            data.buttons = in.buttons orelse state.buttons;
            data.delta_x = in.delta_x;
            data.delta_y = in.delta_y;
            if (try firePointer(host, target, "wheel", data, origin)) {
                try host.inputScroll(in.delta_x, in.delta_y);
            } else {
                out.default_prevented = true;
            }
        },
        .pressed => {
            const first_button = state.buttons & ~in.button.mask() == 0;
            state.buttons = in.buttons orelse (state.buttons | in.button.mask());
            state.presses.set(in.button, .{ .target = target, .epoch = host.inputEpoch() });
            data.button = in.button.domButton();
            data.buttons = state.buttons;
            data.click_count = in.click_count;

            // One pointer goes down once: further buttons only change its state.
            if (first_button) {
                state.suppress_compat_mouse = !try firePointer(host, target, "pointerdown", data, origin);
            } else {
                _ = try firePointer(host, target, "pointermove", data, origin);
            }
            if (state.suppress_compat_mouse) return;
            // A disabled control gets no mousedown, but pressing it still takes focus elsewhere.
            if (!hasDisabledControlAncestor(doc, target) and !try firePointer(host, target, "mousedown", data, origin)) {
                out.default_prevented = true;
                return;
            }
            const focusable = try nearestFocusable(host, target);
            _ = try moveFocus(host, focusable);
            // A press in the field puts the caret there.
            if (focusable == states.selection.field) deselect(doc, states);
            if (focusable == null) doc.focus_start = target;
        },
        .released => {
            state.buttons = in.buttons orelse (state.buttons & ~in.button.mask());
            const last_button = state.buttons == 0;
            const press = state.presses.get(in.button);
            state.presses.set(in.button, .{});
            const suppress = state.suppress_compat_mouse;
            if (last_button) state.suppress_compat_mouse = false;
            data.button = in.button.domButton();
            data.buttons = state.buttons;
            data.click_count = in.click_count;

            _ = try firePointer(host, target, if (last_button) "pointerup" else "pointermove", data, origin);
            if (!suppress and !hasDisabledControlAncestor(doc, target)) {
                _ = try firePointer(host, target, "mouseup", data, origin);
            }
            if (press.target == none or press.epoch != host.inputEpoch() or in.click_count == 0) return;
            // An element that left the document since the press gets no click.
            if (!doc.isConnected(press.target) or !doc.isConnected(target)) return;
            const click_target = commonAncestor(doc, press.target, target) orelse return;
            if (hasDisabledControlAncestor(doc, click_target)) return;
            if (in.button != .left) {
                _ = try firePointer(host, click_target, "auxclick", data, origin);
                return;
            }
            try clickNode(host, click_target, data, origin, out);
            if (in.click_count == 2 and doc.isConnected(click_target)) {
                _ = try firePointer(host, click_target, "dblclick", data, origin);
            }
        },
    }
}

fn clickNode(
    host: anytype,
    target: NodeId,
    data: dom_rt.PointerData,
    origin: Origin,
    out: *Outcome,
) anyerror!void {
    const doc = host.inputDom();
    const action = findActivation(doc, target);
    // Checkboxes and radio buttons already show their new state to click listeners.
    const toggle: ?dom_rt.forms.Toggle = if (action.kind == .toggle) dom_rt.forms.Toggle.apply(doc, action.node) else null;
    if (toggle != null) try host.inputMutated();

    out.clicked = true;
    if (!try firePointer(host, target, "click", data, origin)) {
        out.default_prevented = true;
        if (toggle) |t| {
            t.revert(doc);
            try host.inputMutated();
        }
        return;
    }
    if (toggle) |t| {
        if (dom_rt.forms.isChecked(doc, t.node) == t.was_checked) return;
        try fireValueEvent(host, t.node, "input", origin);
        try fireValueEvent(host, t.node, "change", origin);
        return;
    }
    try activate(host, action, data, origin, out);
}

/// Runs the default action of a click after its listeners, which may have removed or disabled
/// the element.
fn activate(
    host: anytype,
    action: Activation,
    data: dom_rt.PointerData,
    origin: Origin,
    out: *Outcome,
) anyerror!void {
    const doc = host.inputDom();
    const epoch = host.inputEpoch();
    if (action.kind == .none or !doc.isConnected(action.node) or isDisabledControl(doc, action.node)) return;
    switch (action.kind) {
        .none, .toggle => {},
        .submit => {
            const form = dom_rt.forms.findAncestorForm(doc, action.node) orelse return;
            out.submitted = try host.inputSubmit(form, action.node);
        },
        .reset => {
            const form = dom_rt.forms.findAncestorForm(doc, action.node) orelse return;
            var ev = Event{ .type_name = "reset", .is_trusted = true, .origin = origin };
            if (!try fire(host, form, &ev)) return;
            dom_rt.forms.resetForm(doc, form);
            try host.inputMutated();
        },
        .link => {
            const href = doc.getAttribute(action.node, "href") orelse return;
            out.navigated = try host.inputFollowLink(href);
        },
        .label => {
            const control = dom_rt.forms.labeledControl(doc, action.node) orelse return;
            if (isDisabledControl(doc, control)) return;
            _ = try moveFocus(host, control);
            if (!doc.isConnected(control) or isDisabledControl(doc, control)) return;
            // The control's own click bubbles through the label but finds the control first.
            var forwarded = data;
            forwarded.pointer_id = -1;
            forwarded.pointer_type = "";
            forwarded.click_count = 0;
            try clickNode(host, control, forwarded, origin, out);
        },
    }
    if (host.inputEpoch() != epoch) return error.InputDocumentReplaced;
}

pub fn dispatchKey(host: anytype, states: *InputStates, in: KeyInput, origin: Origin) anyerror!Outcome {
    var out = Outcome{};
    const epoch = host.inputEpoch();
    try finish(host, epoch, &out, runKey(host, states, in, origin, &out));
    return out;
}

fn fireKey(host: anytype, type_name: []const u8, in: KeyInput, origin: Origin) anyerror!bool {
    const target = keyTarget(host.inputDom());
    if (target == none) return true;
    var ev = Event{
        .type_name = type_name,
        .composed = true,
        .payload = .{ .key = .{
            .key = in.key,
            .code = in.code,
            .location = in.location,
            .repeat = in.repeat,
            .modifiers = in.modifiers,
        } },
        .is_trusted = true,
        .origin = origin,
    };
    return fire(host, target, &ev);
}

fn isEnter(in: KeyInput) bool {
    return std.mem.eql(u8, in.key, "Enter") or std.mem.eql(u8, in.text, "\r") or std.mem.eql(u8, in.text, "\n");
}

fn isSpace(in: KeyInput) bool {
    return std.mem.eql(u8, in.key, " ");
}

/// Ctrl/Meta chords are shortcuts; Ctrl+Alt is AltGr and still produces text.
fn isShortcut(in: KeyInput) bool {
    return in.modifiers.meta or (in.modifiers.ctrl and !in.modifiers.alt);
}

/// Control characters other than a line break are never typed.
fn makesCharacter(in: KeyInput) bool {
    return in.text.len > 0 and (isEnter(in) or !std.ascii.isControl(in.text[0]));
}

/// Ctrl+A, or Meta+A as on macOS. A layout without Latin letters has it on the same physical key.
fn isSelectAll(in: KeyInput) bool {
    if (in.modifiers.ctrl == in.modifiers.meta or in.modifiers.alt or in.modifiers.shift) return false;
    return std.ascii.eqlIgnoreCase(in.key, "a") or
        (std.mem.eql(u8, in.code, "KeyA") and in.key.len > 0 and !std.ascii.isAscii(in.key[0]));
}

const DeleteKey = enum {
    backward,
    forward,

    /// Chords that delete a word or cut are not supported.
    fn of(in: KeyInput) ?DeleteKey {
        if (in.modifiers.ctrl or in.modifiers.alt or in.modifiers.meta) return null;
        if (std.mem.eql(u8, in.key, "Backspace")) return .backward;
        return if (std.mem.eql(u8, in.key, "Delete") and !in.modifiers.shift) .forward else null;
    }

    fn inputType(self: DeleteKey) []const u8 {
        return switch (self) {
            .backward => "deleteContentBackward",
            .forward => "deleteContentForward",
        };
    }
};

fn runKey(host: anytype, states: *InputStates, in: KeyInput, origin: Origin, out: *Outcome) anyerror!void {
    const state = states.of(origin);
    const doc = host.inputDom();
    out.target = keyTarget(doc);
    switch (in.kind) {
        .key_down, .raw_key_down => {
            if (origin == .human and !std.mem.eql(u8, in.key, "Escape")) host.inputHumanGesture();
            // Other keys pressed while Space is held do not disarm the control.
            if (isSpace(in)) state.space_target = none;
            state.suppress_char = false;
            if (!try fireKey(host, "keydown", in, origin)) {
                state.suppress_char = true;
                out.default_prevented = true;
                return;
            }
            if (lostTarget(doc, in)) return;
            if (std.mem.eql(u8, in.key, "Tab")) {
                if (!in.modifiers.ctrl and !in.modifiers.alt and !in.modifiers.meta) {
                    try moveSequentialFocus(host, states, in.modifiers.shift, origin);
                }
                return;
            }
            if (isEnter(in) and isLink(doc, out.target) and doc.activeElement() == out.target) {
                // Unlike a button, a link acts on the keydown itself, which then makes no character.
                state.suppress_char = true;
                return clickNode(host, out.target, keyboardClickData(in), origin, out);
            }
            if (isSelectAll(in)) {
                if (doc.activeElement()) |active| try selectAll(host, states, active, origin);
                return;
            }
            if (DeleteKey.of(in)) |key| {
                if (doc.activeElement()) |active| try deleteText(host, states, active, key, origin, out);
                return;
            }
            if (isSpace(in)) {
                if (doc.activeElement()) |active| {
                    // Space arms the control on keydown and activates it on keyup.
                    if (activatesOnSpace(doc, active)) state.space_target = active;
                }
            }
            if (in.kind == .raw_key_down) return;
            if (makesCharacter(in) and !isShortcut(in) and !try fireKey(host, "keypress", in, origin)) {
                out.default_prevented = true;
                return;
            }
            if (lostTarget(doc, in)) return;
            try applyKeyText(host, states, in, origin, out);
        },
        .char => {
            if (in.text.len > 0 and !makesCharacter(in)) return;
            if (state.suppress_char) {
                state.suppress_char = false;
                out.default_prevented = true;
                return;
            }
            if (!try fireKey(host, "keypress", in, origin)) {
                out.default_prevented = true;
                return;
            }
            try applyKeyText(host, states, in, origin, out);
        },
        .key_up => {
            const armed = state.space_target;
            if (isSpace(in)) state.space_target = none;
            state.suppress_char = false;
            if (!try fireKey(host, "keyup", in, origin)) {
                out.default_prevented = true;
                return;
            }
            if (isSpace(in) and armed != none and doc.activeElement() == armed) {
                try clickNode(host, armed, keyboardClickData(in), origin, out);
            }
        },
    }
}

fn lostTarget(doc: *const Dom, in: KeyInput) bool {
    return in.only_target != none and doc.activeElement() != in.only_target;
}

fn keyboardClickData(in: KeyInput) dom_rt.PointerData {
    return .{ .pointer_id = -1, .pointer_type = "", .modifiers = in.modifiers };
}

fn applyKeyText(host: anytype, states: *InputStates, in: KeyInput, origin: Origin, out: *Outcome) anyerror!void {
    const doc = host.inputDom();
    const active = doc.activeElement() orelse return;
    if (isEnter(in)) {
        if (isTag(doc, active, "textarea")) {
            defer out.line_break_rejected = !out.text_inserted;
            return insertInto(host, states, active, "\n", "insertLineBreak", origin, out);
        }
        if (activatesOnEnter(doc, active)) return clickNode(host, active, keyboardClickData(in), origin, out);
        if (isTag(doc, active, "input")) {
            // The line break is announced although a single-line field never inserts it.
            if (isTextEditable(doc, active) and !try fireBeforeInput(host, active, null, "insertLineBreak", origin)) {
                out.default_prevented = true;
                return;
            }
            // Enter finishes editing just as leaving the field does.
            const epoch = host.inputEpoch();
            try doc.commitTextEdit(active, host.inputDispatcher(), origin);
            try host.inputSettle();
            if (host.inputEpoch() != epoch) return error.InputDocumentReplaced;
            if (doc.isConnected(active)) try implicitSubmit(host, active, in, origin, out);
        }
        return;
    }
    if (!makesCharacter(in) or isShortcut(in)) return;
    try insertInto(host, states, active, in.text, "insertText", origin, out);
}

fn implicitSubmit(host: anytype, field: NodeId, in: KeyInput, origin: Origin, out: *Outcome) anyerror!void {
    const doc = host.inputDom();
    const form = dom_rt.forms.findAncestorForm(doc, field) orelse return;
    if (findSubmitButton(doc, form, 0)) |button| {
        if (isDisabledControl(doc, button)) return;
        return clickNode(host, button, keyboardClickData(in), origin, out);
    }
    if (countTextFields(doc, form, 0) > 1) return;
    const epoch = host.inputEpoch();
    out.submitted = try host.inputSubmit(form, null);
    if (host.inputEpoch() != epoch) return error.InputDocumentReplaced;
}

fn moveSequentialFocus(host: anytype, states: *InputStates, backwards: bool, input_origin: Origin) anyerror!void {
    const doc = host.inputDom();
    const order = try doc.focusableOrder(doc.allocator);
    defer doc.allocator.free(order);
    if (order.len == 0) return;

    var start: usize = if (backwards) 0 else order.len - 1;
    const origin = doc.activeElement() orelse doc.focus_start;
    if (std.mem.indexOfScalar(NodeId, order, origin)) |idx| {
        start = idx;
    } else if (doc.isConnected(origin)) {
        // From a place that is not a tab stop itself, the nearest one in the document comes next,
        // whatever its tabindex.
        const around = try doc.tabbableAround(doc.allocator, origin);
        defer doc.allocator.free(around.ids);
        var left = if (backwards) around.before else around.ids.len - around.before;
        while (left > 0) : (left -= 1) {
            const candidate = around.ids[if (backwards) left - 1 else around.ids.len - left];
            if (!try host.inputIsRendered(candidate)) continue;
            return tabTo(host, states, candidate, input_origin);
        }
    }
    var step: usize = 1;
    while (step <= order.len) : (step += 1) {
        const idx = if (backwards) (start + order.len - step) % order.len else (start + step) % order.len;
        if (!try host.inputIsRendered(order[idx])) continue;
        return tabTo(host, states, order[idx], input_origin);
    }
}

/// Tab selects the text of a single-line field that it reaches.
fn tabTo(host: anytype, states: *InputStates, target: NodeId, origin: Origin) anyerror!void {
    _ = try moveFocus(host, target);
    if (isTextInput(host.inputDom(), target)) try selectAll(host, states, target, origin);
}

fn selectAll(host: anytype, states: *InputStates, field: NodeId, origin: Origin) anyerror!void {
    const doc = host.inputDom();
    if (doc.activeElement() != field or !isTextField(doc, field)) return;
    const value = try dom_rt.forms.getValue(doc, doc.allocator, field);
    defer doc.allocator.free(value);
    if (value.len == 0 or states.selection.covers(host, field, value)) return;
    states.selection = .of(host, field, value);
    // The next key now does something else, so an agent has to look at the page again.
    doc.markDirty();
    try fireValueEvent(host, field, "select", origin);
}

fn deselect(doc: *Dom, states: *InputStates) void {
    if (states.selection.field == none) return;
    states.selection = .{};
    doc.markDirty();
}

/// Inserts text at the focused editable element without key events (CDP `Input.insertText`).
pub fn insertText(host: anytype, states: *InputStates, text: []const u8, origin: Origin) anyerror!Outcome {
    var out = Outcome{};
    const epoch = host.inputEpoch();
    const active = host.inputDom().activeElement() orelse return out;
    out.target = active;
    try finish(host, epoch, &out, insertInto(host, states, active, text, "insertText", origin, &out));
    return out;
}

fn fireBeforeInput(host: anytype, target: NodeId, data: ?[]const u8, input_type: []const u8, origin: Origin) anyerror!bool {
    var ev = Event{
        .type_name = "beforeinput",
        .composed = true,
        .payload = .{ .text_input = .{ .data = data, .input_type = input_type } },
        .is_trusted = true,
        .origin = origin,
    };
    return fire(host, target, &ev);
}

fn insertInto(
    host: anytype,
    states: *InputStates,
    target: NodeId,
    raw: []const u8,
    input_type: []const u8,
    origin: Origin,
    out: *Outcome,
) anyerror!void {
    const doc = host.inputDom();
    const line_break = std.mem.eql(u8, input_type, "insertLineBreak");
    // As in Chrome, text for a read-only field is announced as well, and then changes nothing.
    if (!isTextField(doc, target) or (line_break and !isTextEditable(doc, target))) return;

    var filtered: std.ArrayList(u8) = .empty;
    defer filtered.deinit(doc.allocator);
    const multiline = isTag(doc, target, "textarea");
    for (raw, 0..) |c, i| {
        if (c == '\r' or c == '\n') {
            // Single-line fields never hold line breaks.
            if (!multiline or (c == '\n' and i > 0 and raw[i - 1] == '\r')) continue;
            try filtered.append(doc.allocator, '\n');
        } else try filtered.append(doc.allocator, c);
    }
    const text = filtered.items;
    if (text.len == 0) return;

    if (!try fireBeforeInput(host, target, if (line_break) null else text, input_type, origin)) {
        out.default_prevented = true;
        return;
    }
    // A listener may have removed, locked, or left the field.
    if (doc.activeElement() != target or !isTextEditable(doc, target)) return;

    const current = try dom_rt.forms.getValue(doc, doc.allocator, target);
    defer doc.allocator.free(current);
    const kept = if (states.selection.covers(host, target, current)) "" else current;
    const inserted = if (lengthLimit(doc, target, "maxlength")) |limit| withinUnits(text, limit -| utf16Length(kept)) else text;
    if (inserted.len == 0 and kept.len == current.len) return;
    const next = try std.mem.concat(doc.allocator, u8, &.{ kept, inserted });
    defer doc.allocator.free(next);
    out.text_inserted = inserted.len > 0;
    try applyEdit(host, states, target, next, if (line_break) null else inserted, input_type, origin);
}

/// Deletes the selected text, or one character before the caret. Nothing follows the caret.
fn deleteText(
    host: anytype,
    states: *InputStates,
    target: NodeId,
    key: DeleteKey,
    origin: Origin,
    out: *Outcome,
) anyerror!void {
    const doc = host.inputDom();
    if (!isTextEditable(doc, target)) return;
    if (!try fireBeforeInput(host, target, null, key.inputType(), origin)) {
        out.default_prevented = true;
        return;
    }
    if (doc.activeElement() != target or !isTextEditable(doc, target)) return;

    const current = try dom_rt.forms.getValue(doc, doc.allocator, target);
    defer doc.allocator.free(current);
    const end = if (states.selection.covers(host, target, current)) 0 else switch (key) {
        .backward => backspaceEnd(current),
        .forward => current.len,
    };
    if (end == current.len) return;
    try applyEdit(host, states, target, current[0..end], null, key.inputType(), origin);
}

fn applyEdit(
    host: anytype,
    states: *InputStates,
    target: NodeId,
    value: []const u8,
    data: ?[]const u8,
    input_type: []const u8,
    origin: Origin,
) anyerror!void {
    try dom_rt.forms.editValue(host.inputDom(), target, value);
    states.selection = .{};
    try host.inputMutated();
    var ev = Event{
        .type_name = "input",
        .cancelable = false,
        .composed = true,
        .payload = .{ .text_input = .{ .data = data, .input_type = input_type } },
        .is_trusted = true,
        .origin = origin,
    };
    _ = try fire(host, target, &ev);
}

/// Types `text` one key press per character. Line breaks press Enter. Stops as soon as the
/// document is replaced or, with `only_target`, as soon as that element loses focus. The key that
/// caused it is still released.
pub fn typeText(
    host: anytype,
    states: *InputStates,
    text: []const u8,
    origin: Origin,
    only_target: ?NodeId,
) anyerror!Outcome {
    var out = Outcome{ .target = keyTarget(host.inputDom()) };
    const epoch = host.inputEpoch();
    var i: usize = 0;
    while (i < text.len) {
        if (only_target != null and host.inputDom().activeElement() != only_target) return out;
        var len: usize = std.unicode.utf8ByteSequenceLength(text[i]) catch 1;
        if (i + len > text.len) len = 1;
        var unit = text[i .. i + len];
        i += len;
        if (unit[0] == '\r' or unit[0] == '\n') {
            if (unit[0] == '\r' and i < text.len and text[i] == '\n') i += 1;
            unit = "Enter";
        }

        var down = keyDownFor(unit) orelse {
            if (try typePart(host, epoch, &out, try insertText(host, states, unit, origin))) return out;
            continue;
        };
        down.only_target = only_target orelse none;
        const pressed = try dispatchKey(host, states, down, origin);
        // Enter takes effect without inserting text in a single-line field.
        const entered = std.mem.eql(u8, down.key, "Enter") and !pressed.default_prevented and
            (pressed.navigated or !lostTarget(host.inputDom(), down));
        if (entered and !pressed.text_inserted and !pressed.line_break_rejected) out.typed_characters += 1;
        const left = try typePart(host, epoch, &out, pressed);
        const lost = left or lostTarget(host.inputDom(), down);
        down.kind = .key_up;
        down.text = "";
        // The key is released wherever the press led, even on another page.
        const released = try dispatchKey(host, states, down, origin);
        if (try typePart(host, epoch, &out, if (lost) .{} else released) or lost) return out;
    }
    return out;
}

/// Adds one event's outcome and lets any navigation it asked for happen before the next event.
/// Returns true when typing must stop because the document is gone.
fn typePart(host: anytype, epoch: u64, out: *Outcome, part: Outcome) anyerror!bool {
    mergeOutcome(out, part);
    if (part.text_inserted) out.typed_characters += 1;
    try host.inputFollowPending();
    if (host.inputEpoch() != epoch) out.navigated = true;
    return out.navigated;
}

fn mergeOutcome(into: *Outcome, part: Outcome) void {
    into.clicked = into.clicked or part.clicked;
    into.default_prevented = into.default_prevented or part.default_prevented;
    into.text_inserted = into.text_inserted or part.text_inserted;
    into.navigated = into.navigated or part.navigated;
    into.submitted = into.submitted or part.submitted;
}
