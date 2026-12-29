//! `<script>` elements that may have to run because of a change of the tree, and what HTML has them
//! remember for that. With them, in their order, the `<iframe>` elements that were inserted, as a script
//! sees the windows of those before it. Running them is for the host.

const std = @import("std");
const dom = @import("dom.zig");
const otherView = @import("frame_documents.zig").otherView;
const names = @import("names.zig");
const node_mod = @import("node.zig");

const Dom = dom.Dom;
const Node = node_mod.Node;
const NodeId = node_mod.NodeId;
const none = node_mod.none;

/// HTML, "script processing model".
pub const ScriptState = struct {
    /// "Already started".
    is_started: bool = false,
    /// Set from the parser of the document until it comes to the end of the element.
    is_parsed: bool = false,
    /// The opposite of "force async".
    is_ordered: bool = false,
    is_noted: bool = false,
    next: NodeId = none,
};

pub fn isScript(n: *const Node) bool {
    return n.kind == .element and std.mem.eql(u8, n.tag, "script") and (names.isHtml(n) or std.mem.eql(u8, n.namespace, names.svg));
}

/// Called for the nodes that the parser of the document makes.
pub fn noteParsed(n: *Node) void {
    if (isScript(n)) n.script = .{ .is_parsed = true, .is_ordered = true };
}

/// Called for the nodes that markup from script makes, where scripts never run.
pub fn notePasted(n: *Node) void {
    if (isScript(n)) n.script.is_started = true;
}

/// Notes a script that was put into a tree, or whose children or address changed. It cannot fail:
/// the list runs through the nodes.
pub fn noteChange(self: *Dom, id: NodeId) void {
    const n = self.getMut(id) orelse return;
    if (n.script.is_noted or n.script.is_started or n.script.is_parsed or !isScript(n)) return;
    enlist(self, id);
}

/// Notes an `<iframe>` that was put into a tree.
pub fn noteFrame(self: *Dom, id: NodeId) void {
    if (!self.nodes.at(id).script.is_noted) enlist(self, id);
}

fn enlist(self: *Dom, id: NodeId) void {
    self.nodes.at(id).script.is_noted = true;
    if (self.getMut(self.last_changed_script)) |last| last.script.next = id else self.first_changed_script = id;
    self.last_changed_script = id;
}

/// The next script that may have to run, or `<iframe>` that was inserted, in the order of the changes. It may be in no document.
pub fn takeChangedScript(self: *Dom) ?NodeId {
    while (true) {
        const id = self.first_changed_script;
        const n = self.getMut(id) orelse return null;
        self.first_changed_script = n.script.next;
        if (n.script.next == none) self.last_changed_script = none;
        n.script.next = none;
        n.script.is_noted = false;
        // It went to another window meanwhile.
        enlist(otherView(self, id) orelse return id, id);
    }
}
