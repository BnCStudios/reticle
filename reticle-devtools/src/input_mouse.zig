const dom_rt = @import("dom_runtime");
const input_types = @import("input_types.zig");
const input_targets = @import("input_targets.zig");
const input_fire = @import("input_fire.zig");
const input_select = @import("input_select.zig");
const input_number = @import("input_number.zig");

const NodeId = dom_rt.NodeId;
const none = dom_rt.none;
const Event = dom_rt.Event;
const Origin = dom_rt.EventOrigin;
const MouseInput = input_types.MouseInput;
const InputStates = input_types.InputStates;
const Outcome = input_types.Outcome;
const isDisabledControl = input_targets.isDisabledControl;
const Activation = input_targets.Activation;
const findActivation = input_targets.findActivation;
const hasDisabledControlAncestor = input_targets.hasDisabledControlAncestor;
const nearestFocusable = input_targets.nearestFocusable;
const commonAncestor = input_targets.commonAncestor;
const fire = input_fire.fire;
const firePointer = input_fire.firePointer;
const fireValueEvent = input_fire.fireValueEvent;
const moveFocus = input_fire.moveFocus;
const finish = input_fire.finish;

pub fn dispatchMouse(host: anytype, states: *InputStates, in: MouseInput, origin: Origin) anyerror!Outcome {
    var out = Outcome{};
    const epoch = host.inputEpoch();
    input_fire.begin(host);
    try finish(host, epoch, &out, runMouse(host, states, in, origin, &out));
    if (host.inputEpoch() == epoch and out.file_chooser != null) states.file_chooser = out.file_chooser;
    return out;
}

fn runMouse(host: anytype, states: *InputStates, in: MouseInput, origin: Origin, out: *Outcome) anyerror!void {
    const state = states.of(origin);
    if (in.kind == .pressed and origin == .human) host.inputHumanGesture();

    const hit = try host.inputHitTest(@floatCast(in.x), @floatCast(in.y));
    const doc = host.inputDom();
    const target = hit orelse input_targets.fallbackTarget(doc);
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
            input_number.hover(doc, target);
            data.button = -1;
            data.buttons = state.buttons;
            _ = try firePointer(host, target, "pointermove", data, origin);
            if (state.buttons & input_types.MouseButton.left.mask() == 0) state.drag = .{};
            if (state.suppress_compat_mouse) return;
            // A disabled control gets mousemove, unlike mousedown, mouseup and click.
            data.button = 0;
            out.default_prevented = !try firePointer(host, target, "mousemove", data, origin);
            try input_select.drag(host, state, in, origin);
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
        // Without a button nothing is pressed.
        .pressed => if (in.button != .none) {
            try pressButton(host, state, in, origin, target, data, out);
            // Whatever the listeners of the press said, as in Chrome.
            if (in.button == .right) try openMenu(host, state, target, data, origin);
        },
        .released => if (in.button == .none) {
            state.buttons = in.buttons orelse state.buttons;
            if (state.buttons & input_types.MouseButton.left.mask() == 0) state.drag = .{};
            state.presses = .initFill(.{});
        } else {
            state.buttons = in.buttons orelse (state.buttons & ~in.button.mask());
            const last_button = state.buttons == 0;
            const press = state.presses.get(in.button);
            state.presses.set(in.button, .{});
            const drag = state.drag;
            if (in.button == .left) state.drag = .{};
            const cleared = if (in.button == .left and state.button == .clear) press.target else none;
            const stepped = if (in.button == .left) state.stepped else none;
            if (in.button == .left) {
                state.button = null;
                state.stepped = none;
            }
            const suppress = state.suppress_compat_mouse;
            if (last_button) state.suppress_compat_mouse = false;
            data.button = in.button.domButton();
            data.buttons = state.buttons;
            data.click_count = in.click_count;

            _ = try firePointer(host, target, if (last_button) "pointerup" else "pointermove", data, origin);
            if (!suppress and !hasDisabledControlAncestor(doc, target)) {
                _ = try firePointer(host, target, "mouseup", data, origin);
            }
            if (in.button != .left) return releaseClick(host, press, target, data, in, origin, out);
            const on_button = cleared != none and cleared == target and try input_number.buttonAt(host, target, in) == .clear;
            if (stepped != none and press.epoch == host.inputEpoch()) try input_number.release(host, stepped, origin);
            try input_select.release(host, drag, in, origin);
            try releaseClick(host, press, target, data, in, origin, out);
            try input_select.finish(host, drag, origin);
            if (on_button and press.epoch == host.inputEpoch()) try input_number.clearSearch(host, target, origin);
        },
    }
}

