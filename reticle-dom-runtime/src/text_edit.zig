//! What a text field keeps besides its value: the selection, how far its text is scrolled, and the
//! edits that can be undone. The caret is an empty selection.

const std = @import("std");
const dom = @import("dom.zig");
const events = @import("events.zig");
const forms = @import("forms.zig");
const text_units = @import("text_units.zig");

const Allocator = std.mem.Allocator;
const Dom = dom.Dom;
const NodeId = dom.NodeId;
const InputType = @import("input_value.zig").Type;
const utf16Length = text_units.utf16Length;

/// In UTF-16 units of the value.
pub const Selection = struct {
    start: u32 = 0,
    end: u32 = 0,
    /// The end that moves is `start`. A caret keeps this too, because scripts can ask for it.
    backward: bool = false,
    /// Where a line wraps, the caret is at its end and not at the start of the next line.
    upstream: bool = false,

    pub fn caret(offset: u32) Selection {
        return .{ .start = offset, .end = offset };
    }

    /// The selection from where it was started to where it was taken.
    pub fn between(from: u32, to: u32) Selection {
        return .{ .start = @min(from, to), .end = @max(from, to), .backward = to < from };
    }

    pub fn isEmpty(self: Selection) bool {
        return self.start == self.end;
    }

    /// The end that stays when the other one moves.
    pub fn anchor(self: Selection) u32 {
        return if (self.backward) self.end else self.start;
    }

    pub fn focus(self: Selection) u32 {
        return if (self.backward) self.start else self.end;
    }

    fn within(self: Selection, len: u32) Selection {
        if (self.end <= len) return self;
        return .{ .start = @min(self.start, len), .end = len, .backward = self.backward };
    }

    fn sameRange(self: Selection, other: Selection) bool {
        return self.start == other.start and self.end == other.end and self.backward == other.backward;
    }

    /// What an edit works on. As in Chrome, an end inside a surrogate pair counts as after it.
    pub fn whole(self: Selection, value: []const u8) Selection {
        var out = self;
        out.start = length(value[0..text_units.caretOffset(value, self.start)]);
        out.end = length(value[0..text_units.caretOffset(value, self.end)]);
        return out;
    }

    /// The selected bytes of `value`.
    pub fn slice(self: Selection, value: []const u8) []const u8 {
        return value[text_units.caretOffset(value, self.start)..text_units.caretOffset(value, self.end)];
    }
};

/// What made an edit, which decides whether it is undone together with the one before it.
pub const EditKind = enum { typing, delete_backward, delete_forward, single };

/// One stretch of the value that was replaced by another, in one or more edits.
const Step = struct {
    /// In bytes of the value.
    start: usize,
    removed: []u8,
    inserted: []u8,
    before: Selection,
    after: Selection,
    kind: EditKind,

    fn deinit(self: *Step, allocator: Allocator) void {
        allocator.free(self.removed);
        allocator.free(self.inserted);
    }

    fn size(self: *const Step) usize {
        return self.removed.len + self.inserted.len;
    }

    fn insertedEnd(self: *const Step) usize {
        return self.start + self.inserted.len;
    }

    /// Takes in an edit that touches what this step inserted.
    fn join(self: *Step, allocator: Allocator, edit: Edit) Allocator.Error!void {
        const edit_end = edit.start + edit.removed.len;
        const before = self.start -| edit.start;
        const after = edit_end -| self.insertedEnd();
        const kept_start = self.inserted[0..edit.start -| self.start];
        const kept_end = self.inserted[@min(self.inserted.len, edit_end -| self.start)..];
        const removed = try std.mem.concat(allocator, u8, &.{ edit.removed[0..before], self.removed, edit.removed[edit.removed.len - after ..] });
        errdefer allocator.free(removed);
        const inserted = try std.mem.concat(allocator, u8, &.{ kept_start, edit.inserted, kept_end });
        self.deinit(allocator);
        self.removed = removed;
        self.inserted = inserted;
        self.start = @min(self.start, edit.start);
        self.after = edit.after;
        self.kind = edit.kind;
    }
};

