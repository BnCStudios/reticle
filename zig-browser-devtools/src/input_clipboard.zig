const std = @import("std");
const dom_rt = @import("dom_runtime");
const input_types = @import("input_types.zig");
const input_targets = @import("input_targets.zig");
const input_fire = @import("input_fire.zig");
const input_edit = @import("input_edit.zig");
const input_commands = @import("input_commands.zig");

const text_edit = dom_rt.text_edit;
const NodeId = dom_rt.NodeId;
const none = dom_rt.none;
const Event = dom_rt.Event;
const Origin = dom_rt.EventOrigin;
const Outcome = input_types.Outcome;
const isTextEditable = input_targets.isTextEditable;
const isTextField = input_targets.isTextField;

pub const Action = enum { copy, cut, paste };

/// Copies, cuts or pastes at the element with the focus. The page hears of it first and may do
/// something else instead. The text itself goes through the host, which knows who asks.
pub fn run(host: anytype, action: Action, origin: Origin, out: *Outcome) anyerror!void {
    const doc = host.inputDom();
    const target = input_targets.keyTarget(doc);
    if (target == none) return;
    // Nobody gets a password out of its field.
    if (action != .paste and input_commands.isMasked(doc, target)) return;

    var data = dom_rt.ClipboardData{ .allocator = doc.allocator, .writable = action != .paste };
    defer data.deinit();
    if (action == .paste) {
        if (try host.inputClipboardRead(doc.allocator, origin)) |text| {
            defer doc.allocator.free(text);
            try data.set(text);
        }
    }
    var ev = Event{
        .type_name = @tagName(action),
        .composed = true,
        .payload = .{ .clipboard = &data },
        .is_trusted = true,
        .origin = origin,
    };
    const allowed = try input_fire.fire(host, target, &ev);
    if (!allowed) {
        out.default_prevented = true;
        if (action != .paste and data.text.items.len > 0) _ = try store(host, data.text.items, origin);
        return;
    }
    if (doc.activeElement() != target or !isTextField(doc, target)) return;
    if (action == .paste) {
        if (isTextEditable(doc, target)) try input_edit.insertInto(host, target, data.text.items, "insertFromPaste", .single, origin, out);
        return;
    }
    if (input_commands.isMasked(doc, target)) return;
    if (!try copySelection(host, target, origin)) return;
    if (action == .cut) try cutSelection(host, target, origin, out);
}

fn copySelection(host: anytype, field: NodeId, origin: Origin) anyerror!bool {
    const doc = host.inputDom();
    const value = try dom_rt.forms.getValue(doc, doc.allocator, field);
    defer doc.allocator.free(value);
    const text = text_edit.selectionIn(doc, field, value).slice(value);
    return text.len > 0 and try store(host, text, origin);
}

/// Returns false when the clipboard did not take the text.
fn store(host: anytype, text: []const u8, origin: Origin) anyerror!bool {
    host.inputClipboardWrite(text, origin) catch |err| switch (err) {
        error.ClipboardUnavailable => return false,
        else => return err,
    };
    return true;
}

fn cutSelection(host: anytype, field: NodeId, origin: Origin, out: *Outcome) anyerror!void {
    const doc = host.inputDom();
    if (!isTextEditable(doc, field)) return;
    if (!try input_edit.fireBeforeInput(host, field, null, "deleteByCut", origin)) {
        out.default_prevented = true;
        return;
    }
    if (doc.activeElement() != field or !isTextEditable(doc, field)) return;
    const value = try dom_rt.forms.getValue(doc, doc.allocator, field);
    defer doc.allocator.free(value);
    const range = text_edit.selectionIn(doc, field, value).whole(value);
    if (range.isEmpty()) return;
    try text_edit.replace(doc, field, value, range, "", .single, origin);
    try input_edit.reportEdit(host, field, null, "deleteByCut", origin);
}
