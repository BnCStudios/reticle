const std = @import("std");
const dom_rt = @import("dom_runtime");
const input_commands = @import("input_commands.zig");
const input_types = @import("input_types.zig");
const input_keys = @import("input_keys.zig");
const input_targets = @import("input_targets.zig");
const text_units = @import("text_units.zig");
const input_fire = @import("input_fire.zig");
const input_number = @import("input_number.zig");
const input_keyboard = @import("input_keyboard.zig");

const FieldPosition = @import("render").FieldPosition;
const text_edit = dom_rt.text_edit;
const Dom = dom_rt.Dom;
const NodeId = dom_rt.NodeId;
const none = dom_rt.none;
const Event = dom_rt.Event;
const Origin = dom_rt.EventOrigin;
const Selection = text_edit.Selection;
const Deletion = input_commands.Deletion;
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
const fire = input_fire.fire;
const fireValueEvent = input_fire.fireValueEvent;
const moveFocus = input_fire.moveFocus;
const finish = input_fire.finish;
const dispatchKey = input_keyboard.dispatchKey;
const lostTarget = input_keyboard.lostTarget;

/// Tab selects the text of a single-line field that it reaches. `select` tells of it later.
pub fn tabTo(host: anytype, target: NodeId, origin: Origin) anyerror!void {
    _ = try moveFocus(host, target);
    const doc = host.inputDom();
    if (doc.activeElement() != target or !isTextInput(doc, target)) return;
    const value = try dom_rt.forms.getText(doc, doc.allocator, target);
    defer doc.allocator.free(value);
    const everything: Selection = .{ .end = input_commands.unitsAt(value, value.len) };
    text_edit.reveal(doc, target);
    if (try text_edit.select(doc, target, value, everything, origin)) try text_edit.announce(doc, target, .input_select, origin);
}

pub fn selectAll(host: anytype, field: NodeId, origin: Origin) anyerror!void {
    const doc = host.inputDom();
    if (doc.activeElement() != field or !isTextField(doc, field)) return;
    const value = try dom_rt.forms.getText(doc, doc.allocator, field);
    defer doc.allocator.free(value);
    if (!try text_edit.select(doc, field, value, .{ .end = input_commands.unitsAt(value, value.len) }, origin)) return;
    try fireValueEvent(host, field, "select", origin);
}

/// Moves the selection for the user and brings its moving end into view.
pub fn changeSelection(host: anytype, field: NodeId, value: []const u8, wanted: Selection, origin: Origin) anyerror!void {
    const doc = host.inputDom();
    const changed = try text_edit.select(doc, field, value, wanted, origin);
    text_edit.reveal(doc, field);
    if (changed and !wanted.isEmpty()) try fireValueEvent(host, field, "select", origin);
}

/// Inserts text at the focused editable element without key events (CDP `Input.insertText`).
pub fn insertText(host: anytype, text: []const u8, origin: Origin) anyerror!Outcome {
    var out = Outcome{};
    const epoch = host.inputEpoch();
    const active = host.inputDom().activeElement() orelse return out;
    out.target = active;
    input_fire.begin(host);
    try finish(host, epoch, &out, insertInto(host, active, text, "insertText", .single, origin, &out));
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
    target: NodeId,
    raw: []const u8,
    input_type: []const u8,
    kind: text_edit.EditKind,
    origin: Origin,
    out: *Outcome,
) anyerror!void {
    const doc = host.inputDom();
    const line_break = std.mem.eql(u8, input_type, "insertLineBreak");
    // As in Chrome, text for a read-only field is announced as well, and then changes nothing.
    if (!isTextField(doc, target) or (line_break and !isTextEditable(doc, target))) return;

    const text = try dom_rt.forms.normalizeLineBreaks(doc.allocator, raw, true);
    defer doc.allocator.free(text);
    if (text.len == 0) return;
    if (!try fireBeforeInput(host, target, if (line_break) null else text, input_type, origin)) {
        out.default_prevented = true;
        return;
    }
    // A listener may have removed, locked, or left the field.
    if (doc.activeElement() != target or !isTextEditable(doc, target)) return;

    const value = try dom_rt.forms.getText(doc, doc.allocator, target);
    defer doc.allocator.free(value);
    const selection = text_edit.selectionIn(doc, target, value).whole(value);
    // A field of one line holds a space for each line break.
    if (!isTag(doc, target, "textarea")) std.mem.replaceScalar(u8, text, '\n', ' ');
    const kept = utf16Length(value) - (selection.end - selection.start);
    const number: ?[]u8 = if (dom_rt.input_value.Type.of(doc, target) == .number) blk: {
        const from = text_units.byteOffset(value, selection.start);
        break :blk try input_number.acceptedText(doc.allocator, value[0..from], text, value[from + selection.slice(value).len ..]);
    } else null;
    defer if (number) |accepted| doc.allocator.free(accepted);
    const inserted = number orelse if (lengthLimit(doc, target, "maxlength")) |limit| withinUnits(text, limit -| kept) else text;
    if (inserted.len == 0 and selection.isEmpty()) return;
    out.text_inserted = inserted.len > 0;
    try text_edit.replace(doc, target, value, selection, inserted, kind, origin);
    try reportEdit(host, target, if (line_break) null else inserted, input_type, origin);
}