pub const History = struct {
    pub const max_steps = 1000;
    pub const max_bytes = 4 * 1024 * 1024;

    steps: std.ArrayList(Step) = .empty,
    /// How many of the steps are in the value now; the others were undone.
    applied: usize = 0,
    bytes: usize = 0,
    /// Whether the next edit may join the last step.
    open: bool = false,

    fn deinit(self: *History, allocator: Allocator) void {
        for (self.steps.items) |*step| step.deinit(allocator);
        self.steps.deinit(allocator);
        self.* = .{};
    }

    /// Whether an edit that joined a step is the last one in it. Chrome ends a step where its own caret
    /// goes from one line's node to another's: after the first character of a line at the end of the
    /// text, and after deleting to or from the edge of a line.
    fn ends(value: []const u8, edit: Edit) bool {
        const end = edit.start + edit.removed.len;
        const at_line_start = edit.start > 0 and value[edit.start - 1] == '\n';
        return switch (edit.kind) {
            .single => true,
            .typing => at_line_start and end == value.len and !std.mem.eql(u8, edit.inserted, "\n"),
            .delete_backward => at_line_start or std.mem.endsWith(u8, edit.removed, "\n"),
            .delete_forward => std.mem.startsWith(u8, edit.removed, "\n") or (end < value.len and value[end] == '\n'),
        };
    }

    /// Chrome keeps Backspace after typing apart, but not typing after Backspace.
    fn joins(self: *const History, edit: Edit) bool {
        if (!self.open or self.applied == 0) return false;
        const last = &self.steps.items[self.applied - 1];
        const together = switch (edit.kind) {
            .single => false,
            .typing, .delete_forward => last.kind != .single,
            .delete_backward => last.kind == .delete_backward,
        };
        return together and edit.start <= last.insertedEnd() and edit.start + edit.removed.len >= last.start;
    }

    /// `value` is the one before the edit.
    fn add(self: *History, allocator: Allocator, value: []const u8, edit: Edit) Allocator.Error!void {
        for (self.steps.items[self.applied..]) |*undone| {
            self.bytes -= undone.size();
            undone.deinit(allocator);
        }
        self.steps.shrinkRetainingCapacity(self.applied);

        const joined = self.joins(edit);
        if (joined) {
            const last = &self.steps.items[self.applied - 1];
            const size = last.size();
            try last.join(allocator, edit);
            self.bytes = self.bytes - size + last.size();
        } else {
            try self.steps.ensureUnusedCapacity(allocator, 1);
            const removed = try allocator.dupe(u8, edit.removed);
            errdefer allocator.free(removed);
            const inserted = try allocator.dupe(u8, edit.inserted);
            self.steps.appendAssumeCapacity(.{
                .start = edit.start,
                .removed = removed,
                .inserted = inserted,
                .before = edit.before,
                .after = edit.after,
                .kind = edit.kind,
            });
            self.applied += 1;
            self.bytes += edit.removed.len + edit.inserted.len;
        }
        self.open = !(joined and ends(value, edit));

        var dropped: usize = 0;
        while (self.applied - dropped > max_steps or self.bytes > max_bytes) : (dropped += 1) {
            const oldest = &self.steps.items[dropped];
            self.bytes -= oldest.size();
            oldest.deinit(allocator);
        }
        if (dropped > 0) {
            self.steps.replaceRangeAssumeCapacity(0, dropped, &.{});
            self.applied -= dropped;
        }
    }
};

const Edit = struct {
    start: usize,
    removed: []const u8,
    inserted: []const u8,
    before: Selection,
    after: Selection,
    kind: EditKind,
};

/// The part of a control's state that this file looks after.
pub const TextState = struct {
    selection: Selection = .{},
    scroll: [2]f32 = .{ 0, 0 },
    /// The scrolling that `scroll` events have told of.
    scroll_told: [2]f32 = .{ 0, 0 },
    /// The next layout scrolls the caret into view.
    reveal: bool = false,
    history: ?*History = null,

    pub fn deinit(self: *TextState, allocator: Allocator) void {
        self.dropHistory(allocator);
    }

    fn dropHistory(self: *TextState, allocator: Allocator) void {
        const history = self.history orelse return;
        history.deinit(allocator);
        allocator.destroy(history);
        self.history = null;
    }

    fn endStep(self: *TextState) void {
        if (self.history) |history| history.open = false;
    }
};

