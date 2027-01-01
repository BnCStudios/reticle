const std = @import("std");
const css_mod = @import("css");
const dom = @import("dom.zig");
const events = @import("events.zig");
const net_mod = @import("net");
const text_edit = @import("text_edit.zig");
const input_value = @import("input_value.zig");
const names = @import("names.zig");
const text_limit = @import("text_limit.zig");

const InputType = input_value.Type;

pub const FormMethod = net_mod.forms.FormMethod;

pub const FormSubmissionRequest = struct {
    method: FormMethod,
    url: []u8,
    body: []u8,
    content_type: ?[]const u8 = null,
    referer: ?[]u8 = null,

    pub fn deinit(self: *FormSubmissionRequest, allocator: std.mem.Allocator) void {
        allocator.free(self.url);
        allocator.free(self.body);
        if (self.referer) |r| allocator.free(r);
    }
};

/// HTML, "actually disabled".
pub fn abilityOf(doc: *const dom.Dom, id: dom.NodeId) css_mod.Ability {
    return css_mod.Ability.of(Controls{ .doc = doc }, id);
}

pub fn abilityInPass(doc: *const dom.Dom, id: dom.NodeId, legends: *css_mod.Ability.Legends) !css_mod.Ability {
    return css_mod.Ability.inPass(Controls{ .doc = doc }, id, legends);
}

pub fn isDisabled(doc: *const dom.Dom, id: dom.NodeId) bool {
    return abilityOf(doc, id) == .disabled;
}

const Controls = struct {
    doc: *const dom.Dom,

    pub fn tagOf(self: Controls, id: dom.NodeId) []const u8 {
        const n = self.doc.get(id) orelse return "";
        return if (n.kind == .element and names.isHtml(n)) n.tag else "";
    }

    pub fn marked(self: Controls, id: dom.NodeId) bool {
        const n = self.doc.get(id).?;
        if (n.form_state.disabled orelse self.doc.hasAttribute(id, "disabled")) return true;
        if (OptionNode.of(n) != .option) return false;

        // An option inherits disabledness from its nearest group even through wrappers.
        var cur = n.parent;
        while (self.doc.get(cur)) |ancestor| : (cur = ancestor.parent) {
            switch (OptionNode.of(ancestor)) {
                .optgroup => return ancestor.form_state.disabled orelse self.doc.hasAttribute(cur, "disabled"),
                .select, .hr, .datalist, .option => return false,
                .selectedcontent, .other => {},
            }
        }
        return false;
    }

    pub fn parent(self: Controls, id: dom.NodeId) ?dom.NodeId {
        const other = self.doc.get(id).?.parent;
        return if (other == dom.none) null else other;
    }

    pub fn first(self: Controls, id: dom.NodeId) ?dom.NodeId {
        const other = self.doc.get(id).?.first_child;
        return if (other == dom.none) null else other;
    }

    pub fn next(self: Controls, id: dom.NodeId) ?dom.NodeId {
        const other = self.doc.get(id).?.next_sibling;
        return if (other == dom.none) null else other;
    }
};

pub fn setDisabled(doc: *dom.Dom, id: dom.NodeId, disabled: bool) void {
    const n = doc.getMut(id) orelse return;
    n.form_state.disabled = disabled;
    doc.markDirty();
}

pub fn isChecked(doc: *const dom.Dom, id: dom.NodeId) bool {
    const n = doc.get(id) orelse return false;
    if (n.form_state.checked) |c| return c;
    return doc.hasAttribute(id, "checked");
}

pub fn setChecked(doc: *dom.Dom, id: dom.NodeId, checked: bool) void {
    const n = doc.getMut(id) orelse return;
    n.form_state.checked = checked;
    doc.markDirty();
}

/// Sets the state as a script's `checked = ...` does: checking a radio button unchecks its group.
pub fn assignChecked(doc: *dom.Dom, id: dom.NodeId, checked: bool) void {
    if (checked and isInputOfType(doc, id, "radio")) _ = uncheckRadioGroup(doc, id);
    setChecked(doc, id, checked);
}

fn isInputOfType(doc: *const dom.Dom, id: dom.NodeId, type_name: []const u8) bool {
    const n = doc.get(id) orelse return false;
    return n.kind == .element and std.mem.eql(u8, n.tag, "input") and
        std.ascii.eqlIgnoreCase(doc.getAttribute(id, "type") orelse "text", type_name);
}

