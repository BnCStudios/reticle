//! What number and search fields do besides holding text: which characters a number takes, the
//! steps of its keys and arrow buttons, and emptying a search.

const std = @import("std");
const dom_rt = @import("dom_runtime");
const FieldButton = @import("render").FieldButton;
const input_types = @import("input_types.zig");
const input_edit = @import("input_edit.zig");
const input_fire = @import("input_fire.zig");
const input_targets = @import("input_targets.zig");

const Decimal = dom_rt.decimal.Decimal;
const Dom = dom_rt.Dom;
const InputState = input_types.InputState;
const InputType = dom_rt.input_value.Type;
const MouseInput = input_types.MouseInput;
const NodeId = dom_rt.NodeId;
const Origin = dom_rt.EventOrigin;
const Outcome = input_types.Outcome;
const isTextEditable = input_targets.isTextEditable;
const text_edit = dom_rt.text_edit;

/// What `typed` adds between `left` and `right`: Chrome drops characters that cannot be there in a
/// number, one by one.
pub fn acceptedText(allocator: std.mem.Allocator, left: []const u8, typed: []const u8, right: []const u8) std.mem.Allocator.Error![]u8 {
    var around: Around = .{ .before = .of(left), .after = .of(right), .next = if (right.len > 0) right[0] else 0 };
    around.start = left.len == 0;
    around.after_e = left.len > 0 and isE(left[left.len - 1]);
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(allocator);
    var i: usize = 0;
    while (i < typed.len) {
        const len = std.unicode.utf8ByteSequenceLength(typed[i]) catch 1;
        const end = @min(typed.len, i + len);
        const c = asciiOf(typed[i..end]);
        i = end;
        if (!around.takes(c)) continue;
        try out.append(allocator, c);
        around.before.add(c);
        around.start = false;
        around.after_e = isE(c);
    }
    return out.toOwnedSlice(allocator);
}

fn isE(c: u8) bool {
    return c == 'e' or c == 'E';
}

fn isSign(c: u8) bool {
    return c == '+' or c == '-';
}

/// Digits of full width count as digits. Anything else that is no ASCII is 0.
fn asciiOf(character: []const u8) u8 {
    if (character.len == 1) return character[0];
    if (character.len == 3 and character[0] == 0xef and character[1] == 0xbc and character[2] >= 0x90 and character[2] <= 0x99) {
        return '0' + (character[2] - 0x90);
    }
    return 0;
}

const Marks = struct {
    dots: usize = 0,
    es: usize = 0,
    signs: usize = 0,

    fn of(text: []const u8) Marks {
        var self: Marks = .{};
        for (text) |c| self.add(c);
        return self;
    }

    fn add(self: *Marks, c: u8) void {
        if (c == '.') self.dots += 1;
        if (isE(c)) self.es += 1;
        if (isSign(c)) self.signs += 1;
    }
};

const Around = struct {
    before: Marks,
    after: Marks,
    start: bool = false,
    after_e: bool = false,
    /// The character after the caret, or 0.
    next: u8,

    fn takes(self: Around, c: u8) bool {
        switch (c) {
            '0'...'9' => return !isSign(self.next),
            '.' => return self.before.dots + self.after.dots == 0 and self.before.es == 0 and !isSign(self.next),
            'e', 'E' => return self.before.es + self.after.es == 0 and self.after.dots == 0,
            '+', '-' => {
                if (self.before.signs + self.after.signs >= 2) return false;
                if (self.before.es + self.after.es == 0) return true;
                return (self.start or self.after_e) and !isSign(self.next);
            },
            else => return false,
        }
    }
};

/// Moves the number on by a step, as far as there is one. Returns whether it is another one now,
/// of which `input` has told.
pub fn step(host: anytype, field: NodeId, up: bool, origin: Origin, out: *Outcome) anyerror!bool {
    const doc = host.inputDom();
    if (!isTextEditable(doc, field)) return false;
    const before = try dom_rt.forms.getValue(doc, doc.allocator, field);
    defer doc.allocator.free(before);
    const current = Decimal.parse(before);
    // Too large to count.
    if (current == null and before.len > 0) return false;
    const range = dom_rt.input_value.rangeOf(doc, field);
    const next = range.stepped(current, up) orelse return false;
    var buf: [Decimal.max_text]u8 = undefined;
    const text = next.format(&buf);
    // Chrome does not ask the page before it brings a number into the range.
    if (!range.enters(current, up) and !try input_edit.fireBeforeInput(host, field, text, "insertText", origin)) {
        out.default_prevented = true;
        return false;
    }
    if (InputType.of(doc, field) != .number or !isTextEditable(doc, field)) return false;
    if (std.mem.eql(u8, text, before)) return false;
    try setText(host, field, text, origin);
    return true;
}

fn setText(host: anytype, field: NodeId, text: []const u8, origin: Origin) anyerror!void {
    const doc = host.inputDom();
    try text_edit.replaceAll(doc, field, text, origin);
    text_edit.reveal(doc, field);
    try host.inputMutated();
    try input_fire.fireValueEvent(host, field, "input", origin);
}

/// Steps are complete edits of their own, so leaving the field does not tell of them again.
fn finishSteps(host: anytype, field: NodeId, origin: Origin) anyerror!void {
    dom_rt.forms.forgetEdit(host.inputDom(), field);
    try input_fire.fireValueEvent(host, field, "change", origin);
}

pub fn stepWithKey(host: anytype, field: NodeId, up: bool, origin: Origin, out: *Outcome) anyerror!void {
    if (try step(host, field, up, origin, out)) try finishSteps(host, field, origin);
}

/// Empties a search field, as its button and Escape do.
pub fn clearSearch(host: anytype, field: NodeId, origin: Origin) anyerror!void {
    const doc = host.inputDom();
    if (InputType.of(doc, field) != .search or !isTextEditable(doc, field)) return;
    const text = try dom_rt.forms.getText(doc, doc.allocator, field);
    defer doc.allocator.free(text);
    if (text.len == 0) return;
    try setText(host, field, "", origin);
    try input_fire.fireValueEvent(host, field, "search", origin);
}

/// The button of a field under the pointer. Only the shown ones can be pressed.
pub fn buttonAt(host: anytype, target: NodeId, in: MouseInput) anyerror!?FieldButton {
    const doc = host.inputDom();
    const kind = InputType.of(doc, target) orelse return null;
    if (in.button != .left or (kind != .number and kind != .search)) return null;
    const view = try host.inputFieldView(target) orelse return null;
    return view.buttonAt(@floatCast(in.x), @floatCast(in.y));
}

/// Shows the buttons of the field that the pointer is over.
pub fn hover(doc: *Dom, target: NodeId) void {
    const kind = InputType.of(doc, target);
    const field = if (kind == .number or kind == .search) target else dom_rt.none;
    if (doc.hover_field == field) return;
    doc.hover_field = field;
    doc.text_state_generation +%= 1;
}

/// The default action of a press on an arrow button.
pub fn press(host: anytype, state: *InputState, field: NodeId, button: FieldButton, origin: Origin, out: *Outcome) anyerror!void {
    if (button == .clear or InputType.of(host.inputDom(), field) != .number) return;
    if (try step(host, field, button == .up, origin, out)) state.stepped = field;
}

pub fn release(host: anytype, field: NodeId, origin: Origin) anyerror!void {
    if (InputType.of(host.inputDom(), field) == .number) try finishSteps(host, field, origin);
}
