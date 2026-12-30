//! Whether people can use a control: HTML, "actually disabled".

const std = @import("std");
const css_mod = @import("css");
const html_mod = @import("html");

const Document = html_mod.Document;
const NodeId = html_mod.tree.NodeId;
const none = html_mod.tree.none;

pub fn abilityOf(doc: *const Document, id: NodeId, legends: *css_mod.Ability.Legends) !css_mod.Ability {
    return css_mod.Ability.inPass(Controls{ .doc = doc }, id, legends);
}

const Controls = struct {
    doc: *const Document,

    pub fn tagOf(self: Controls, id: NodeId) []const u8 {
        const n = self.doc.get(id);
        return if (n.namespace == .html) n.tag else "";
    }

    pub fn marked(self: Controls, id: NodeId) bool {
        for (self.doc.get(id).attrs) |attr| if (std.mem.eql(u8, attr.name, "disabled")) return true;
        return false;
    }

    pub fn parent(self: Controls, id: NodeId) ?NodeId {
        const other = self.doc.get(id).parent;
        return if (other == none) null else other;
    }

    pub fn first(self: Controls, id: NodeId) ?NodeId {
        const other = self.doc.get(id).first_child;
        return if (other == none) null else other;
    }

    pub fn next(self: Controls, id: NodeId) ?NodeId {
        const other = self.doc.get(id).next_sibling;
        return if (other == none) null else other;
    }
};