fn pressButton(
    host: anytype,
    state: anytype,
    in: MouseInput,
    origin: Origin,
    target: NodeId,
    data: dom_rt.PointerData,
    out: *Outcome,
) anyerror!void {
    const doc = host.inputDom();
    var point = data;
    const first_button = state.buttons & ~in.button.mask() == 0;
    state.buttons = in.buttons orelse (state.buttons | in.button.mask());
    state.presses.set(in.button, .{ .target = target, .epoch = host.inputEpoch() });
    point.button = in.button.domButton();
    point.buttons = state.buttons;
    point.click_count = in.click_count;
    // A button that the press itself brings up, with the focus, is not pressed.
    const button = try input_number.buttonAt(host, target, in);
    if (in.button == .left) {
        state.button = button;
        state.stepped = none;
    }

    // One pointer goes down once: further buttons only change its state.
    if (first_button) {
        state.suppress_compat_mouse = !try firePointer(host, target, "pointerdown", point, origin);
    } else {
        _ = try firePointer(host, target, "pointermove", point, origin);
    }
    if (state.suppress_compat_mouse) return;
    // A disabled control gets no mousedown, but pressing it still takes focus elsewhere.
    if (!hasDisabledControlAncestor(doc, target) and !try firePointer(host, target, "mousedown", point, origin)) {
        out.default_prevented = true;
        return;
    }
    const focusable = try nearestFocusable(host, target);
    _ = try moveFocus(host, focusable);
    if (focusable) |field| {
        if (field == target and button != null) {
            try input_number.press(host, state, field, button.?, origin, out);
        } else if (in.button == .left and input_targets.isTextField(doc, field)) {
            try input_select.press(host, state, field, in, origin);
        }
    } else doc.focus_start = target;
    if (!input_select.isInControl(doc, target)) try dom_rt.text_edit.left(doc, origin);
}

/// Tells the page that the user wants a menu, of which there is none.
fn openMenu(host: anytype, state: anytype, target: NodeId, data: dom_rt.PointerData, origin: Origin) anyerror!void {
    const doc = host.inputDom();
    if (!doc.isConnected(target) or hasDisabledControlAncestor(doc, target)) return;
    var point = data;
    point.button = input_types.MouseButton.right.domButton();
    point.buttons = state.buttons;
    _ = try firePointer(host, target, "contextmenu", point, origin);
}

/// The click that a release makes together with its press.
fn releaseClick(
    host: anytype,
    press: input_types.ButtonPress,
    target: NodeId,
    data: dom_rt.PointerData,
    in: MouseInput,
    origin: Origin,
    out: *Outcome,
) anyerror!void {
    const doc = host.inputDom();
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
}

pub fn clickNode(
    host: anytype,
    target: NodeId,
    data: dom_rt.PointerData,
    origin: Origin,
    out: *Outcome,
) anyerror!void {
    var event = Event{ .type_name = "click", .composed = true, .payload = .{ .pointer = data }, .is_trusted = true, .origin = origin };
    try sendClick(host, target, &event, out);
}

/// Sends a click, which can be one that a script makes, and does what elements do when clicked.
pub fn sendClick(host: anytype, target: NodeId, event: *Event, out: *Outcome) anyerror!void {
    const doc = host.inputDom();
    const origin = event.origin;
    const action = findActivation(doc, target, event);
    // Checkboxes and radio buttons already show their new state to click listeners.
    const toggle: ?dom_rt.forms.Toggle = if (action.kind == .toggle) dom_rt.forms.Toggle.apply(doc, action.node) else null;
    if (toggle != null) try host.inputMutated();

    out.clicked = true;
    if (!try fire(host, target, event)) {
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
    if (doc.isConnected(target) and !isDisabledControl(doc, target) and
        dom_rt.input_value.Type.of(doc, target) == .file) out.file_chooser = target;
    try activate(host, action, target, event, out);
}

/// Runs the default action of a click after its listeners, which may have removed or disabled
/// the element.
fn activate(
    host: anytype,
    action: Activation,
    target: NodeId,
    click: *const Event,
    out: *Outcome,
) anyerror!void {
    const doc = host.inputDom();
    const epoch = host.inputEpoch();
    if (action.kind == .none or isDisabledControl(doc, action.node)) return;
    // Script can click what is not in the document, and only a form has to be there to be sent.
    if (!doc.isConnected(action.node) and (click.is_trusted or action.kind == .submit)) return;
    switch (action.kind) {
        .none, .toggle => {},
        .submit => {
            const form = dom_rt.forms.formOwner(doc, action.node) orelse return;
            out.submitted = try host.inputSubmit(form, action.node);
        },
        .reset => {
            const form = dom_rt.forms.formOwner(doc, action.node) orelse return;
            var ev = Event{ .type_name = "reset", .is_trusted = true, .origin = click.origin };
            if (!try fire(host, form, &ev)) return;
            dom_rt.forms.resetForm(doc, form);
            try host.inputMutated();
        },
        .link => out.navigated = try host.inputFollowLink(action.node),
        .label => {
            // As in Chrome, clicks of labels that name each other's controls do not go round.
            if (try dom_rt.forms.PassingLabel.has(doc.passing_labels, action.node)) return;
            try host.inputSearch();
            const control = dom_rt.forms.labeledControl(doc, action.node) orelse return;
            // It got the click itself.
            if (dom_rt.shadow.isShadowIncludingInclusiveAncestor(doc, control, target)) return;
            const passing: dom_rt.forms.PassingLabel = .{ .label = action.node, .outer = doc.passing_labels };
            doc.passing_labels = &passing;
            defer doc.passing_labels = passing.outer;
            if (isDisabledControl(doc, control)) return;
            _ = try moveFocus(host, control);
            if (doc.get(control) == null or isDisabledControl(doc, control)) return;
            if (click.is_trusted and !doc.isConnected(control)) return;
            var forwarded = if (click.payload == .pointer) click.payload.pointer else dom_rt.PointerData{};
            forwarded.pointer_id = -1;
            forwarded.pointer_type = "";
            forwarded.click_count = 0;
            var event = Event{ .type_name = "click", .composed = true, .payload = .{ .pointer = forwarded }, .is_trusted = click.is_trusted, .origin = click.origin };
            try sendClick(host, control, &event, out);
        },
    }
    if (host.inputEpoch() != epoch) return error.InputDocumentReplaced;
}