/// In the order in which one frame fires them.
pub const EventKind = enum {
    scroll,
    /// `select` that a script or Tab caused while input was handled.
    input_select,
    selection_change,
    /// `select` that a script caused at any other time.
    script_select,

    pub fn typeName(self: EventKind) []const u8 {
        return switch (self) {
            .input_select, .script_select => "select",
            .selection_change => "selectionchange",
            .scroll => "scroll",
        };
    }
};

/// An event about a selection or scrolling that has changed already. Browsers fire these later, once for all
/// changes until then.
pub const PendingEvent = struct {
    field: NodeId,
    kind: EventKind,
    origin: events.EventOrigin,
    /// In a `Batch`, and no longer among those that a new change joins.
    in_batch: bool = false,
};

/// More `select` events than this wait only once for each field.
const max_waiting = 256;

/// Has an event fired later, unless it is waiting already. Each `select` is one of its own. What a
/// listener causes while a batch is fired comes after that batch, also when the batch has the same event.
pub fn announce(doc: *Dom, field: NodeId, kind: EventKind, origin: events.EventOrigin) Allocator.Error!void {
    const joins = kind == .selection_change or kind == .scroll or doc.text_events.items.len >= max_waiting;
    if (joins) for (doc.text_events.items) |*pending| {
        if (pending.in_batch or pending.field != field or pending.kind != kind) continue;
        if (origin != .none) pending.origin = origin;
        return;
    };
    try doc.text_events.append(doc.allocator, .{ .field = field, .kind = kind, .origin = origin });
}

/// What one task fires: the events that wait when it begins. They stay in the list of the document until
/// their turn, which keeps their fields.
pub const Batch = struct {
    doc: *Dom,
    kind: ?EventKind,

    /// Of one kind, or of all.
    pub fn begin(doc: *Dom, kind: ?EventKind) Batch {
        const batch: Batch = .{ .doc = doc, .kind = kind };
        for (doc.text_events.items) |*pending| {
            if (batch.takes(pending.kind)) pending.in_batch = true;
        }
        return batch;
    }

    fn takes(self: Batch, kind: EventKind) bool {
        return self.kind == null or self.kind == kind;
    }

    /// Takes the event that is to be fired next.
    pub fn next(self: Batch) ?PendingEvent {
        const waiting = self.doc.text_events.items;
        var first: ?usize = null;
        for (waiting, 0..) |pending, i| {
            if (!pending.in_batch or !self.takes(pending.kind)) continue;
            if (first == null or @backingInt(pending.kind) < @backingInt(waiting[first.?].kind)) first = i;
        }
        return self.doc.text_events.orderedRemove(first orelse return null);
    }
};

fn isTag(doc: *const Dom, id: NodeId, tag: []const u8) bool {
    const n = doc.get(id) orelse return false;
    return n.kind == .element and std.ascii.eqlIgnoreCase(n.tag, tag);
}

pub fn isTextInput(doc: *const Dom, id: NodeId) bool {
    return (InputType.of(doc, id) orelse return false).isText();
}

/// Whether `id` shows text in which a caret can be, which read-only fields do too.
pub fn isTextField(doc: *const Dom, id: NodeId) bool {
    return isTag(doc, id, "textarea") or isTextInput(doc, id);
}

/// Whether scripts may see and set the selection of the field.
pub fn hasSelectionApi(doc: *const Dom, id: NodeId) bool {
    if (InputType.of(doc, id)) |kind| return kind.hasSelectionApi();
    return isTag(doc, id, "textarea");
}

/// The selection of a field whose value is `value`.
pub fn selectionIn(doc: *const Dom, field: NodeId, value: []const u8) Selection {
    const n = doc.get(field) orelse return .{};
    return n.form_state.text.selection.within(length(value));
}

fn length(value: []const u8) u32 {
    return std.math.lossyCast(u32, utf16Length(value));
}

