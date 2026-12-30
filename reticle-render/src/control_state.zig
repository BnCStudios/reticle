//! Whether people can use a control: HTML, "actually disabled".

const std = @import("std");
const css_mod = @import("css");
const html_mod = @import("html");

const Document = html_mod.Document;
const Node = html_mod.tree.Node;
const NodeId = html_mod.tree.NodeId;
const none = html_mod.tree.none;

pub fn abilityOf(doc: *const Document, id: NodeId) css_mod.Ability {
    const n = doc.get(id);
    if (n.namespace != .html or n.tag.len < 5 or n.tag.len > 8) return .none;
    const Kind = enum { button, input, select, textarea, fieldset, option, optgroup };
    const kind = std.meta.stringToEnum(Kind, n.tag) orelse return .none;
    const is_disabled = isMarked(n) or switch (kind) {
        .option => n.parent != none and isTag(doc.get(n.parent), "optgroup") and isMarked(doc.get(n.parent)),
        .optgroup => false,
        else => isInDisabledFieldset(doc, id),
    };
    return if (is_disabled) .disabled else .enabled;
}

fn isMarked(n: *const Node) bool {
    for (n.attrs) |attr| if (std.mem.eql(u8, attr.name, "disabled")) return true;
    return false;
}

/// What is in the first `legend` of the `fieldset` stays usable.
fn isInDisabledFieldset(doc: *const Document, id: NodeId) bool {
    var below = id;
    while (doc.get(below).parent != none) {
        const above = doc.get(below).parent;
        const n = doc.get(above);
        if (isTag(n, "fieldset") and isMarked(n) and below != firstLegend(doc, n)) return true;
        below = above;
    }
    return false;
}

fn firstLegend(doc: *const Document, fieldset: *const Node) NodeId {
    var child = fieldset.first_child;
    while (child != none and !isTag(doc.get(child), "legend")) child = doc.get(child).next_sibling;
    return child;
}

fn isTag(n: *const Node, tag: []const u8) bool {
    return n.kind == .element and std.mem.eql(u8, n.tag, tag);
}
