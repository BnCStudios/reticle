const std = @import("std");
const dom_rt = @import("dom_runtime_v2");
const input_types = @import("input_types.zig");
const input_keys = @import("input_keys.zig");
const input_targets = @import("input_targets.zig");
const text_units = @import("text_units.zig");
const input_fire = @import("input_fire.zig");
const input_keyboard = @import("input_keyboard.zig");

const Dom = dom_rt.Dom;
const NodeId = dom_rt.NodeId;
const none = dom_rt.none;
const Event = dom_rt.Event;
const Origin = dom_rt.EventOrigin;
const InputStates = input_types.InputStates;
const Outcome = input_types.Outcome;
const keyDownFor = input_keys.keyDownFor;
const isTag = input_targets.isTag;
const isTextInput = input_targets.isTextInput;
const isTextField = input_targets.isTextField;
const isTextEditable = input_targets.isTextEditable;
const lengthLimit = input_targets.lengthLimit;
const keyTarget = input_targets.keyTarget;
const utf16Length = text_units.utf16Length;
const withinUnits = text_units.withinUnits;
const backspaceEnd = text_units.backspaceEnd;
const fire = input_fire.fire;
const fireValueEvent = input_fire.fireValueEvent;
const moveFocus = input_fire.moveFocus;
const finish = input_fire.finish;
const dispatchKey = input_keyboard.dispatchKey;
const DeleteKey = input_keyboard.DeleteKey;
const lostTarget = input_keyboard.lostTarget;

/// Tab selects the text of a single-line field that it reaches.
pub fn tabTo(host: anytype, states: *InputStates, target: NodeId, origin: Origin) anyerror!void {
    _ = try moveFocus(host, target);
    if (isTextInput(host.inputDom(), target)) try selectAll(host, states, target, origin);
}

pub fn selectAll(host: anytype, states: *InputStates, field: NodeId, origin: Origin) anyerror!void {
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

pub fn deselect(doc: *Dom, states: *InputStates) void {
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

pub fn fireBeforeInput(host: anytype, target: NodeId, data: ?[]const u8, input_type: []const u8, origin: Origin) anyerror!bool {
    var ev = Event{
        .type_name = "beforeinput",
        .composed = true,
        .payload = .{ .text_input = .{ .data = data, .input_type = input_type } },
        .is_trusted = true,
        .origin = origin,
    };
    return fire(host, target, &ev);
}

pub fn insertInto(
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
pub fn deleteText(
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