fn isCheckable(doc: *const dom.Dom, id: dom.NodeId) bool {
    return isInputOfType(doc, id, "checkbox") or isInputOfType(doc, id, "radio");
}

/// The value that scripts and forms get.
pub fn getValue(doc: *const dom.Dom, allocator: std.mem.Allocator, id: dom.NodeId) ![]u8 {
    const kind = InputType.of(doc, id) orelse return getText(doc, allocator, id);
    if (kind == .file) return allocator.dupe(u8, "");
    // Checkboxes and radio buttons have no value besides the attribute.
    if (isCheckable(doc, id)) return allocator.dupe(u8, doc.getAttribute(id, "value") orelse "on");
    const text = try getText(doc, allocator, id);
    defer allocator.free(text);
    return input_value.typedValue(doc, allocator, id, kind, text);
}

/// The text that the control shows. That is the value too, unless the user typed something that is
/// none for its type.
pub fn getText(doc: *const dom.Dom, allocator: std.mem.Allocator, id: dom.NodeId) ![]u8 {
    const n = doc.get(id) orelse return error.InvalidNode;
    if (n.kind != .element) return error.InvalidNode;

    if (std.mem.eql(u8, n.tag, "select")) {
        const sel_idx = getSelectedIndex(doc, id) orelse return allocator.dupe(u8, "");
        if (getOptionAt(doc, id, sel_idx)) |option| return optionValue(doc, allocator, option);
        return allocator.dupe(u8, "");
    }

    if (n.form_state.value) |v| {
        return allocator.dupe(u8, v);
    }

    return defaultText(doc, allocator, id);
}

/// What the control shows until it gets a value of its own.
fn defaultText(doc: *const dom.Dom, allocator: std.mem.Allocator, id: dom.NodeId) ![]u8 {
    if (std.mem.eql(u8, doc.get(id).?.tag, "textarea")) return doc.getTextContent(allocator, id);
    const attribute = doc.getAttribute(id, "value") orelse "";
    const kind = InputType.of(doc, id) orelse return allocator.dupe(u8, attribute);
    return input_value.sanitize(doc, allocator, id, kind, attribute);
}

/// Sets the value as a script's `value = ...` does.
pub fn setValue(doc: *dom.Dom, id: dom.NodeId, value: []const u8) !void {
    const n = doc.get(id) orelse return error.InvalidNode;
    if (n.kind != .element) return error.InvalidNode;
    if (std.mem.eql(u8, n.tag, "select")) return selectValue(doc, id, value);
    const kind = InputType.of(doc, id);
    if (kind == null and !std.mem.eql(u8, n.tag, "textarea")) return doc.setAttribute(id, "value", value);
    // A script cannot choose a file.
    if (kind == .file) return;
    if (kind != null and !kind.?.hasOwnValue()) return doc.setAttribute(id, "value", value);
    const clean = if (kind) |k|
        try input_value.sanitize(doc, doc.allocator, id, k, value)
    else
        try normalizeLineBreaks(doc.allocator, value, true);
    defer doc.allocator.free(clean);
    if (try storeValue(doc, id, clean)) try text_edit.valueSet(doc, id, clean);
}

/// Chooses the first option with `value`, or none.
fn selectValue(doc: *dom.Dom, id: dom.NodeId, value: []const u8) !void {
    var index: usize = 0;
    var next = nextOption(doc, id, null);
    while (next) |option| : (next = nextOption(doc, id, option)) {
        const other = try optionValue(doc, doc.allocator, option);
        defer doc.allocator.free(other);
        if (std.mem.eql(u8, other, value)) break;
        index += 1;
    }
    if (next == null or !setSelectedIndex(doc, id, index)) chooseNothing(doc, id);
}

/// The `value` of an option: its attribute, or else its text.
pub fn optionValue(doc: *const dom.Dom, allocator: std.mem.Allocator, option: dom.NodeId) ![]u8 {
    if (doc.getAttribute(option, "value")) |v| return allocator.dupe(u8, v);
    return optionText(doc, allocator, option);
}

