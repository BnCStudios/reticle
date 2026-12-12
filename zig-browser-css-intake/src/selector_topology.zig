//! Conservative selector reachability over a borrowed index of
//! source nodes. Topology witnesses are optional and never authorize an
//! absent conclusion for an unverified ancestry relation.
const std = @import("std");
const dom = @import("dom");
const cascade = @import("cascade");
const reach = @import("selector_reach.zig");
const NodeInfo = @import("indexed_source.zig").NodeInfo;

pub const Presence = struct {
    nodes: []const NodeInfo,
    topology: ?dom.Document = null,
    archive_marker_topology: ?dom.Document = null,
    tags: reach.TypeAnchors,
    source: []const u8,
    classes: std.StringHashMapUnmanaged(void) = .empty,
    ids: std.StringHashMapUnmanaged(void) = .empty,
    classes_unknown: bool = false,
    ids_unknown: bool = false,
    recovered: bool = false,

    pub fn add(allocator: std.mem.Allocator, map: *std.StringHashMapUnmanaged(void), unknown: *bool, value: []const u8, full_decoding: bool) !void {
        if (unknown.* or value.len == 0) return;
        if ((!full_decoding and std.mem.indexOfScalar(u8, value, '&') != null) or map.count() >= 8192) {
            // Unhandled character references and the budget ceiling can
            // only prevent a proof. They cannot make an anchor absent.
            unknown.* = true;
            return;
        }
        try map.put(allocator, value, {});
    }

    pub fn init(allocator: std.mem.Allocator, nodes: []const NodeInfo, source: []const u8, recovered: bool, control_anchors: bool, explicit_closed_anchors: bool, complete_class_decoder: bool) !Presence {
        var self: Presence = .{ .nodes = nodes, .tags = reach.TypeAnchors.fromScopedStaticHtml(source, control_anchors, explicit_closed_anchors), .source = source, .recovered = recovered };
        for (nodes) |node| {
            const element = node.element orelse continue;
            for (element.classes) |class| try add(allocator, &self.classes, &self.classes_unknown, class, complete_class_decoder);
            if (element.id) |id| try add(allocator, &self.ids, &self.ids_unknown, id, false);
        }
        return self;
    }

    pub fn markerAncestryPossible(ptr: *const anyopaque, class: []const u8, list: []const u8) bool {
        return descendantAncestryPossible(ptr, class, list, "li");
    }

    pub fn descendantAncestryPossible(ptr: *const anyopaque, class: []const u8, intermediate: []const u8, subject: []const u8) bool {
        const self: *const Presence = @ptrCast(@alignCast(ptr));
        const doc = self.archive_marker_topology orelse return true;
        if (self.nodes.len != doc.nodes.len or self.recovered) return true;
        var budget: usize = 64 * 4096;
        for (self.nodes, 0..) |node, i| {
            const element = node.element orelse continue;
            if (!dom.eq(element.tag, subject)) continue;
            var parent = doc.nodes[i].parent;
            var found_list = false;
            while (parent) |j| : (parent = doc.nodes[j].parent) {
                if (budget == 0) return true;
                budget -= 1;
                const ancestor = self.nodes[j];
                const element_above = ancestor.element orelse continue;
                if (found_list) {
                    if (std.mem.indexOfScalar(u8, ancestor.attrs.classes orelse "", '&') != null) return true;
                    for (element_above.classes) |cl| if (std.ascii.eqlIgnoreCase(cl, class)) return true;
                }
                if (dom.eq(element_above.tag, intermediate)) found_list = true;
            }
        }
        return false;
    }

    pub fn matchesQuietBoundedClasses(ptr: *const anyopaque, chain: reach.BoundedChain) bool {
        const self: *const Presence = @ptrCast(@alignCast(ptr));
        // Necessary condition only: every class conjunction occurs on
        // some element. Never assume the legacy tree's parent or adjacency
        // relationships, and never inspect form checkedness here.
        for (chain.parts[0..chain.count]) |part| {
            const found = for (self.nodes) |node| {
                const element = node.element orelse continue;
                for (part.classes[0..part.class_count]) |name| {
                    for (element.classes) |value| {
                        if (std.ascii.eqlIgnoreCase(name, value)) break;
                    } else break;
                } else break true;
            } else false;
            if (!found) return false;
        }
        return true;
    }

    pub fn matchesBoundedChain(ptr: *const anyopaque, chain: reach.BoundedChain) bool {
        const self: *const Presence = @ptrCast(@alignCast(ptr));
        const doc = self.topology orelse return true;
        // A previous element stays under the same parent. A direct child
        // step never searches higher or crosses a non-element tree root.
        for (self.nodes, 0..) |node, i| {
            if (node.element == null) continue;
            var element = &self.nodes[i].element.?;
            var parent = doc.nodes[i].parent;
            var remaining = chain.count;
            while (remaining != 0) {
                remaining -= 1;
                const part = chain.parts[remaining];
                if (!matchesChainPart(element.*, part)) break;
                switch (part.relation) {
                    .root => return true,
                    .adjacent => element = element.previous_element orelse break,
                    .child => {
                        const p = parent orelse break;
                        if (self.nodes[p].element == null) break;
                        element = &self.nodes[p].element.?;
                        parent = doc.nodes[p].parent;
                    },
                }
            }
        }
        return false;
    }

    fn matchesChainPart(element: cascade.Element, part: reach.BoundedChain.Part) bool {
        for (part.classes[0..part.class_count]) |name| {
            for (element.classes) |value| {
                if (std.ascii.eqlIgnoreCase(name, value)) break;
            } else return false;
        }
        // Unmodeled radios/options are possible matches, not false.
        if (part.state == .checked) return element.checked or element.checked_unproved;
        return true;
    }

    pub fn containsAttributeName(ptr: *const anyopaque, name: []const u8) bool {
        const self: *const Presence = @ptrCast(@alignCast(ptr));
        return reach.staticHtmlMayContainAttribute(self.source, name);
    }

    pub fn quietNoListAttribute(_: *const anyopaque, name: []const u8) bool {
        // Only [list] may use the distinct quiet-host proof. The legacy
        // broader attribute absence callback retains its own scope.
        return !std.ascii.eqlIgnoreCase(name, "list");
    }

    pub fn containsExactAttribute(ptr: *const anyopaque, name: []const u8, value: []const u8) bool {
        const self: *const Presence = @ptrCast(@alignCast(ptr));
        for (self.nodes) |node| {
            const element = node.element orelse continue;
            for (element.attributes) |attribute| {
                if (!std.ascii.eqlIgnoreCase(attribute.name, name)) continue;
                // A character reference not understood by the source
                // parser can only remove certainty, never prove absence.
                if (std.mem.indexOfScalar(u8, attribute.value, '&') != null or std.mem.eql(u8, attribute.value, value)) return true;
            }
        }
        return false;
    }

    fn recoveredContainsTag(self: *const Presence, value: []const u8) bool {
        for (self.nodes) |node| if (node.element) |element| {
            if (std.ascii.eqlIgnoreCase(element.tag, value)) return true;
        };
        return false;
    }

    pub fn contains(ptr: *const anyopaque, kind: reach.Kind, value: []const u8) bool {
        const self: *const Presence = @ptrCast(@alignCast(ptr));
        return switch (kind) {
            .tag => self.tags.couldContain(value) or (self.recovered and self.recoveredContainsTag(value)),
            .class => self.classes_unknown or self.classes.contains(value),
            .id => self.ids_unknown or self.ids.contains(value),
        };
    }
};

