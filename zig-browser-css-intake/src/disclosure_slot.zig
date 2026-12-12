//! Passive HTML details slot ownership. The DOM/selector source is never
//! pruned: a closed, user-agent content slot cannot supply used layout or
//! paint. This contract requires a complete native tree and no applicable
//! author ::details-content support or a resumable interaction.
const std = @import("std");
const dom = @import("dom");
const input = @import("indexed_source.zig");

pub const Owner = struct { summary: u16, open: bool };
const Pending = struct { summary: ?u16 = null, open: bool };
pub const Proof = struct {
    owners: []const ?Owner,
    pub fn isPrimary(self: Proof, node: dom.Node, index: usize) bool {
        const p = node.parent orelse return false;
        if (p >= self.owners.len) return false;
        const own = self.owners[p] orelse return false;
        return own.summary == index;
    }
    pub fn suppressOrdinaryChild(self: Proof, node: dom.Node, index: usize) bool {
        const p = node.parent orelse return false;
        if (p >= self.owners.len) return false;
        const own = self.owners[p] orelse return false;
        return !own.open and own.summary != index;
    }
};

pub fn prepare(a: std.mem.Allocator, doc: dom.Document, indexes: []const input.NodeInfo) !Proof {
    if (indexes.len != doc.nodes.len or doc.nodes.len > std.math.maxInt(u16)) return error.UnprovedDetailsContentSlots;
    var maybe_details = false;
    for (doc.nodes) |row| if (row.kind == .element and dom.eq(row.value, "details")) {
        maybe_details = true;
        break;
    };
    if (!maybe_details) return .{ .owners = try a.alloc(?Owner, 0) };
    const pending = try a.alloc(?Pending, doc.nodes.len);
    defer a.free(pending);
    @memset(pending, null);
    for (doc.nodes, 0..) |node, i| {
        if (node.kind != .element) continue;
        if (dom.eq(node.value, "details")) {
            // Actual passive HTML only. The bounded source renderer cannot
            // invent SVG integration-point or declarative shadow slots.
            var at = node.parent;
            while (at) |p| : (at = doc.nodes[p].parent) {
                if (p >= i) return error.UnprovedDetailsContentSlots;
                const tag = doc.nodes[p].value;
                if (dom.eq(tag, "svg") or dom.eq(tag, "math") or dom.eq(tag, "template"))
                    return error.UnprovedDetailsContentSlots;
            }
            var open = false;
            var named = false;
            const element = indexes[i].element orelse return error.UnprovedDetailsContentSlots;
            for (element.attributes) |attr| {
                open = open or dom.eq(attr.name, "open");
                named = named or (dom.eq(attr.name, "name") and attr.value.len != 0);
            }
            // A same-name active group can close an earlier authored open
            // peer during HTML insertion. Separate native state required.
            if (open and named) return error.UnprovedDetailsContentSlots;
            pending[i] = .{ .open = open };
        }
        if (node.parent) |p| if (pending[p]) |*owner| {
            if (dom.eq(node.value, "summary") and owner.summary == null) owner.summary = @intCast(i);
        };
    }
    const owners = try a.alloc(?Owner, doc.nodes.len);
    errdefer a.free(owners);
    for (pending, owners) |p, *out| {
        out.* = if (p) |own| .{
            // A synthetic UA fallback summary is not a source-backed owner.
            .summary = own.summary orelse return error.UnprovedDetailsContentSlots,
            .open = own.open,
        } else null;
    }
    return .{ .owners = owners };
}