/// The text of an option with single spaces between words.
pub fn optionText(doc: *const dom.Dom, allocator: std.mem.Allocator, option: dom.NodeId) ![]u8 {
    const raw = try doc.getTextContent(allocator, option);
    defer allocator.free(raw);
    var out: std.ArrayList(u8) = try .initCapacity(allocator, raw.len);
    errdefer out.deinit(allocator);
    var words = std.mem.tokenizeAny(u8, raw, " \t\n\r\x0c");
    while (words.next()) |word| {
        if (out.items.len > 0) out.appendAssumeCapacity(' ');
        out.appendSliceAssumeCapacity(word);
    }
    return out.toOwnedSlice(allocator);
}

/// Line breaks as fields hold them: line feeds, or none in a field of a single line.
pub fn normalizeLineBreaks(allocator: std.mem.Allocator, text: []const u8, multiline: bool) std.mem.Allocator.Error![]u8 {
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(allocator);
    for (text, 0..) |c, i| {
        if (c != '\r' and c != '\n') {
            try out.append(allocator, c);
        } else if (multiline and !(c == '\n' and i > 0 and text[i - 1] == '\r')) {
            try out.append(allocator, '\n');
        }
    }
    return out.toOwnedSlice(allocator);
}

/// Sets the text and leaves the selection to the caller. Returns whether it is another one now.
pub fn storeValue(doc: *dom.Dom, id: dom.NodeId, value: []const u8) !bool {
    const n = doc.getMut(id) orelse return error.InvalidNode;
    const before = try getText(doc, doc.allocator, id);
    defer doc.allocator.free(before);
    try text_limit.reserve(doc, value.len);
    const dup = try doc.allocator.dupe(u8, value);
    if (n.form_state.value) |old| doc.allocator.free(old);
    n.form_state.value = dup;
    n.form_state.value_is_default = false;
    const changed = !std.mem.eql(u8, before, value);
    n.form_state.user_edited = false;
    doc.markDirty();
    return changed;
}

/// Sets the text on behalf of the user and remembers the value from before the first edit,
/// so the matching `change` event can fire later.
pub fn editValue(doc: *dom.Dom, id: dom.NodeId, value: []const u8) !void {
    const n = doc.get(id) orelse return error.InvalidNode;
    if (n.rare.get(.value_before_edit) == null) {
        const before = try getValue(doc, doc.allocator, id);
        defer doc.allocator.free(before);
        try doc.getMut(id).?.rare.set(doc.allocator, .value_before_edit, before);
    }
    _ = try storeValue(doc, id, value);
    doc.getMut(id).?.form_state.user_edited = true;
    if (doc.reported_control == id) doc.reported_control = dom.none;
}

/// Leaves nothing for a later `change` event to tell of.
pub fn forgetEdit(doc: *dom.Dom, id: dom.NodeId) void {
    const n = doc.getMut(id) orelse return;
    n.rare.clear(doc.allocator, .value_before_edit);
}

/// Restores every control in the form to its default value and checked state.
pub fn resetForm(doc: *dom.Dom, form_id: dom.NodeId) void {
    resetControls(doc, form_id, 0);
    doc.markDirty();
}

fn isDefaultValue(doc: *const dom.Dom, id: dom.NodeId, value: []const u8) bool {
    const text = defaultText(doc, doc.allocator, id) catch return false;
    defer doc.allocator.free(text);
    return std.mem.eql(u8, value, text);
}

fn resetControls(doc: *dom.Dom, cur: dom.NodeId, depth: usize) void {
    if (depth > doc.limits.max_depth) return;
    const n = doc.getMut(cur) orelse return;
    const changed = if (n.form_state.value) |value| !isDefaultValue(doc, cur, value) else false;
    const selection = n.form_state.text.selection;
    n.form_state.deinit(doc.allocator);
    n.rare.clear(doc.allocator, .value_before_edit);
    n.form_state = .{ .disabled = n.form_state.disabled, .text = .{ .selection = selection } };
    if (changed) resetSelection(doc, cur);
    var child = n.first_child;
    while (child != dom.none) : (child = doc.nodes.at(child).next_sibling) {
        resetControls(doc, child, depth + 1);
    }
}

