const std = @import("std");
const dom_rt = @import("dom_runtime");
const input_types = @import("input_types.zig");

const Dom = dom_rt.Dom;
const NodeId = dom_rt.NodeId;
const Event = dom_rt.Event;
const Origin = dom_rt.EventOrigin;
const Outcome = input_types.Outcome;

/// Dispatches one event. Returns `error.InputDocumentReplaced` when a listener replaced the
/// document, because the remaining events of the gesture then have no valid target. The public
/// dispatch functions turn that error into `Outcome.navigated`.
pub fn fire(host: anytype, target: NodeId, event: *Event) anyerror!bool {
    const epoch = host.inputEpoch();
    const not_prevented = try host.inputDispatcher().dispatch(host.inputDom(), target, event);
    try host.inputSettle();
    if (host.inputEpoch() != epoch) return error.InputDocumentReplaced;
    return not_prevented;
}

pub fn firePointer(
    host: anytype,
    target: NodeId,
    type_name: []const u8,
    data: dom_rt.PointerData,
    origin: Origin,
) anyerror!bool {
    var ev = Event{
        .type_name = type_name,
        .composed = true,
        .payload = .{ .pointer = data },
        .is_trusted = true,
        .origin = origin,
    };
    return fire(host, target, &ev);
}

/// Fires a non-cancelable `input` or `change` event without extra data at `target`.
pub fn fireValueEvent(host: anytype, target: NodeId, type_name: []const u8, origin: Origin) anyerror!void {
    if (!host.inputDom().isConnected(target)) return;
    var ev = Event{
        .type_name = type_name,
        .bubbles = !std.mem.eql(u8, type_name, "scroll"),
        .cancelable = false,
        .composed = std.mem.eql(u8, type_name, "input"),
        .is_trusted = true,
        .origin = origin,
    };
    _ = try fire(host, target, &ev);
}

/// Moves focus to `target`, or clears it when `target` is null, firing the focus events. An element
/// without a visible box cannot take the focus, also when a listener hides it on the way.
pub fn moveFocus(host: anytype, target: ?NodeId) anyerror!bool {
    const doc = host.inputDom();
    const epoch = host.inputEpoch();
    const Host = @TypeOf(host);
    const visibility = Dom.Visibility{
        .ctx = &host,
        .ask = struct {
            fn ask(ctx: *const anyopaque, id: NodeId) anyerror!bool {
                return @as(*const Host, @ptrCast(@alignCast(ctx))).inputIsVisible(id);
            }
        }.ask,
    };
    const moved = if (target) |id|
        try doc.focusVisibleWithEvents(id, host.inputDispatcher(), visibility)
    else
        try doc.blurWithEvents(host.inputDispatcher());
    try host.inputSettle();
    if (host.inputEpoch() != epoch) return error.InputDocumentReplaced;
    return moved;
}

/// Fires the events about selections that changed, as browsers do with each frame. Those that a
/// listener causes wait for the next one, so that it cannot go on forever.
pub fn fireTextEvents(host: anytype) anyerror!void {
    const doc = host.inputDom();
    var left = doc.text_events.items.len;
    while (left > 0) : (left -= 1) {
        const pending = dom_rt.text_edit.nextEvent(doc) orelse return;
        try fireValueEvent(host, pending.field, pending.kind.typeName(), pending.origin);
    }
}

/// Before one event of input is handled; `finish` follows it.
pub fn begin(host: anytype) void {
    host.inputDom().handling_input = true;
}

pub fn finish(host: anytype, epoch: u64, out: *Outcome, result: anyerror!void) anyerror!void {
    host.inputDom().handling_input = false;
    result catch |err| switch (err) {
        error.InputDocumentReplaced => {},
        else => return err,
    };
    if (host.inputEpoch() != epoch) out.navigated = true;
}
