//! What a form sends, with the say of its `formdata` listeners: HTML, "constructing the entry list".

const std = @import("std");
const dom_runtime_mod = @import("dom_runtime");
const Bridge = @import("../bridge.zig").Bridge;
const event_object = @import("event_object.zig");
const form_data = @import("../fetch/form_data.zig");
const forms_mod = @import("../forms.zig");

const NodeId = dom_runtime_mod.NodeId;

/// Whether listeners are just hearing the event of this name of a form, or of one of its controls.
pub fn isTelling(self: *Bridge, form: NodeId, type_name: []const u8) bool {
    var active = self.shared.active_event;
    while (active) |known| : (active = known.outer) {
        const event = known.event;
        if (!event.is_trusted or !std.mem.eql(u8, event.type_name, type_name)) continue;
        if (event.target == form or dom_runtime_mod.forms.formOwner(self.dom, event.target) == form) return true;
    }
    return false;
}

/// The entries of the form, which the caller frees. Null while its listeners hear of them already.
pub fn construct(self: *Bridge, form: NodeId, submitter: ?NodeId, charset: []const u8) !?[]forms_mod.FormFieldEntry {
    if (isTelling(self, form, "formdata")) return null;
    const vm = &self.js.inner;
    if (vm.isRunning()) try vm.chargeElements(self.dom.nodes.count);
    const entries = try forms_mod.collectFormEntries(self.allocator, self.dom, form, submitter, charset);
    // An isolated world has no `FormData`.
    const host = if (self.fetch_host) |*known| known else return entries;
    if (host.form_data_proto == null) return entries;
    defer forms_mod.freeEntries(self.allocator, entries);

    const before = self.enter();
    defer self.leave(before);
    const data = try form_data.make(host, entries);
    const obj = try event_object.newOf(self, .FormDataEvent);
    try event_object.stateOf(obj).setField(vm, "formData", data);
    const held = .{ obj, data };
    const hold = vm.hold(&held);
    vm.holds = &hold;
    defer vm.holds = hold.outer;
    var event: dom_runtime_mod.Event = .{ .type_name = "formdata", .bubbles = true, .cancelable = false, .is_trusted = true, .script_object = obj };
    _ = try self.events.dispatch(self.dom, form, &event);
    return try form_data.entriesOf(self.allocator, data);
}
