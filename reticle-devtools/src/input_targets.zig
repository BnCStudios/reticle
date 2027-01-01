const std = @import("std");
const dom_rt = @import("dom_runtime");

const Dom = dom_rt.Dom;
const InputType = dom_rt.input_value.Type;
const NodeId = dom_rt.NodeId;
const none = dom_rt.none;
const flatParent = dom_rt.shadow.flatParent;

pub fn isTag(doc: *const Dom, id: NodeId, tag: []const u8) bool {
    const n = doc.get(id) orelse return false;
    return n.kind == .element and std.ascii.eqlIgnoreCase(n.tag, tag);
}

fn inputTypeIs(doc: *const Dom, id: NodeId, types: []const InputType) bool {
    return std.mem.indexOfScalar(InputType, types, InputType.of(doc, id) orelse return false) != null;
}

pub fn isFormControl(doc: *const Dom, id: NodeId) bool {
    return isTag(doc, id, "input") or isTag(doc, id, "button") or
        isTag(doc, id, "select") or isTag(doc, id, "textarea");
}

pub fn isDisabledControl(doc: *const Dom, id: NodeId) bool {
    return isFormControl(doc, id) and doc.isElementDisabled(id);
}

pub const isTextInput = dom_rt.text_edit.isTextInput;
pub const isTextField = dom_rt.text_edit.isTextField;

/// True when text typed at `id` changes its value.
pub fn isTextEditable(doc: *const Dom, id: NodeId) bool {
    if (!isTextField(doc, id)) return false;
    return !doc.isElementDisabled(id) and !doc.hasAttribute(id, "readonly");
}

/// The `maxlength` or `minlength` of a field in UTF-16 units, when it has one that applies.
pub fn lengthLimit(doc: *const Dom, id: NodeId, attribute: []const u8) ?usize {
    if (inputTypeIs(doc, id, &.{ .number, .date, .month, .week, .time, .@"datetime-local" })) return null;
    var digits = std.mem.trimStart(u8, doc.getAttribute(id, attribute) orelse return null, " \t\r\n\x0c");
    if (std.mem.startsWith(u8, digits, "+")) digits = digits[1..];
    var len: usize = 0;
    while (len < digits.len and std.ascii.isDigit(digits[len])) len += 1;
    return std.fmt.parseInt(usize, digits[0..len], 10) catch null;
}

fn isSubmitButton(doc: *const Dom, id: NodeId) bool {
    if (isTag(doc, id, "button")) {
        const kind = doc.getAttribute(id, "type") orelse "";
        if (std.ascii.eqlIgnoreCase(kind, "submit")) return true;
        if (std.ascii.eqlIgnoreCase(kind, "button") or std.ascii.eqlIgnoreCase(kind, "reset")) return false;
        // A missing or invalid type is Auto. A select's own button does not submit by default.
        const parent = doc.get(doc.get(id).?.parent) orelse return true;
        return !(dom_rt.names.isHtml(parent) and std.mem.eql(u8, parent.tag, "select"));
    }
    return inputTypeIs(doc, id, &.{ .submit, .image });
}

fn isResetButton(doc: *const Dom, id: NodeId) bool {
    if (isTag(doc, id, "button")) return std.ascii.eqlIgnoreCase(doc.getAttribute(id, "type") orelse "", "reset");
    return inputTypeIs(doc, id, &.{.reset});
}

pub const Activation = struct {
    kind: enum { none, submit, reset, toggle, link, label } = .none,
    node: NodeId = none,
};

/// The default action of a click at `target`: that of the nearest activatable element on its way.
pub fn findActivation(doc: *const Dom, target: NodeId, event: *const dom_rt.Event) Activation {
    var cur = target;
    var steps: usize = 0;
    while (cur != none and steps < dom_rt.max_event_path) : (steps += 1) {
        if (steps > 0 and !event.bubbles) return .{};
        const n = doc.get(cur) orelse return .{};
        if (isFormControl(doc, cur)) {
            const toggles = inputTypeIs(doc, cur, &.{ .checkbox, .radio });
            // The user cannot click a disabled one, but an event of a script reaches it.
            if (isDisabledControl(doc, cur) and (event.is_trusted or !toggles)) return .{};
            if (isSubmitButton(doc, cur)) return .{ .kind = .submit, .node = cur };
            if (isResetButton(doc, cur)) return .{ .kind = .reset, .node = cur };
            if (toggles) return .{ .kind = .toggle, .node = cur };
            return .{};
        }
        if (isLink(doc, cur)) return .{ .kind = .link, .node = cur };
        if (isTag(doc, cur, "label")) return .{ .kind = .label, .node = cur };
        cur = if (dom_rt.shadow.assignedSlot(doc, cur, false)) |slot|
            slot
        else if (!n.isShadowRoot())
            n.parent
        else if (event.composed) n.shadow_host else none;
    }
    return .{};
}