fn resetSelection(doc: *dom.Dom, field: dom.NodeId) void {
    const value = getText(doc, doc.allocator, field) catch return;
    defer doc.allocator.free(value);
    text_edit.valueSet(doc, field, value) catch {};
}

pub fn isLabelable(doc: *const dom.Dom, id: dom.NodeId) bool {
    const n = doc.get(id) orelse return false;
    if (n.kind != .element or !names.isHtml(n)) return false;
    if (std.mem.eql(u8, n.tag, "input")) {
        return !std.ascii.eqlIgnoreCase(doc.getAttribute(id, "type") orelse "text", "hidden");
    }
    for ([_][]const u8{ "button", "meter", "output", "progress", "select", "textarea" }) |tag| if (std.mem.eql(u8, n.tag, tag)) return true;
    return false;
}

/// A label whose control gets a click for it, until that click is over.
pub const PassingLabel = struct {
    label: dom.NodeId,
    outer: ?*const PassingLabel,

    /// Whether `label` is among them. An error when there are so many that no more may follow.
    pub fn has(latest: ?*const PassingLabel, label: dom.NodeId) error{DispatchDepthExceeded}!bool {
        var depth: usize = 0;
        var cur = latest;
        while (cur) |passing| : (cur = passing.outer) {
            if (passing.label == label) return true;
            depth += 1;
        }
        return if (depth >= events.max_dispatch_depth) error.DispatchDepthExceeded else false;
    }
};

/// The control a `<label>` names: the element its `for` attribute identifies, or without that
/// attribute the first labelable descendant.
pub fn labeledControl(doc: *const dom.Dom, label_id: dom.NodeId) ?dom.NodeId {
    if (doc.getAttribute(label_id, "for")) |target_id| {
        const id = doc.getElementById(target_id) orelse return null;
        return if (isLabelable(doc, id)) id else null;
    }
    return firstLabelable(doc, label_id, 0);
}

fn firstLabelable(doc: *const dom.Dom, cur: dom.NodeId, depth: usize) ?dom.NodeId {
    if (depth > doc.limits.max_depth) return null;
    const n = doc.get(cur) orelse return null;
    if (isLabelable(doc, cur)) return cur;
    var child = n.first_child;
    while (child != dom.none) : (child = doc.nodes.at(child).next_sibling) {
        if (firstLabelable(doc, child, depth + 1)) |found| return found;
    }
    return null;
}

pub fn getSelectedIndex(doc: *const dom.Dom, select_id: dom.NodeId) ?usize {
    const n = doc.get(select_id) orelse return null;
    if (n.kind != .element or !std.mem.eql(u8, n.tag, "select")) return null;
    const has_several = hasSeveral(doc, select_id);
    if (!has_several) if (n.form_state.selected_index) |idx| return idx;

    var idx: usize = 0;
    var option = nextOption(doc, select_id, null);
    while (option) |id| : (option = nextOption(doc, select_id, id)) {
        if (if (has_several) isAmongChosen(doc, id) else doc.hasAttribute(id, "selected")) return idx;
        idx += 1;
    }
    return if (idx > 0 and !has_several) 0 else null;
}

/// Whether more than one option of the `select` can be chosen. Then each option knows for itself
/// whether it is.
pub fn hasSeveral(doc: *const dom.Dom, select_id: dom.NodeId) bool {
    return doc.hasAttribute(select_id, "multiple");
}

fn isAmongChosen(doc: *const dom.Dom, option: dom.NodeId) bool {
    return doc.get(option).?.form_state.checked orelse doc.hasAttribute(option, "selected");
}

/// The next chosen option after `after`, or the first. Its cost is that of `nextOption` for each it passes.
pub fn nextChosen(doc: *const dom.Dom, select_id: dom.NodeId, after: ?dom.NodeId) ?dom.NodeId {
    if (!hasSeveral(doc, select_id)) return if (after == null) getOptionAt(doc, select_id, getSelectedIndex(doc, select_id) orelse return null) else null;
    var next = nextOption(doc, select_id, after);
    while (next) |option| : (next = nextOption(doc, select_id, option)) if (isAmongChosen(doc, option)) return option;
    return null;
}

