//! Choosing an option of a `select`. No list is painted, so the choice is made in one step.

const std = @import("std");
const dom_rt = @import("dom_runtime");
const input_types = @import("input_types.zig");
const input_fire = @import("input_fire.zig");

const NodeId = dom_rt.NodeId;
const Outcome = input_types.Outcome;

/// Focuses `select` and chooses option number `index`. `input` and `change` tell of it, unless that
/// option was chosen already.
pub fn chooseOption(host: anytype, select: NodeId, index: usize, origin: dom_rt.EventOrigin) anyerror!Outcome {
    var out: Outcome = .{ .target = select };
    const epoch = host.inputEpoch();
    input_fire.begin(host);
    try input_fire.finish(host, epoch, &out, choose(host, select, index, origin, &out));
    return out;
}

fn choose(host: anytype, select: NodeId, index: usize, origin: dom_rt.EventOrigin, out: *Outcome) anyerror!void {
    const doc = host.inputDom();
    _ = try input_fire.moveFocus(host, select);
    // A listener may have moved the focus or disabled the control.
    if (doc.activeElement() != select or doc.isElementDisabled(select)) return;
    out.hit = true;
    if (dom_rt.forms.getSelectedIndex(doc, select) == index) return;
    if (!dom_rt.forms.setSelectedIndex(doc, select, index)) return;
    try host.inputMutated();
    try input_fire.fireValueEvent(host, select, "input", origin);
    try input_fire.fireValueEvent(host, select, "change", origin);
}
