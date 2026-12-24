//! Selecting text in a field with the mouse: a click puts the caret, two take a word, three a
//! paragraph, and dragging goes on from there in the same steps.

const std = @import("std");
const dom_rt = @import("dom_runtime");
const FieldPosition = @import("render").FieldPosition;
const input_types = @import("input_types.zig");
const input_commands = @import("input_commands.zig");
const input_edit = @import("input_edit.zig");
const input_fire = @import("input_fire.zig");
const input_targets = @import("input_targets.zig");
const text_boundaries = @import("text_boundaries.zig");
const text_units = @import("text_units.zig");

const text_edit = dom_rt.text_edit;
const Dom = dom_rt.Dom;
const NodeId = dom_rt.NodeId;
const Origin = dom_rt.EventOrigin;
const Selection = text_edit.Selection;
const Drag = input_types.Drag;
const InputState = input_types.InputState;
const MouseInput = input_types.MouseInput;

pub fn press(host: anytype, state: *InputState, field: NodeId, in: MouseInput, origin: Origin) anyerror!void {
    const doc = host.inputDom();
    if (doc.activeElement() != field) return;
    const view = try host.inputFieldView(field) orelse return;
    const at = view.positionAt(@floatCast(in.x), @floatCast(in.y));
    const value = try dom_rt.forms.getValue(doc, doc.allocator, field);
    defer doc.allocator.free(value);

    const unit: Drag.Unit = switch (in.click_count) {
        0, 1 => .character,
        2 => .word,
        else => .paragraph,
    };
    var anchor = rangeAt(doc, field, value, unit, at);
    if (in.modifiers.shift and unit == .character) {
        const kept = text_edit.selectionIn(doc, field, value).anchor();
        anchor = .{ kept, kept };
    }
    state.drag = .{ .field = field, .epoch = host.inputEpoch(), .unit = unit, .anchor = anchor };
    const now = text_edit.selectionIn(doc, field, value);
    if (unit == .character and !in.modifiers.shift and !now.isEmpty() and now.start <= at.offset and at.offset <= now.end) {
        state.drag.on_selection = true;
        return;
    }
    try change(host, field, value, reach(state.drag, anchor, at, in.modifiers.shift), .left, origin);
}

/// Takes the selection to where the pointer is while the button is held.
pub fn drag(host: anytype, state: *InputState, in: MouseInput, origin: Origin) anyerror!void {
    const doc = host.inputDom();
    const field = state.drag.field;
    if (field == dom_rt.none) return;
    if (state.drag.on_selection or state.drag.epoch != host.inputEpoch() or doc.activeElement() != field) {
        state.drag = .{};
        return;
    }
    const view = try host.inputFieldView(field) orelse return;
    const at = view.positionAt(@floatCast(in.x), @floatCast(in.y));
    const value = try dom_rt.forms.getValue(doc, doc.allocator, field);
    defer doc.allocator.free(value);
    const under = rangeAt(doc, field, value, state.drag.unit, at);
    try change(host, field, value, reach(state.drag, under, at, true), if (state.drag.unit == .character) .shown else .left, origin);
}

fn change(host: anytype, field: NodeId, value: []const u8, wanted: Selection, end: enum { shown, left }, origin: Origin) !void {
    const doc = host.inputDom();
    _ = try text_edit.select(doc, field, value, wanted, origin);
    if (end == .shown) text_edit.reveal(doc, field);
}

/// Tells of what was selected, once the button is up and the click is over.
pub fn finish(host: anytype, pressed: Drag, origin: Origin) anyerror!void {
    const doc = host.inputDom();
    const field = pressed.field;
    if (field == dom_rt.none or pressed.on_selection or pressed.epoch != host.inputEpoch() or doc.activeElement() != field) return;
    if (!(try input_edit.currentSelection(doc, field)).isEmpty()) try input_fire.fireValueEvent(host, field, "select", origin);
}

pub fn release(host: anytype, pressed: Drag, in: MouseInput, origin: Origin) anyerror!void {
    const doc = host.inputDom();
    const field = pressed.field;
    if (!pressed.on_selection or pressed.epoch != host.inputEpoch() or doc.activeElement() != field) return;
    const view = try host.inputFieldView(field) orelse return;
    const at = view.positionAt(@floatCast(in.x), @floatCast(in.y));
    const value = try dom_rt.forms.getValue(doc, doc.allocator, field);
    defer doc.allocator.free(value);
    try change(host, field, value, reach(pressed, .{ at.offset, at.offset }, at, false), .left, origin);
}

/// Whether a press at `target` is on a control, which keeps the selection of the document.
pub fn isInControl(doc: *const Dom, target: NodeId) bool {
    var cur = target;
    var steps: usize = 0;
    while (cur != dom_rt.none and steps <= doc.limits.max_depth) : (steps += 1) {
        const n = doc.get(cur) orelse return false;
        if (input_targets.isFormControl(doc, cur)) return true;
        cur = n.parent;
    }
    return false;
}

/// From where the drag began to what is under the pointer.
fn reach(from: Drag, under: [2]u32, at: FieldPosition, extend: bool) Selection {
    var out: Selection = if (!extend)
        .between(under[0], under[1])
    else if (at.offset < from.anchor[0])
        .between(from.anchor[1], if (from.unit == .character) at.offset else under[0])
    else
        .between(from.anchor[0], if (from.unit == .character) at.offset else @max(from.anchor[1], under[1]));
    if (out.isEmpty()) out.upstream = at.upstream;
    return out;
}

fn rangeAt(doc: *const Dom, field: NodeId, value: []const u8, unit: Drag.Unit, at: FieldPosition) [2]u32 {
    const everything = [2]u32{ 0, input_commands.unitsAt(value, value.len) };
    const byte = text_units.byteOffset(value, at.offset);
    const range: [2]usize = switch (unit) {
        .character => return .{ at.offset, at.offset },
        .word => if (input_commands.isMasked(doc, field)) return everything else text_boundaries.wordAround(value, byte),
        .paragraph => .{
            if (std.mem.lastIndexOfScalar(u8, value[0..byte], '\n')) |feed| feed + 1 else 0,
            if (std.mem.indexOfScalarPos(u8, value, byte, '\n')) |feed| feed + 1 else value.len,
        },
    };
    return .{ input_commands.unitsAt(value, range[0]), input_commands.unitsAt(value, range[1]) };
}