/// The boundaries used by both HTML's "list of options" and "nearest ancestor select".
const OptionNode = enum {
    select,
    optgroup,
    option,
    selectedcontent,
    datalist,
    hr,
    other,

    fn of(n: *const dom.Node) OptionNode {
        if (n.kind != .element or !names.isHtml(n)) return .other;
        return std.meta.stringToEnum(OptionNode, n.tag) orelse .other;
    }
};

/// The `select` that the option belongs to, through at most one group.
pub fn selectOf(doc: *const dom.Dom, option: dom.NodeId) ?dom.NodeId {
    var visited: usize = 0;
    return ancestorSelect(doc, option, false, &visited);
}

fn ancestorSelect(doc: *const dom.Dom, start: dom.NodeId, in_group: bool, visited: *usize) ?dom.NodeId {
    var id = (doc.get(start) orelse return null).parent;
    var grouped = in_group;
    while (doc.get(id)) |n| : (id = n.parent) {
        visited.* += 1;
        switch (OptionNode.of(n)) {
            .select => return id,
            .option, .selectedcontent, .datalist, .hr => return null,
            .optgroup => {
                if (grouped) return null;
                grouped = true;
            },
            .other => {},
        }
    }
    return null;
}

pub fn optionIndex(doc: *const dom.Dom, select_id: dom.NodeId, option: dom.NodeId) ?usize {
    var index: usize = 0;
    var next = nextOption(doc, select_id, null);
    while (next) |id| : (next = nextOption(doc, select_id, id)) {
        if (id == option) return index;
        index += 1;
    }
    return null;
}

pub fn isOptionChosen(doc: *const dom.Dom, option: dom.NodeId) bool {
    const select = selectOf(doc, option) orelse return isAmongChosen(doc, option);
    if (hasSeveral(doc, select)) return isAmongChosen(doc, option);
    return nextChosen(doc, select, null) == option;
}

/// Chooses the option or stops doing so, as a script's `selected = ...` does.
pub fn chooseOption(doc: *dom.Dom, option: dom.NodeId, chosen: bool) void {
    const select = selectOf(doc, option) orelse return setChecked(doc, option, chosen);
    if (hasSeveral(doc, select)) return setChecked(doc, option, chosen);
    if (chosen) {
        _ = setSelectedIndex(doc, select, optionIndex(doc, select, option) orelse return);
    } else if (isOptionChosen(doc, option)) {
        // One that shows a single line always has one.
        _ = setSelectedIndex(doc, select, 0);
    }
}

/// The options of a `select` in tree order, skipping the descendants of each option.
pub fn nextOption(doc: *const dom.Dom, select_id: dom.NodeId, after: ?dom.NodeId) ?dom.NodeId {
    var visited: usize = 0;
    return nextOptionCounted(doc, select_id, after, &visited);
}

/// Count the wrappers too, so a script pays for the tree the collection walked.
pub fn nextOptionCounted(doc: *const dom.Dom, select_id: dom.NodeId, after: ?dom.NodeId, visited: *usize) ?dom.NodeId {
    var cur = if (after) |id| afterSubtree(doc, select_id, id) else (doc.get(select_id) orelse return null).first_child;
    while (doc.get(cur)) |n| {
        visited.* += 1;
        const descend = switch (OptionNode.of(n)) {
            .option => return cur,
            .select, .selectedcontent, .datalist, .hr => false,
            .optgroup => n.first_child != dom.none and ancestorSelect(doc, cur, true, visited) == select_id,
            .other => true,
        };
        cur = if (descend and n.first_child != dom.none) n.first_child else afterSubtree(doc, select_id, cur);
    }
    return null;
}

fn afterSubtree(doc: *const dom.Dom, root: dom.NodeId, id: dom.NodeId) dom.NodeId {
    var cur = id;
    while (cur != root) {
        const n = doc.get(cur) orelse break;
        if (n.next_sibling != dom.none) return n.next_sibling;
        cur = n.parent;
    }
    return dom.none;
}

pub fn setSelectedIndex(doc: *dom.Dom, select_id: dom.NodeId, index: usize) bool {
    const n = doc.get(select_id) orelse return false;
    if (n.kind != .element or !std.mem.eql(u8, n.tag, "select")) return false;
    const chosen = getOptionAt(doc, select_id, index) orelse return false;
    if (hasSeveral(doc, select_id)) {
        chooseOnly(doc, select_id, chosen);
        return true;
    }
    doc.getMut(select_id).?.form_state.selected_index = index;
    doc.markDirty();
    return true;
}

