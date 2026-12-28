//! Where the parser puts the `<script>` elements of a page and what they are in. The document is
//! parsed as a whole before its first script runs, so a script can remove an element that the parser
//! of HTML would only make after it. Such an element has to be in its place when its turn comes.

const std = @import("std");
const dom_runtime_mod = @import("dom_runtime");

const Dom = dom_runtime_mod.Dom;
const NodeId = dom_runtime_mod.NodeId;
const none = dom_runtime_mod.none;

const Place = struct { parent: NodeId, next: NodeId };

pub const Places = struct {
    map: std.AutoArrayHashMapUnmanaged(NodeId, Place) = .empty,
    /// The numbers from here on are of what script makes.
    end: NodeId = 0,

    /// To be called before any of `scripts` runs.
    pub fn init(allocator: std.mem.Allocator, dom: *const Dom, scripts: []const NodeId) !Places {
        var self: Places = .{ .end = dom.nodes.made };
        errdefer self.deinit(allocator);
        for (scripts) |script| {
            var id = script;
            while (dom.get(id)) |n| : (id = n.parent) {
                const slot = try self.map.getOrPut(allocator, id);
                if (slot.found_existing) break;
                slot.value_ptr.* = .{ .parent = n.parent, .next = n.next_sibling };
            }
        }
        return self;
    }

    pub fn deinit(self: *Places, allocator: std.mem.Allocator) void {
        self.map.deinit(allocator);
        self.* = undefined;
    }

    /// Puts `script` back if it is in no document any more, with those elements around it that the
    /// parser makes after the script `previous`. The parser numbers them in the order in which it
    /// makes them. What was there before stays where script has put it, with all that the parser
    /// still adds to it.
    pub fn putBack(self: *const Places, dom: *Dom, script: NodeId, previous: NodeId) !void {
        var id = script;
        while (id > previous and !dom.isConnected(id)) {
            const place = self.map.get(id) orelse return;
            if (dom.get(id).?.parent != place.parent) {
                const has_next = if (dom.get(place.next)) |next| next.parent == place.parent else false;
                dom.insertBefore(place.parent, id, if (has_next) place.next else self.nextIn(dom, place.parent, id)) catch |err| switch (err) {
                    error.OutOfMemory => return err,
                    // Script has made a tree in which it has no place.
                    else => return,
                };
            }
            id = place.parent;
        }
    }

    /// The first of the children of `parent` that the parser makes after `id`.
    fn nextIn(self: *const Places, dom: *const Dom, parent: NodeId, id: NodeId) NodeId {
        var child = if (dom.get(parent)) |p| p.first_child else return none;
        while (dom.get(child)) |n| : (child = n.next_sibling) if (child > id and child < self.end) return child;
        return none;
    }
};