/// Selects `wanted` as far as `value` reaches. Returns whether that is a change, of which
/// `selectionchange` then tells.
pub fn select(doc: *Dom, field: NodeId, value: []const u8, wanted: Selection, origin: events.EventOrigin) Allocator.Error!bool {
    const n = doc.getMut(field) orelse return false;
    // Not cut off at the end of the value, which `setRangeText` may just have made shorter.
    const before = n.form_state.text.selection;
    const after = wanted.within(length(value));
    if (std.meta.eql(before, after)) return false;
    const moved = !before.sameRange(after);
    if (moved) try announce(doc, field, .selection_change, origin);
    n.form_state.text.selection = after;
    n.form_state.text.endStep();
    doc.text_state_generation +%= 1;
    return moved;
}

/// As `select`, for a script, which `select` tells about as well.
pub fn selectFromScript(doc: *Dom, field: NodeId, value: []const u8, wanted: Selection) Allocator.Error!void {
    if (try select(doc, field, value, wanted, .none)) try announce(doc, field, if (doc.handling_input) .input_select else .script_select, .none);
}

/// Follows a value that a script set: the caret goes to its end, and nothing can be undone.
pub fn valueSet(doc: *Dom, field: NodeId, value: []const u8) Allocator.Error!void {
    if (!isTextField(doc, field)) return;
    const end: Selection = .caret(length(value));
    const text = &doc.getMut(field).?.form_state.text;
    // In the field that has the document's selection, a new text takes the place of the selected one. In
    // a field that is now empty only a caret that was elsewhere moves.
    if ((doc.selection_field == field and value.len > 0) or !text.selection.sameRange(end)) try announce(doc, field, .selection_change, .none);
    text.selection = end;
    text.dropHistory(doc.allocator);
}

/// Follows a value that a script set without moving the selection.
pub fn forgetEdits(doc: *Dom, field: NodeId) void {
    if (doc.getMut(field)) |n| n.form_state.text.dropHistory(doc.allocator);
}

/// Follows a new default value that the field shows.
pub fn defaultValueSet(doc: *Dom, field: NodeId) void {
    if (doc.getMut(field)) |n| n.form_state.text.selection = .{};
}

/// Follows a new type of an `input`, which now shows `value`.
pub fn fieldTypeChanged(doc: *Dom, field: NodeId, value: []const u8, changed: bool, had_selection_api: bool) Allocator.Error!void {
    const text = &(doc.getMut(field) orelse return).form_state.text;
    text.dropHistory(doc.allocator);
    const before = text.selection;
    if (changed) {
        text.selection = .caret(length(value));
    } else if (!had_selection_api and hasSelectionApi(doc, field)) {
        text.selection = .{};
    }
    // In the field with the focus the selection is made anew, even where it was.
    const tells = doc.activeElement() == field or (doc.selection_field == field and !before.sameRange(text.selection));
    if (tells) try announce(doc, field, .selection_change, .none);
}

/// Replaces the text `range` selects and puts the caret after `inserted`.
pub fn replace(
    doc: *Dom,
    field: NodeId,
    value: []const u8,
    range: Selection,
    inserted: []const u8,
    kind: EditKind,
    origin: events.EventOrigin,
) !void {
    const allocator = doc.allocator;
    const removed = range.slice(value);
    const start = text_units.caretOffset(value, range.start);
    const next = try std.mem.concat(allocator, u8, &.{ value[0..start], inserted, value[start + removed.len ..] });
    defer allocator.free(next);
    const before = selectionIn(doc, field, value);
    const after: Selection = .caret(length(value[0..start]) +| length(inserted));
    if (!before.sameRange(after)) try announce(doc, field, .selection_change, origin);
    try forms.editValue(doc, field, next);

    const text = &doc.getMut(field).?.form_state.text;
    text.selection = after;
    record(text, allocator, value, .{
        .start = start,
        .removed = removed,
        .inserted = inserted,
        .before = before,
        .after = after,
        .kind = kind,
    }) catch text.dropHistory(allocator);
}

/// Puts `next` in place of the whole text, for a button or a key of the field. That cannot be undone.
pub fn replaceAll(doc: *Dom, field: NodeId, next: []const u8, origin: events.EventOrigin) !void {
    const after: Selection = .caret(length(next));
    // Chrome tells of the caret in a new text, wherever it was, and not of the one in an empty field.
    if (next.len > 0) try announce(doc, field, .selection_change, origin);
    try forms.editValue(doc, field, next);
    const text = &doc.getMut(field).?.form_state.text;
    text.selection = after;
    text.dropHistory(doc.allocator);
}