pub fn activatesOnSpace(doc: *const Dom, id: NodeId) bool {
    return isTag(doc, id, "button") or
        inputTypeIs(doc, id, &.{ .checkbox, .radio, .submit, .button, .reset, .image, .file });
}

pub fn activatesOnEnter(doc: *const Dom, id: NodeId) bool {
    return isTag(doc, id, "button") or
        inputTypeIs(doc, id, &.{ .submit, .button, .reset, .image, .file });
}

pub fn isLink(doc: *const Dom, id: NodeId) bool {
    return isTag(doc, id, "a") and doc.hasAttribute(id, "href");
}

pub fn hasDisabledControlAncestor(doc: *const Dom, id: NodeId) bool {
    var cur = id;
    var steps: usize = 0;
    while (cur != none and steps <= maxFlatDepth(doc)) : (steps += 1) {
        if (isDisabledControl(doc, cur)) return true;
        cur = flatParent(doc, cur);
    }
    return false;
}

pub fn nearestFocusable(host: anytype, id: NodeId) !?NodeId {
    const doc = host.inputDom();
    var cur = id;
    var steps: usize = 0;
    while (cur != none and steps <= maxFlatDepth(doc)) : (steps += 1) {
        if (doc.isFocusable(cur) and try host.inputIsVisible(cur)) return cur;
        cur = flatParent(doc, cur);
    }
    return null;
}

pub fn commonAncestor(doc: *const Dom, a: NodeId, b: NodeId) ?NodeId {
    var cur = a;
    var steps: usize = 0;
    while (cur != none and steps <= maxFlatDepth(doc)) : (steps += 1) {
        const n = doc.get(cur) orelse return null;
        if (isAround(doc, cur, b)) return if (n.kind == .element) cur else null;
        cur = flatParent(doc, cur);
    }
    return null;
}

fn isAround(doc: *const Dom, id: NodeId, inner: NodeId) bool {
    var cur = inner;
    var steps: usize = 0;
    while (cur != none and steps <= maxFlatDepth(doc)) : (steps += 1) {
        if (cur == id) return true;
        cur = flatParent(doc, cur);
    }
    return false;
}

/// What is in a slot is below that and the host.
fn maxFlatDepth(doc: *const Dom) usize {
    return 2 * doc.limits.max_depth;
}

pub fn fallbackTarget(doc: *const Dom) NodeId {
    return if (doc.body_id != none and doc.isConnected(doc.body_id)) doc.body_id else doc.root;
}

pub fn keyTarget(doc: *const Dom) NodeId {
    return doc.activeElement() orelse fallbackTarget(doc);
}

pub fn findSubmitButton(doc: *const Dom, cur: NodeId, depth: usize) ?NodeId {
    if (depth > doc.limits.max_depth) return null;
    const n = doc.get(cur) orelse return null;
    if (isSubmitButton(doc, cur)) return cur;
    var child = n.first_child;
    while (child != none) : (child = doc.nodes.at(child).next_sibling) {
        if (findSubmitButton(doc, child, depth + 1)) |found| return found;
    }
    return null;
}

pub fn countTextFields(doc: *const Dom, cur: NodeId, depth: usize) usize {
    if (depth > doc.limits.max_depth) return 0;
    const n = doc.get(cur) orelse return 0;
    var total: usize = @intFromBool(isTextInput(doc, cur));
    var child = n.first_child;
    while (child != none) : (child = doc.nodes.at(child).next_sibling) {
        total += countTextFields(doc, child, depth + 1);
    }
    return total;
}
