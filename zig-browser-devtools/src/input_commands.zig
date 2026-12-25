//! What editing keys do to the focused text field: moving and extending the selection, deleting,
//! the clipboard, undo and redo. The keys are those of Chrome on Linux.

const std = @import("std");
const dom_rt = @import("dom_runtime");
const input_types = @import("input_types.zig");
const input_targets = @import("input_targets.zig");
const input_edit = @import("input_edit.zig");
const input_number = @import("input_number.zig");
const input_clipboard = @import("input_clipboard.zig");
const text_boundaries = @import("text_boundaries.zig");
const text_units = @import("text_units.zig");

const Position = @import("render").FieldPosition;
const text_edit = dom_rt.text_edit;
const NodeId = dom_rt.NodeId;
const Origin = dom_rt.EventOrigin;
const Selection = text_edit.Selection;
const InputStates = input_types.InputStates;
const KeyInput = input_types.KeyInput;
const Outcome = input_types.Outcome;
const InputType = dom_rt.input_value.Type;
const isTag = input_targets.isTag;
const isTextEditable = input_targets.isTextEditable;
const isTextField = input_targets.isTextField;

const Unit = enum { character, word, line, paragraph, page, line_end, text_end };
const Move = struct { by: Unit, backward: bool, extend: bool };
pub const Deletion = struct { backward: bool, reach: enum { character, word, line } = .character };

pub const Command = union(enum) {
    move: Move,
    delete: Deletion,
    select_all,
    copy,
    cut,
    paste,
    undo,
    redo,

    pub fn of(in: KeyInput) ?Command {
        const m = in.modifiers;
        if (in.key.len > 1) {
            if (named(in)) |command| return command;
            // Another alphabet's letters are longer than one byte too.
            if (std.ascii.isAscii(in.key[0])) return null;
        }
        // Command is what Control is elsewhere on a Mac.
        if (m.alt or m.ctrl == m.meta) return null;
        const letter = letterOf(in);
        if (m.shift) return if (letter == 'z') .redo else null;
        return switch (letter) {
            'a' => .select_all,
            'c' => .copy,
            'x' => .cut,
            'v' => .paste,
            'z' => .undo,
            'y' => .redo,
            else => null,
        };
    }

    fn named(in: KeyInput) ?Command {
        const m = in.modifiers;
        if (m.alt or m.meta) return null;
        const Key = enum { ArrowLeft, ArrowRight, ArrowUp, ArrowDown, Home, End, PageUp, PageDown, Backspace, Delete, Insert };
        const key = std.meta.stringToEnum(Key, in.key) orelse return null;
        const backward = switch (key) {
            .ArrowLeft, .ArrowUp, .Home, .PageUp, .Backspace => true,
            else => false,
        };
        const by: Unit = switch (key) {
            .ArrowLeft, .ArrowRight => if (m.ctrl) .word else .character,
            .ArrowUp, .ArrowDown => if (m.ctrl) .paragraph else .line,
            .Home, .End => if (m.ctrl) .text_end else .line_end,
            .PageUp, .PageDown => if (m.ctrl) return null else .page,
            .Backspace => return .{ .delete = .{ .backward = true, .reach = if (!m.ctrl) .character else if (m.shift) .line else .word } },
            .Delete => {
                if (m.shift) return if (m.ctrl) null else .cut;
                return .{ .delete = .{ .backward = false, .reach = if (m.ctrl) .word else .character } };
            },
            .Insert => {
                if (m.ctrl == m.shift) return null;
                return if (m.ctrl) .copy else .paste;
            },
        };
        return .{ .move = .{ .by = by, .backward = backward, .extend = m.shift } };
    }
};

/// The Latin letter of a chord, in lower case. A layout without them has it on the same physical
/// key.
fn letterOf(in: KeyInput) u8 {
    if (in.key.len == 0) return 0;
    if (std.ascii.isAscii(in.key[0])) return std.ascii.toLower(in.key[0]);
    if (in.code.len != 4 or !std.mem.startsWith(u8, in.code, "Key")) return 0;
    return std.ascii.toLower(in.code[3]);
}