fn record(text: *TextState, allocator: Allocator, value: []const u8, edit: Edit) Allocator.Error!void {
    const history = text.history orelse blk: {
        const new = try allocator.create(History);
        new.* = .{};
        text.history = new;
        break :blk new;
    };
    try history.add(allocator, value, edit);
}

pub fn canUndo(doc: *const Dom, field: NodeId) bool {
    const n = doc.get(field) orelse return false;
    const history = n.form_state.text.history orelse return false;
    return history.applied > 0;
}

pub fn canRedo(doc: *const Dom, field: NodeId) bool {
    const n = doc.get(field) orelse return false;
    const history = n.form_state.text.history orelse return false;
    return history.applied < history.steps.items.len;
}

/// Takes the last step back, or does the last one taken back again. Returns false when there is
/// none.
pub fn undo(doc: *Dom, field: NodeId, value: []const u8, again: bool, origin: events.EventOrigin) !bool {
    if (!(if (again) canRedo(doc, field) else canUndo(doc, field))) return false;
    const allocator = doc.allocator;
    const history = doc.get(field).?.form_state.text.history.?;
    const step = &history.steps.items[if (again) history.applied else history.applied - 1];
    const old = if (again) step.removed else step.inserted;
    const new = if (again) step.inserted else step.removed;
    if (step.start > value.len or !std.mem.startsWith(u8, value[step.start..], old)) {
        doc.getMut(field).?.form_state.text.dropHistory(allocator);
        return false;
    }
    const next = try std.mem.concat(allocator, u8, &.{ value[0..step.start], new, value[step.start + old.len ..] });
    defer allocator.free(next);
    const after = if (again) step.after else step.before;
    if (!selectionIn(doc, field, value).sameRange(after)) try announce(doc, field, .selection_change, origin);
    try forms.editValue(doc, field, next);
    if (again) history.applied += 1 else history.applied -= 1;
    history.open = false;
    doc.getMut(field).?.form_state.text.selection = after;
    return true;
}

/// Ends the current step, so that later typing is undone on its own.
pub fn endStep(doc: *Dom, field: NodeId) void {
    if (doc.getMut(field)) |n| n.form_state.text.endStep();
}

/// Follows the focus to a field, which takes the selection of the document into it.
pub fn focused(doc: *Dom, field: NodeId) Allocator.Error!void {
    if (doc.selection_field == field or !isTextField(doc, field)) return;
    try announce(doc, field, .selection_change, .none);
    doc.selection_field = field;
}

/// Follows a field that loses the focus. One of a single line shows its start again.
pub fn unfocused(doc: *Dom, field: NodeId) void {
    doc.reported_control = dom.none;
    if (isTextInput(doc, field)) scrollTo(doc, field, .{ 0, 0 });
}

/// Follows a press that puts the selection of the document outside of any field.
pub fn left(doc: *Dom, origin: events.EventOrigin) Allocator.Error!void {
    if (doc.selection_field == dom.none) return;
    try announce(doc, doc.root, .selection_change, origin);
    doc.selection_field = dom.none;
}

/// Scrolls the text of a field with the next layout, as far as it goes.
pub fn scrollTo(doc: *Dom, field: NodeId, to: [2]?f32) void {
    const n = doc.getMut(field) orelse return;
    for (&n.form_state.text.scroll, to) |*now, wanted| now.* = wanted orelse now.*;
    doc.text_state_generation +%= 1;
}

/// Scrolls the text of a field down by `distance` with the next layout, as far as it goes.
pub fn scrollBy(doc: *Dom, field: NodeId, distance: f32) void {
    const n = doc.getMut(field) orelse return;
    n.form_state.text.scroll[1] += distance;
    doc.text_state_generation +%= 1;
}

/// Has the next layout scroll the caret into view.
pub fn reveal(doc: *Dom, field: NodeId) void {
    const n = doc.getMut(field) orelse return;
    n.form_state.text.reveal = true;
    doc.text_state_generation +%= 1;
}