/// Leaves a `select` without a chosen option.
pub fn chooseNothing(doc: *dom.Dom, select_id: dom.NodeId) void {
    const n = doc.getMut(select_id) orelse return;
    n.form_state.selected_index = std.math.maxInt(usize);
    if (hasSeveral(doc, select_id)) chooseOnly(doc, select_id, dom.none);
    doc.markDirty();
}

fn chooseOnly(doc: *dom.Dom, select_id: dom.NodeId, chosen: dom.NodeId) void {
    var next = nextOption(doc, select_id, null);
    while (next) |option| : (next = nextOption(doc, select_id, option)) doc.getMut(option).?.form_state.checked = option == chosen;
    doc.markDirty();
}

/// Whether the `select` has a chosen option.
pub fn hasChosenOption(doc: *const dom.Dom, select_id: dom.NodeId) bool {
    return getOptionAt(doc, select_id, getSelectedIndex(doc, select_id) orelse return false) != null;
}

fn getOptionAt(doc: *const dom.Dom, select_id: dom.NodeId, target: usize) ?dom.NodeId {
    var option = nextOption(doc, select_id, null);
    var idx: usize = 0;
    while (option) |id| : (option = nextOption(doc, select_id, id)) {
        if (idx == target) return id;
        idx += 1;
    }
    return null;
}

/// Toggles a checkbox or selects a radio button (unchecking sibling radios with the same `name`
/// in the enclosing `<form>` or document). Returns the new `checked` state.
pub fn toggleControl(doc: *dom.Dom, id: dom.NodeId) bool {
    const n = doc.get(id) orelse return false;
    if (n.kind != .element or !std.mem.eql(u8, n.tag, "input")) return false;
    if (isDisabled(doc, id)) return isChecked(doc, id);

    const input_type = doc.getAttribute(id, "type") orelse "text";
    if (std.ascii.eqlIgnoreCase(input_type, "checkbox")) {
        const next = !isChecked(doc, id);
        setChecked(doc, id, next);
        return next;
    }
    if (std.ascii.eqlIgnoreCase(input_type, "radio")) {
        _ = uncheckRadioGroup(doc, id);
        setChecked(doc, id, true);
        return true;
    }
    return false;
}

/// A checkbox or radio change that can be taken back when its click event is cancelled. It does not
/// ask whether the control is disabled, which script can click all the same.
pub const Toggle = struct {
    node: dom.NodeId,
    was_checked: bool,
    /// Radio button that was checked in the same group before.
    group_checked: dom.NodeId = dom.none,

    pub fn apply(doc: *dom.Dom, id: dom.NodeId) Toggle {
        var self = Toggle{ .node = id, .was_checked = isChecked(doc, id) };
        const is_radio = std.ascii.eqlIgnoreCase(doc.getAttribute(id, "type") orelse "", "radio");
        if (is_radio) self.group_checked = uncheckRadioGroup(doc, id);
        setChecked(doc, id, is_radio or !self.was_checked);
        return self;
    }

    pub fn revert(self: Toggle, doc: *dom.Dom) void {
        setChecked(doc, self.node, self.was_checked);
        if (self.group_checked != dom.none) setChecked(doc, self.group_checked, true);
    }
};

/// Unchecks the other radio buttons in the group of `id` and returns the one that was checked.
fn uncheckRadioGroup(doc: *dom.Dom, id: dom.NodeId) dom.NodeId {
    var was_checked: dom.NodeId = dom.none;
    const name = doc.getAttribute(id, "name") orelse return was_checked;
    if (name.len == 0) return was_checked;
    const scope = findAncestorForm(doc, id) orelse doc.rootOfTree(id);
    uncheckRadiosInScope(doc, scope, scope, name, id, &was_checked, 0);
    return was_checked;
}

