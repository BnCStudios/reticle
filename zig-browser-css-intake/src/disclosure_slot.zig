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

/// Preserve the original certified vector scope, which refuses every
/// authored open details with a nonempty name (regardless of peers).
pub fn prepare(a: std.mem.Allocator, doc: dom.Document, indexes: []const input.NodeInfo) !Proof {
    return prepareWithAuthority(a, doc, indexes, .legacy_vector);
}

/// Only the separately verified immutable standalone entrypoint may
/// prove a noncompeting named open through this path.
pub fn prepareNamedStatic(a: std.mem.Allocator, doc: dom.Document, indexes: []const input.NodeInfo) !Proof {
    return prepareWithAuthority(a, doc, indexes, .standalone_named);
}

const Authority = enum { legacy_vector, standalone_named };

fn prepareWithAuthority(a: std.mem.Allocator, doc: dom.Document, indexes: []const input.NodeInfo, authority: Authority) !Proof {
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
    // These keys borrow the exact comparable values from the attribute index.
    // The proof does not create a group, change attributes, or open a peer.
    var open_names: std.StringHashMapUnmanaged(void) = .empty;
    defer open_names.deinit(a);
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
            var name: ?[]const u8 = null;
            var legacy_nonempty_name = false;
            const element = indexes[i].element orelse return error.UnprovedDetailsContentSlots;
            for (element.attributes) |attr| {
                open = open or dom.eq(attr.name, "open");
                if (dom.eq(attr.name, "name")) {
                    if (name == null) name = attr.value;
                    legacy_nonempty_name = legacy_nonempty_name or attr.value.len != 0;
                }
            }
            if (open and authority == .legacy_vector and legacy_nonempty_name) return error.UnprovedDetailsContentSlots;
            if (open and authority == .standalone_named) if (name) |value| {
                if (value.len != 0) {
                    // The strict source attribute path may use a partial
                    // character-reference decoder. Only these simple values
                    // prove a canonical name across the admitted inputs.
                    if (element.xml_names or !comparableName(value)) return error.UnprovedDetailsContentSlots;
                    const entry = try open_names.getOrPut(a, value);
                    // Competing authored opens need actual insertion-time
                    // DOM attribute changes before selector evaluation.
                    if (entry.found_existing) return error.UnprovedDetailsContentSlots;
                    entry.value_ptr.* = {};
                }
            };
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

fn comparableName(value: []const u8) bool {
    for (value) |byte| {
        if (!std.ascii.isAlphanumeric(byte) and byte != '_' and byte != '-') return false;
    }
    return true;
}

test "passive named details admit one authored open per exact name" {
    const a = std.testing.allocator;
    var nodes = [_]dom.Node{
        .{ .kind = .element, .parent = null, .value = "details" },
        .{ .kind = .element, .parent = 0, .value = "summary" },
        .{ .kind = .element, .parent = 0, .value = "p" },
        .{ .kind = .element, .parent = null, .value = "details" },
        .{ .kind = .text, .parent = 3, .value = "ordinary text before the primary summary" },
        .{ .kind = .element, .parent = 3, .value = "summary" },
        .{ .kind = .element, .parent = 3, .value = "summary" },
        .{ .kind = .element, .parent = 3, .value = "section" },
        .{ .kind = .element, .parent = null, .value = "details" },
        .{ .kind = .element, .parent = 8, .value = "summary" },
        .{ .kind = .element, .parent = null, .value = "details" },
        .{ .kind = .element, .parent = 10, .value = "summary" },
        .{ .kind = .element, .parent = null, .value = "details" },
        .{ .kind = .element, .parent = 12, .value = "summary" },
    };
    const indexes = [_]input.NodeInfo{
        .{ .element = .{ .tag = "details", .attributes = &.{ .{ .name = "name", .value = "topic-2" }, .{ .name = "open", .value = "false" } } } },
        .{}, .{},
        .{ .element = .{ .tag = "details", .attributes = &.{.{ .name = "name", .value = "topic-2" }} } },
        .{}, .{}, .{}, .{},
        .{ .element = .{ .tag = "details", .attributes = &.{ .{ .name = "open" }, .{ .name = "name", .value = "Topic-2" } } } },
        .{},
        .{ .element = .{ .tag = "details", .attributes = &.{ .{ .name = "open" }, .{ .name = "name" } } } },
        .{},
        .{ .element = .{ .tag = "details", .attributes = &.{ .{ .name = "name" }, .{ .name = "open" } } } },
        .{},
    };
    // Exactly the same valid authorized cohort remains refused by the
    // older vector-paint profile: no inherited named-group privilege.
    try std.testing.expectError(error.UnprovedDetailsContentSlots, prepare(a, .{ .nodes = &nodes }, &indexes));
    const proof = try prepareNamedStatic(a, .{ .nodes = &nodes }, &indexes);
    defer a.free(proof.owners);
    try std.testing.expectEqual(Owner{ .summary = 1, .open = true }, proof.owners[0].?);
    try std.testing.expectEqual(Owner{ .summary = 5, .open = false }, proof.owners[3].?);
    try std.testing.expectEqual(Owner{ .summary = 9, .open = true }, proof.owners[8].?);
    try std.testing.expect(proof.owners[10].?.open and proof.owners[12].?.open);
    try std.testing.expect(!proof.suppressOrdinaryChild(nodes[2], 2));
    try std.testing.expect(proof.suppressOrdinaryChild(nodes[4], 4));
    try std.testing.expect(proof.isPrimary(nodes[5], 5));
    try std.testing.expect(!proof.isPrimary(nodes[6], 6));
    try std.testing.expect(proof.suppressOrdinaryChild(nodes[6], 6));
    try std.testing.expect(proof.suppressOrdinaryChild(nodes[7], 7));
}

test "passive named details retain duplicate and unproved group refusals" {
    const a = std.testing.allocator;
    var nodes = [_]dom.Node{
        .{ .kind = .element, .parent = null, .value = "details" },
        .{ .kind = .element, .parent = 0, .value = "summary" },
        .{ .kind = .element, .parent = null, .value = "details" },
        .{ .kind = .element, .parent = 2, .value = "summary" },
    };
    const first = input.NodeInfo{ .element = .{ .tag = "details", .attributes = &.{ .{ .name = "open" }, .{ .name = "name", .value = "topic" } } } };
    const duplicate: []const input.NodeInfo = &.{ first, .{}, first, .{} };
    try std.testing.expectError(error.UnprovedDetailsContentSlots, prepareNamedStatic(a, .{ .nodes = &nodes }, duplicate));
    const ambiguous: []const input.NodeInfo = &.{ first, .{}, .{ .element = .{
        .tag = "details",
        .attributes = &.{ .{ .name = "name", .value = "topic&unknown" }, .{ .name = "open" } },
    } }, .{} };
    try std.testing.expectError(error.UnprovedDetailsContentSlots, prepareNamedStatic(a, .{ .nodes = &nodes }, ambiguous));
    try std.testing.expectError(error.UnprovedDetailsContentSlots, prepareNamedStatic(a, .{ .nodes = nodes[0..1] }, duplicate[0..1]));
}