/// Deletes the selected text, or else what is next to the caret.
pub fn deleteText(host: anytype, target: NodeId, deletion: Deletion, origin: Origin, out: *Outcome) anyerror!void {
    const doc = host.inputDom();
    if (!isTextEditable(doc, target)) return;
    // What is selected goes as it is, whatever the key would take otherwise.
    const selected = blk: {
        const value = try dom_rt.forms.getValue(doc, doc.allocator, target);
        defer doc.allocator.free(value);
        break :blk text_edit.selectionIn(doc, target, value).slice(value).len > 0;
    };
    const reach = if (selected) .character else deletion.reach;
    const input_type = switch (reach) {
        .character => if (deletion.backward) "deleteContentBackward" else "deleteContentForward",
        .word => if (deletion.backward) "deleteWordBackward" else "deleteWordForward",
        .line => if (deletion.backward) "deleteSoftLineBackward" else "deleteSoftLineForward",
    };
    if (!try fireBeforeInput(host, target, null, input_type, origin)) {
        out.default_prevented = true;
        return;
    }
    if (doc.activeElement() != target or !isTextEditable(doc, target)) return;

    const value = try dom_rt.forms.getText(doc, doc.allocator, target);
    defer doc.allocator.free(value);
    var range = text_edit.selectionIn(doc, target, value).whole(value);
    if (range.isEmpty()) {
        const caret = range.start;
        const to = switch (reach) {
            .character => if (deletion.backward)
                input_commands.unitsAt(value, text_units.backspaceEnd(value[0..text_units.byteOffset(value, caret)]))
            else
                input_commands.neighbour(value, caret, false, false, false),
            .word => input_commands.neighbour(value, caret, deletion.backward, true, input_commands.isMasked(doc, target)),
            .line => blk: {
                const end = input_commands.unitsAt(value, value.len);
                const view = try host.inputFieldView(target) orelse break :blk if (deletion.backward) 0 else end;
                const position: FieldPosition = .{ .offset = caret, .upstream = range.upstream };
                break :blk @min(end, (if (deletion.backward) view.lineStart(position) else view.lineEnd(position)).offset);
            },
        };
        range = .between(caret, to);
    }
    if (range.isEmpty()) return;
    const kind: text_edit.EditKind = if (reach != .character) .single else if (deletion.backward) .delete_backward else .delete_forward;
    try text_edit.replace(doc, target, value, range, "", kind, origin);
    try reportEdit(host, target, null, input_type, origin);
}

pub fn currentSelection(doc: *const Dom, field: NodeId) !Selection {
    const value = try dom_rt.forms.getText(doc, doc.allocator, field);
    defer doc.allocator.free(value);
    return text_edit.selectionIn(doc, field, value);
}

/// Tells the page of an edit that is in the value already.
pub fn reportEdit(host: anytype, target: NodeId, data: ?[]const u8, input_type: []const u8, origin: Origin) anyerror!void {
    text_edit.reveal(host.inputDom(), target);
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
            if (try typePart(host, epoch, &out, try insertText(host, unit, origin))) return out;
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