/// The form that an element which can belong to one belongs to, also through its `form` attribute.
pub fn formOwner(doc: *const dom.Dom, id: dom.NodeId) ?dom.NodeId {
    const n = doc.get(id) orelse return null;
    if (!names.isHtml(n)) return null;
    for ([_][]const u8{ "button", "fieldset", "img", "input", "object", "output", "select", "textarea" }) |tag| {
        if (std.mem.eql(u8, n.tag, tag)) break;
    } else return null;
    if (!std.mem.eql(u8, n.tag, "img") and doc.isInDocument(id)) if (doc.getAttribute(id, "form")) |wanted| {
        const form = doc.getElementByIdIn(doc.rootOfTree(id), wanted) orelse return null;
        return if (std.mem.eql(u8, doc.get(form).?.tag, "form")) form else null;
    };
    return findAncestorForm(doc, id);
}

pub fn findAncestorForm(doc: *const dom.Dom, id: dom.NodeId) ?dom.NodeId {
    var cur = id;
    var steps: usize = 0;
    while (cur != dom.none and steps <= doc.limits.max_depth) : (steps += 1) {
        const n = doc.get(cur) orelse break;
        if (n.kind == .element and std.mem.eql(u8, n.tag, "form")) return cur;
        cur = n.parent;
    }
    return null;
}

fn uncheckRadiosInScope(
    doc: *dom.Dom,
    scope: dom.NodeId,
    cur: dom.NodeId,
    name: []const u8,
    keep_id: dom.NodeId,
    was_checked: *dom.NodeId,
    depth: usize,
) void {
    if (depth > doc.limits.max_depth) return;
    const n = doc.get(cur) orelse return;
    // Radio buttons in a form never share a group with those outside it.
    if (cur != scope and n.kind == .element and std.mem.eql(u8, n.tag, "form")) return;
    if (cur != keep_id and n.kind == .element and std.mem.eql(u8, n.tag, "input")) {
        const t = doc.getAttribute(cur, "type") orelse "";
        if (std.ascii.eqlIgnoreCase(t, "radio")) {
            if (doc.getAttribute(cur, "name")) |rn| {
                if (std.mem.eql(u8, rn, name)) {
                    if (isChecked(doc, cur)) was_checked.* = cur;
                    doc.getMut(cur).?.form_state.checked = false;
                }
            }
        }
    }
    var child = n.first_child;
    while (child != dom.none) {
        const next = doc.nodes.at(child).next_sibling;
        uncheckRadiosInScope(doc, scope, child, name, keep_id, was_checked, depth + 1);
        child = next;
    }
}

pub fn buildSubmission(
    allocator: std.mem.Allocator,
    doc: *const dom.Dom,
    form_id: dom.NodeId,
    submitter_id: ?dom.NodeId,
    doc_url_raw: []const u8,
    base_href: ?[]const u8,
) !FormSubmissionRequest {
    const form_node = doc.get(form_id) orelse return error.InvalidNode;
    if (form_node.kind != .element or !std.mem.eql(u8, form_node.tag, "form")) {
        return error.InvalidNode;
    }

    const method_str = doc.getAttribute(form_id, "method") orelse "get";
    const method: FormMethod = if (std.ascii.eqlIgnoreCase(method_str, "post")) .POST else .GET;
    const action = doc.getAttribute(form_id, "action") orelse "";

    var fields: std.ArrayList(net_mod.forms.FormField) = .empty;
    var owned_vals: std.ArrayList([]u8) = .empty;
    defer {
        for (owned_vals.items) |v| allocator.free(v);
        owned_vals.deinit(allocator);
        fields.deinit(allocator);
    }

    try collectFormFields(allocator, doc, form_id, submitter_id, &fields, &owned_vals, 0);

    const doc_url = try net_mod.url.Url.parse(doc_url_raw);
    const target_url = try net_mod.url.Url.resolveWithBaseHref(&doc_url, base_href, action);

    var ref_buf: [net_mod.url.max_url_bytes]u8 = undefined;
    const ref_opt = try net_mod.url.computeReferer(&doc_url, &target_url, &ref_buf);
    const referer: ?[]u8 = if (ref_opt) |r| try allocator.dupe(u8, r) else null;
    errdefer if (referer) |r| allocator.free(r);

    var url_buf: [net_mod.url.max_url_bytes]u8 = undefined;
    switch (method) {
        .GET => {
            const get_url = try net_mod.forms.buildFormGetUrl(&doc_url, base_href, action, fields.items, &url_buf);
            const url_dup = try allocator.dupe(u8, get_url);
            errdefer allocator.free(url_dup);
            const body_dup = try allocator.dupe(u8, "");
            return .{
                .method = .GET,
                .url = url_dup,
                .body = body_dup,
                .content_type = null,
                .referer = referer,
            };
        },
        .POST => {
            const post_url = try target_url.formatHref(&url_buf);
            const url_dup = try allocator.dupe(u8, post_url);
            errdefer allocator.free(url_dup);
            const encoded = try net_mod.forms.encodeFormUrlEncodedAlloc(
                allocator,
                fields.items,
                net_mod.forms.max_form_encoded_bytes,
            );
            return .{
                .method = .POST,
                .url = url_dup,
                .body = encoded,
                .content_type = "application/x-www-form-urlencoded",
                .referer = referer,
            };
        },
    }
}