test "selector conjunction and actual ancestry remain separate witnesses" {
    var tree = [_]dom.Node{
        .{ .kind = .element, .parent = null, .value = "main" },
        .{ .kind = .element, .parent = 0, .value = "p" },
        .{ .kind = .element, .parent = null, .value = "span" },
    };
    var rows = [_]NodeInfo{
        .{ .element = .{ .tag = "main", .classes = &.{"lead"} } },
        .{ .element = .{ .tag = "p", .classes = &.{"target"}, .checked_unproved = true } },
        .{ .element = .{ .tag = "span", .classes = &.{"target"} } },
    };
    const witness: Presence = .{ .nodes = &rows, .source = "", .tags = .{}, .topology = .{ .nodes = &tree } };
    var chain: reach.BoundedChain = .{ .count = 2 };
    chain.parts[0] = .{ .relation = .root, .class_count = 1 };
    chain.parts[0].classes[0] = "lead";
    chain.parts[1] = .{ .relation = .child, .class_count = 1, .state = .checked };
    chain.parts[1].classes[0] = "target";
    try std.testing.expect(Presence.matchesBoundedChain(&witness, chain));
    rows[1].element.?.checked_unproved = false;
    try std.testing.expect(!Presence.matchesBoundedChain(&witness, chain));
    try std.testing.expect(Presence.matchesQuietBoundedClasses(&witness, chain));
    rows[1].element.?.checked = true;
    tree[1].parent = null;
    try std.testing.expect(!Presence.matchesBoundedChain(&witness, chain));
    try std.testing.expect(Presence.matchesQuietBoundedClasses(&witness, chain));
}

test "unresolved exact attribute bytes cannot certify absence" {
    const rows = [_]NodeInfo{
        .{ .element = .{ .tag = "input", .attributes = &.{.{ .name = "type", .value = "search" }} } },
        .{ .element = .{ .tag = "button", .attributes = &.{.{ .name = "data-a", .value = "&named;" }} } },
    };
    const witness: Presence = .{ .nodes = &rows, .source = "", .tags = .{} };
    try std.testing.expect(Presence.containsExactAttribute(&witness, "TYPE", "search"));
    try std.testing.expect(!Presence.containsExactAttribute(&witness, "type", "Search"));
    try std.testing.expect(Presence.containsExactAttribute(&witness, "data-A", "whatever"));
    try std.testing.expect(!Presence.containsExactAttribute(&witness, "data-b", "whatever"));
}