/// Runs a command at the element with the focus. Returns false when it means nothing there.
pub fn run(host: anytype, states: *InputStates, command: Command, origin: Origin, out: *Outcome) anyerror!bool {
    const doc = host.inputDom();
    const clipboard: ?input_clipboard.Action = switch (command) {
        .copy => .copy,
        .cut => .cut,
        .paste => .paste,
        else => null,
    };
    if (clipboard) |action| {
        try input_clipboard.run(host, action, origin, out);
        return true;
    }
    const target = doc.activeElement() orelse return false;
    if (!isTextField(doc, target)) return false;
    switch (command) {
        .move => |m| if (InputType.of(doc, target) == .number and (m.by == .line or m.by == .paragraph)) {
            try input_number.stepWithKey(host, target, m.backward, origin, out);
        } else {
            try move(host, states, target, m, origin);
        },
        .delete => |deletion| try input_edit.deleteText(host, target, deletion, origin, out),
        .select_all => try input_edit.selectAll(host, target, origin),
        .undo, .redo => try undo(host, target, command == .redo, origin, out),
        .copy, .cut, .paste => unreachable,
    }
    return true;
}

pub fn isMasked(doc: *const dom_rt.Dom, field: NodeId) bool {
    return InputType.of(doc, field) == .password;
}

/// The offset next to `from`, a word or a character away.
pub fn neighbour(value: []const u8, from: u32, backward: bool, word: bool, masked: bool) u32 {
    const at = text_units.caretOffset(value, from);
    const to = if (word and masked)
        // The bullets of a password are one word.
        (if (backward) 0 else value.len)
    else if (word)
        (if (backward) text_boundaries.previousWordStart(value, at) else text_boundaries.nextWordEnd(value, at))
    else
        (if (backward) text_boundaries.previousCharacter(value, at) else text_boundaries.nextCharacter(value, at));
    return unitsAt(value, to);
}

pub fn unitsAt(value: []const u8, byte: usize) u32 {
    return std.math.lossyCast(u32, text_units.utf16Length(value[0..byte]));
}

fn move(host: anytype, states: *InputStates, field: NodeId, m: Move, origin: Origin) anyerror!void {
    const doc = host.inputDom();
    const value = try dom_rt.forms.getText(doc, doc.allocator, field);
    defer doc.allocator.free(value);
    const now = text_edit.selectionIn(doc, field, value);
    // A selection that is not extended is left at the end that the key points to.
    const leaves = !m.extend and !now.isEmpty();
    const from: Position = if (leaves)
        .{ .offset = if (m.backward) now.start else now.end }
    else
        .{ .offset = now.focus(), .upstream = now.upstream };
    const end = unitsAt(value, value.len);

    var to = from;
    var column: ?f32 = null;
    switch (m.by) {
        .character => if (!leaves) {
            to = .{ .offset = neighbour(value, from.offset, m.backward, false, false) };
        },
        .word => to = .{ .offset = neighbour(value, now.focus(), m.backward, true, isMasked(doc, field)) },
        .text_end => to = .{ .offset = if (m.backward) 0 else end },
        .line, .paragraph, .page, .line_end => {
            const view = try host.inputFieldView(field);
            if ((m.by == .page or m.by == .paragraph) and !isTag(doc, field, "textarea")) return;
            if (view) |v| {
                if (m.by == .line_end) {
                    to = if (m.backward) v.lineStart(from) else v.lineEnd(from);
                } else {
                    column = states.columnFor(field, now) orelse v.columnOf(from);
                    const down: i64 = switch (m.by) {
                        .page => v.pageLines(),
                        .paragraph => v.linesOutOfParagraph(from, m.backward),
                        else => 1,
                    };
                    const lines = if (m.backward) -down else down;
                    to = v.vertical(from, lines, column.?);
                    if (m.by == .page and !m.extend) text_edit.scrollBy(doc, field, v.heightOf(lines));
                }
            } else to = .{ .offset = if (m.backward) 0 else end };
            to.offset = @min(to.offset, end);
        },
    }

    var next: Selection = if (m.extend) .between(now.anchor(), to.offset) else .caret(to.offset);
    if (next.isEmpty()) next.upstream = to.upstream;
    try input_edit.changeSelection(host, field, value, next, origin);
    if (column) |x| states.goal = .{ .field = field, .selection = next, .column = x };
}

fn undo(host: anytype, field: NodeId, again: bool, origin: Origin, out: *Outcome) anyerror!void {
    const doc = host.inputDom();
    if (!isTextEditable(doc, field)) return;
    if (!(if (again) text_edit.canRedo(doc, field) else text_edit.canUndo(doc, field))) return;
    const input_type = if (again) "historyRedo" else "historyUndo";
    if (!try input_edit.fireBeforeInput(host, field, null, input_type, origin)) {
        out.default_prevented = true;
        return;
    }
    if (doc.activeElement() != field or !isTextEditable(doc, field)) return;
    const value = try dom_rt.forms.getText(doc, doc.allocator, field);
    defer doc.allocator.free(value);
    if (!try text_edit.undo(doc, field, value, again, origin)) return;
    try input_edit.reportEdit(host, field, null, input_type, origin);
}
