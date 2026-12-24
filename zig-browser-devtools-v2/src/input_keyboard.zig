const std = @import("std");
const dom_rt = @import("dom_runtime_v2");
const input = @import("input.zig");
const input_types = @import("input_types.zig");
const input_targets = @import("input_targets.zig");
const input_fire = @import("input_fire.zig");
const input_mouse = @import("input_mouse.zig");
const input_edit = @import("input_edit.zig");

const Dom = dom_rt.Dom;
const NodeId = dom_rt.NodeId;
const none = dom_rt.none;
const Event = dom_rt.Event;
const Origin = dom_rt.EventOrigin;
const isEnter = input.isEnter;
const isSpace = input.isSpace;
const isShortcut = input.isShortcut;
const makesCharacter = input.makesCharacter;
const isSelectAll = input.isSelectAll;
const KeyInput = input_types.KeyInput;
const InputStates = input_types.InputStates;
const Outcome = input_types.Outcome;
const isTag = input_targets.isTag;
const inputType = input_targets.inputType;
const isDisabledControl = input_targets.isDisabledControl;
const isTextEditable = input_targets.isTextEditable;
const activatesOnSpace = input_targets.activatesOnSpace;
const activatesOnEnter = input_targets.activatesOnEnter;
const isLink = input_targets.isLink;
const keyTarget = input_targets.keyTarget;
const findSubmitButton = input_targets.findSubmitButton;
const countTextFields = input_targets.countTextFields;
const fire = input_fire.fire;
const finish = input_fire.finish;
const clickNode = input_mouse.clickNode;
const tabTo = input_edit.tabTo;
const selectAll = input_edit.selectAll;
const fireBeforeInput = input_edit.fireBeforeInput;
const insertInto = input_edit.insertInto;
const deleteText = input_edit.deleteText;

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

pub const DeleteKey = enum {
    backward,
    forward,

    /// Chords that delete a word or cut are not supported.
    pub fn of(in: KeyInput) ?DeleteKey {
        if (in.modifiers.ctrl or in.modifiers.alt or in.modifiers.meta) return null;
        if (std.mem.eql(u8, in.key, "Backspace")) return .backward;
        return if (std.mem.eql(u8, in.key, "Delete") and !in.modifiers.shift) .forward else null;
    }

    pub fn inputType(self: DeleteKey) []const u8 {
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

pub fn lostTarget(doc: *const Dom, in: KeyInput) bool {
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
