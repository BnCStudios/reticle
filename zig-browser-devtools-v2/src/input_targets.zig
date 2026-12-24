const std = @import("std");
const dom_rt = @import("dom_runtime_v2");

const Dom = dom_rt.Dom;
const NodeId = dom_rt.NodeId;
const none = dom_rt.none;

pub fn isTag(doc: *const Dom, id: NodeId, tag: []const u8) bool {
    const n = doc.get(id) orelse return false;
    return n.kind == .element and std.ascii.eqlIgnoreCase(n.tag, tag);
}

pub fn inputType(doc: *const Dom, id: NodeId) []const u8 {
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

pub fn isTextInput(doc: *const Dom, id: NodeId) bool {
    return isTag(doc, id, "input") and !inputTypeIs(doc, id, &.{
        "checkbox", "radio", "submit", "button", "reset", "image", "file", "hidden", "range", "color",
    });
}

/// Whether the whole text of `id` can be selected, which read-only fields allow too.
pub fn isTextField(doc: *const Dom, id: NodeId) bool {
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

pub const Activation = struct {
    kind: enum { none, submit, reset, toggle, link, label } = .none,
    node: NodeId = none,
};

/// The default action of a click at `target`: that of the nearest activatable element around it.
pub fn findActivation(doc: *const Dom, target: NodeId) Activation {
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

pub fn activatesOnSpace(doc: *const Dom, id: NodeId) bool {
    return isTag(doc, id, "button") or
        inputTypeIs(doc, id, &.{ "checkbox", "radio", "submit", "button", "reset", "image" });
}

pub fn activatesOnEnter(doc: *const Dom, id: NodeId) bool {
    return isTag(doc, id, "button") or
        inputTypeIs(doc, id, &.{ "submit", "button", "reset", "image" });
}

pub fn isLink(doc: *const Dom, id: NodeId) bool {
    return isTag(doc, id, "a") and doc.hasAttribute(id, "href");
}

pub fn hasDisabledControlAncestor(doc: *const Dom, id: NodeId) bool {
    var cur = id;
    var steps: usize = 0;
    while (cur != none and steps <= doc.limits.max_depth) : (steps += 1) {
        const n = doc.get(cur) orelse return false;
        if (isDisabledControl(doc, cur)) return true;
        cur = n.parent;
    }
    return false;
}

pub fn nearestFocusable(host: anytype, id: NodeId) !?NodeId {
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

pub fn commonAncestor(doc: *const Dom, a: NodeId, b: NodeId) ?NodeId {
    var cur = a;
    var steps: usize = 0;
    while (cur != none and steps <= doc.limits.max_depth) : (steps += 1) {
        const n = doc.get(cur) orelse return null;
        if (cur == b or doc.isAncestor(cur, b)) return if (n.kind == .element) cur else null;
        cur = n.parent;
    }
    return null;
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
    while (child != none) : (child = doc.nodes.items[child].next_sibling) {
        if (findSubmitButton(doc, child, depth + 1)) |found| return found;
    }
    return null;
}

pub fn countTextFields(doc: *const Dom, cur: NodeId, depth: usize) usize {
    if (depth > doc.limits.max_depth) return 0;
    const n = doc.get(cur) orelse return 0;
    var total: usize = @intFromBool(isTextInput(doc, cur));
    var child = n.first_child;
    while (child != none) : (child = doc.nodes.items[child].next_sibling) {
        total += countTextFields(doc, child, depth + 1);
    }
    return total;
}