fn appendOwnedField(
    allocator: std.mem.Allocator,
    fields: *std.ArrayList(net_mod.forms.FormField),
    owned_vals: *std.ArrayList([]u8),
    name: []const u8,
    val: []u8,
) !void {
    try owned_vals.ensureUnusedCapacity(allocator, 1);
    try fields.ensureUnusedCapacity(allocator, 1);
    owned_vals.appendAssumeCapacity(val);
    fields.appendAssumeCapacity(.{ .name = name, .value = val });
}

fn collectFormFields(
    allocator: std.mem.Allocator,
    doc: *const dom.Dom,
    cur: dom.NodeId,
    submitter_id: ?dom.NodeId,
    fields: *std.ArrayList(net_mod.forms.FormField),
    owned_vals: *std.ArrayList([]u8),
    depth: usize,
) !void {
    if (depth > doc.limits.max_depth or fields.items.len >= 256) return;
    const n = doc.get(cur) orelse return;

    if (n.kind == .element and !isDisabled(doc, cur)) {
        if (doc.getAttribute(cur, "name")) |name| {
            if (name.len > 0) {
                if (std.mem.eql(u8, n.tag, "input")) {
                    const t = doc.getAttribute(cur, "type") orelse "text";
                    if (std.ascii.eqlIgnoreCase(t, "checkbox") or std.ascii.eqlIgnoreCase(t, "radio")) {
                        if (isChecked(doc, cur)) {
                            const val = try getValue(doc, allocator, cur);
                            errdefer allocator.free(val);
                            try appendOwnedField(allocator, fields, owned_vals, name, val);
                        }
                    } else if (std.ascii.eqlIgnoreCase(t, "submit")) {
                        if (submitter_id != null and submitter_id.? == cur) {
                            const val = try getValue(doc, allocator, cur);
                            errdefer allocator.free(val);
                            try appendOwnedField(allocator, fields, owned_vals, name, val);
                        }
                    } else if (!std.ascii.eqlIgnoreCase(t, "button") and !std.ascii.eqlIgnoreCase(t, "reset")) {
                        const val = try getValue(doc, allocator, cur);
                        errdefer allocator.free(val);
                        try appendOwnedField(allocator, fields, owned_vals, name, val);
                    }
                } else if (std.mem.eql(u8, n.tag, "select")) {
                    var chosen = nextChosen(doc, cur, null);
                    while (chosen) |option| : (chosen = nextChosen(doc, cur, option)) {
                        if (isDisabled(doc, option)) continue;
                        const val = try optionValue(doc, allocator, option);
                        errdefer allocator.free(val);
                        try appendOwnedField(allocator, fields, owned_vals, name, val);
                    }
                } else if (std.mem.eql(u8, n.tag, "textarea")) {
                    const val = try getValue(doc, allocator, cur);
                    errdefer allocator.free(val);
                    try appendOwnedField(allocator, fields, owned_vals, name, val);
                } else if (std.mem.eql(u8, n.tag, "button")) {
                    if (submitter_id != null and submitter_id.? == cur) {
                        const val = try getValue(doc, allocator, cur);
                        errdefer allocator.free(val);
                        try appendOwnedField(allocator, fields, owned_vals, name, val);
                    }
                }
            }
        }
    }

    var child = n.first_child;
    while (child != dom.none) {
        try collectFormFields(allocator, doc, child, submitter_id, fields, owned_vals, depth + 1);
        child = doc.nodes.at(child).next_sibling;
    }
}
