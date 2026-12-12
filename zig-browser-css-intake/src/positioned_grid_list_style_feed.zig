//! Isolated read-only normal-cascade prepass for a single local formatting
//! subtree. Keeps complete observed values until geometry and real ink bind.
const std = @import("std");
const dom = @import("dom");
const css = @import("cascade");
const source = @import("owned_intrinsic_grid_list.zig");
const hold = error.UnprovedPositionedGridListStyleFeed;
const budget = 512;

pub const Facts = struct {
    computed: css.Computed,
    generated_or_marker: bool,
    has_hyperlink: bool,
    source_display_suppressed: bool,
};
pub const Resolve = struct {
    ctx: *const anyopaque,
    /// Use the ordinary native computed-style pass and actual generated
    /// targets. A matched effect occupies the source, even if not visible.
    compute: *const fn (*const anyopaque, std.mem.Allocator, u16, css.Computed) anyerror!Facts,
};
const Row = struct {
    exact_source: u16,
    computed: css.Computed,
    hidden: bool,
    generated: bool,
    anchor: bool,
};
pub const Live = struct {
    arena: std.heap.ArenaAllocator,
    root: u16,
    parent: u16,
    generation: u32,
    entries: []?Row,
    bound: source.Bound,

    pub fn deinit(self: *Live) void {
        self.arena.deinit();
        self.* = undefined;
    }
    pub fn borrow(self: *const Live, observed_source: u16, generation: u32) ?*const css.Computed {
        if (generation != self.generation or observed_source < self.root) return null;
        const i = observed_source - self.root;
        if (i >= self.entries.len) return null;
        const row = if (self.entries[i]) |*owned| owned else return null;
        return if (row.exact_source == observed_source and !row.hidden) &row.computed else null;
    }
    pub fn read(self: *const Live, observed_source: u16, generation: u32) ?css.Computed {
        const exact = self.borrow(observed_source, generation) orelse return null;
        return exact.*;
    }
    pub fn readUnadorned(self: *const Live, observed_source: u16, generation: u32) ?css.Computed {
        const exact = self.read(observed_source, generation) orelse return null;
        const row = self.entries[observed_source - self.root] orelse return null;
        return if (!row.anchor and !row.generated) exact else null;
    }
    pub fn subtreeEnd(self: *const Live) u32 {
        return @as(u32, self.root) + @as(u32, @intCast(self.entries.len));
    }
};

const Observe = struct {
    start: u16,
    entries: []const ?Row,
    noinline fn get(ptr: *const anyopaque, id: u16) ?source.Observation {
        const self: *const Observe = @ptrCast(@alignCast(ptr));
        if (id < self.start or id - self.start >= self.entries.len) return null;
        const rec = self.entries[id - self.start] orelse return null;
        if (rec.exact_source != id) return null;
        return .{ .style = rec.computed.style, .hidden = rec.hidden or (rec.computed.style.visibility orelse .visible) != .visible, .generated_or_marker = rec.generated, .hyperlink = rec.anchor };
    }
};

/// Start with a native current-parent computed style and an already-verified
/// standards HTML element. Disabled conditions have no new sources/authority.
pub noinline fn prepare(
    allocator: std.mem.Allocator,
    doc: dom.Document,
    root: u16,
    parent: u16,
    generation: u32,
    already_computed_root: Facts,
    stable: Resolve,
) !Live {
    if (generation == 0 or root >= doc.nodes.len or parent >= root or
        doc.nodes[root].parent != parent or doc.nodes[root].kind != .element or
        !dom.eq(doc.nodes[root].value, "ul"))
        return hold;
    var end: usize = @as(usize, root) + 1;
    while (end < doc.nodes.len and end - root <= budget) : (end += 1) {
        const p = doc.nodes[end].parent orelse break;
        if (p < root) break;
        if (p >= end) return hold;
    }
    if (end - root <= 1 or end - root > budget) return hold;
    var arena: std.heap.ArenaAllocator = .init(allocator);
    errdefer arena.deinit();
    const a = arena.allocator();
    const rows = try a.alloc(?Row, end - root);
    rows[0] = .{ .exact_source = root, .computed = already_computed_root.computed, .generated = already_computed_root.generated_or_marker, .hidden = already_computed_root.source_display_suppressed or already_computed_root.computed.style.display == .none, .anchor = already_computed_root.has_hyperlink };
    for (doc.nodes[@as(usize, root) + 1 .. end], rows[1..], @as(usize, root) + 1..) |node, *row, i| {
        row.* = null;
        if (node.kind != .element) continue;
        const p = node.parent orelse return hold;
        if (p < root or p >= i) return hold;
        const host = rows[p - root] orelse return hold;
        if (host.hidden) {
            row.* = .{ .exact_source = @intCast(i), .computed = host.computed, .hidden = true, .generated = false, .anchor = false };
            continue;
        }
        const fact = try stable.compute(stable.ctx, a, @intCast(i), host.computed);
        row.* = .{ .exact_source = @intCast(i), .computed = fact.computed, .hidden = fact.source_display_suppressed or fact.computed.style.display == .none, .generated = fact.generated_or_marker, .anchor = fact.has_hyperlink };
    }
    const view: Observe = .{ .start = root, .entries = rows };
    const bound = try source.bind(doc, root, parent, .{ .ctx = &view, .get = Observe.get });
    return .{ .arena = arena, .root = root, .parent = parent, .generation = generation, .entries = rows, .bound = bound };
}
