//! Move 37: immutable topology and ordered dependency edges, mutable proved
//! container content-box facts. Detached core: no DOM, cascade or painting.
const std = @import("std");
const values = @import("container_values.zig");
const stage = @import("stage.zig");

pub const max_nodes = 64;
pub const max_edges = 192;
const max_names = 16;
const max_dim: stage.Unit = 16_777_216 * 64;

pub const Id = struct {
    generation: u64,
    value: u32,

    fn same(a: Id, b: Id) bool {
        return a.generation == b.generation and a.value == b.value;
    }
};
pub const Node = struct {
    id: Id,
    parent: ?Id = null, // parent occurs first
    fact: stage.Candidate,
};
pub const RuleEdge = struct {
    subject: Id,
    rule: Id,
    source_order: u32,
    layer_rank: ?u8,
    prelude: []const u8,
};
pub const FactChange = struct { container: Id, principal: stage.Principal };
pub const Revision = struct {
    generation: u64,
    base: u64,
    next: u64,
    box_changes: []const FactChange = &.{},
    root_font_px64: ?stage.Unit = null,
};
/// A complete replacement of observed eligibility metadata for one node.
pub const TopologyChange = struct {
    container: Id,
    names: []const []const u8,
    containment: values.SizeContainment,
    writing_mode: values.WritingMode,
    /// Fresh logical measurements are required if the writing mode changes.
    principal: stage.Principal,
};
pub const TopologyRevision = struct {
    generation: u64,
    base: u64,
    next: u64,
    changes: []const TopologyChange,
};
pub const TopologyReport = struct {
    query: Report,
    affected_edges: usize = 0,
    changed_bindings: usize = 0,
};

pub const Failure = error{ Capacity, Stale, Topology, Unproved, Duplicate };
pub const Transition = struct {
    subject: Id,
    rule: Id,
    source_order: u32,
    layer_rank: ?u8,
    from: values.State,
    to: values.State,
};
pub const Report = struct {
    visited_edges: usize = 0,
    evaluations: usize = 0,
    full_evaluations: usize = 0,
    changed: usize = 0,
    transitions: [max_edges]Transition = undefined,

    pub fn entries(self: *const Report) []const Transition {
        return self.transitions[0..self.changed];
    }
};
const Name = struct {
    bytes: [48]u8 = undefined,
    len: usize = 0,

    fn copy(text: []const u8) Failure!Name {
        if (text.len == 0 or text.len > 48) return error.Unproved;
        var name: Name = .{ .len = text.len };
        @memcpy(name.bytes[0..text.len], text);
        return name;
    }
    fn view(self: *const Name) []const u8 {
        return self.bytes[0..self.len];
    }
};
const NodeSlot = struct {
    id: Id,
    parent: ?usize,
    names: [max_names]Name = undefined,
    name_count: usize = 0,
    containment: values.SizeContainment,
    writing_mode: values.WritingMode,
    principal: stage.Principal,
    width_head: ?usize = null,
    height_head: ?usize = null,

    fn semantic(self: *const NodeSlot, slices: *[max_names][]const u8) values.Ancestor {
        for (slices[0..self.name_count], self.names[0..self.name_count]) |*dest, *name| dest.* = name.view();
        return .{ .names = slices[0..self.name_count], .containment = self.containment, .writing_mode = self.writing_mode };
    }
};
const Edge = struct {
    subject: Id,
    rule: Id,
    source_order: u32,
    layer_rank: ?u8,
    query: values.Query,
    name: ?Name,
    nearest: ?usize,
    axes: values.Query.Dependencies,
    prelude_sha256: [32]u8,
    width_next: ?usize = null,
    height_next: ?usize = null,
    root_next: ?usize = null,
    state: values.State = .unknown,

    fn parsed(self: *const Edge) values.Query {
        var query = self.query;
        if (self.name) |*name| query.name = name.view();
        return query;
    }
};
const Measurements = struct {
    absent: bool,
    width: ?stage.Unit,
    height: ?stage.Unit,
};
fn measured(raw: stage.Principal, mode: values.WritingMode) Failure!Measurements {
    switch (raw) {
        .unknown => return error.Unproved,
        .absent => return .{ .absent = true, .width = null, .height = null },
        .single => |single| {
            const a = stage.contentExtent(single.inline_extent);
            const b = stage.contentExtent(single.block_extent);
            if ((a == null and single.inline_extent != .unresolved) or (b == null and single.block_extent != .unresolved)) return error.Unproved;
            return if (mode == .horizontal)
                .{ .absent = false, .width = a, .height = b }
            else
                .{ .absent = false, .width = b, .height = a };
        },
    }
}
fn cssPx(v: stage.Unit) f64 {
    return @as(f64, @floatFromInt(v)) / 64.0;
}
fn matchOrder(_: void, a: Edge, b: Edge) bool {
    if (a.source_order != b.source_order) return a.source_order < b.source_order;
    if (a.rule.value != b.rule.value) return a.rule.value < b.rule.value;
    return a.subject.value < b.subject.value;
}

pub const Worklist = struct {
    generation: u64,
    seq: u64,
    root_font_px64: stage.Unit,
    node_count: usize = 0,
    edge_count: usize = 0,
    nodes: [max_nodes]NodeSlot = undefined,
    edges: [max_edges]Edge = undefined,
    root_head: ?usize = null,

    fn find(self: *const Worklist, id: Id) ?usize {
        for (self.nodes[0..self.node_count], 0..) |slot, i| if (slot.id.same(id)) return i;
        return null;
    }

    /// Callers are responsible for a complete frozen subject/rule roster and
    /// topology. We require stage's complete nearest-first scope and copy
    /// all name/selector values used for future transactions.
    pub fn init(context: stage.Context, seq: u64, nodes: []const Node, rules: []const RuleEdge) Failure!Worklist {
        if (context.generation == 0 or context.scope != .complete_nearest_first or
            context.root_font_px64 == 0 or context.root_font_px64 > max_dim) return error.Unproved;
        if (nodes.len > max_nodes or rules.len > max_edges) return error.Capacity;
        var self: Worklist = .{ .generation = context.generation, .seq = seq, .root_font_px64 = context.root_font_px64 };
        for (nodes) |node| {
            if (node.id.generation != self.generation or node.fact.generation != self.generation) return error.Stale;
            if (self.find(node.id) != null) return error.Duplicate;
            if (node.fact.names.len > max_names) return error.Capacity;
            const parent = if (node.parent) |id| self.find(id) orelse return error.Topology else null;
            _ = try measured(node.fact.principal, node.fact.writing_mode);
            var slot: NodeSlot = .{ .id = node.id, .parent = parent, .containment = node.fact.containment, .writing_mode = node.fact.writing_mode, .principal = node.fact.principal };
            for (node.fact.names) |name| {
                slot.names[slot.name_count] = try Name.copy(name);
                slot.name_count += 1;
            }
            self.nodes[self.node_count] = slot;
            self.node_count += 1;
        }
        for (rules) |rule| {
            if (rule.subject.generation != self.generation or rule.rule.generation != self.generation) return error.Stale;
            const subject = self.find(rule.subject) orelse return error.Topology;
            const q = values.parse(rule.prelude) orelse return error.Unproved;
            const name = if (q.name) |n| try Name.copy(n) else null;
            var query = q;
            query.name = null;
            const nearest = self.select(subject, q);
            const axes: values.Query.Dependencies = if (nearest) |i| q.requirements(self.nodes[i].writing_mode) else .{};
            var prelude_sha256: [32]u8 = undefined;
            std.crypto.hash.sha2.Sha256.hash(rule.prelude, &prelude_sha256, .{});
            for (self.edges[0..self.edge_count]) |*prior| {
                if (prior.rule.same(rule.rule)) {
                    if (prior.subject.same(rule.subject)) return error.Duplicate;
                    if (prior.source_order != rule.source_order or prior.layer_rank != rule.layer_rank or
                        !std.mem.eql(u8, &prior.prelude_sha256, &prelude_sha256)) return error.Topology;
                } else if (prior.source_order == rule.source_order) return error.Topology;
            }
            self.edges[self.edge_count] = .{ .subject = rule.subject, .rule = rule.rule, .source_order = rule.source_order, .layer_rank = rule.layer_rank, .query = query, .name = name, .nearest = nearest, .axes = axes, .prelude_sha256 = prelude_sha256 };
            self.edge_count += 1;
        }
        std.sort.heap(Edge, self.edges[0..self.edge_count], {}, matchOrder);
        for (self.edges[0..self.edge_count], 0..) |*edge, i| {
            if (edge.nearest) |owner| {
                if (edge.axes.width) {
                    edge.width_next = self.nodes[owner].width_head;
                    self.nodes[owner].width_head = i;
                }
                if (edge.axes.height) {
                    edge.height_next = self.nodes[owner].height_head;
                    self.nodes[owner].height_head = i;
                }
                if (edge.axes.root_font) {
                    edge.root_next = self.root_head;
                    self.root_head = i;
                }
            }
            edge.state = try self.eval(edge, null, self.root_font_px64);
        }
        return self;
    }

    fn select(self: *const Worklist, subject: usize, query: values.Query) ?usize {
        var at = self.nodes[subject].parent;
        while (at) |i| : (at = self.nodes[i].parent) {
            var names: [max_names][]const u8 = undefined;
            if (query.eligible(self.nodes[i].semantic(&names))) return i;
        }
        return null;
    }

    fn eval(self: *const Worklist, edge: *const Edge, overlay: ?*const [max_nodes]?stage.Principal, root: stage.Unit) Failure!values.State {
        const owner = edge.nearest orelse return .unknown;
        const node = &self.nodes[owner];
        const effective = if (overlay) |changes| changes[owner] orelse node.principal else node.principal;
        const box = try measured(effective, node.writing_mode);
        if (box.absent) return .unknown;
        if ((edge.axes.width and box.width == null) or (edge.axes.height and box.height == null)) return error.Unproved;
        var names: [max_names][]const u8 = undefined;
        var fact = node.semantic(&names);
        fact.content_box = .{ .width = cssPx(box.width orelse 0), .height = cssPx(box.height orelse 0) };
        const outcome = edge.parsed().evaluate(&.{fact}, cssPx(root));
        if (outcome == .unknown) return error.Unproved;
        return outcome;
    }

    pub const Audit = struct { evaluations: usize = 0, ancestor_visits: usize = 0 };

    /// Explicit audit only; production apply never runs this full scan.
    /// Reconstruct actual ancestor chain and compare with cached values.
    pub fn auditFull(self: *const Worklist) Failure!Audit {
        var report: Audit = .{};
        for (self.edges[0..self.edge_count]) |*edge| {
            var records: [max_nodes]values.Ancestor = undefined;
            var name_views: [max_nodes][max_names][]const u8 = undefined;
            var count: usize = 0;
            var at = self.nodes[self.find(edge.subject) orelse return error.Topology].parent;
            while (at) |i| : (at = self.nodes[i].parent) {
                const node = &self.nodes[i];
                const box = try measured(node.principal, node.writing_mode);
                records[count] = node.semantic(&name_views[count]);
                if (!box.absent) records[count].content_box = .{
                    .width = if (box.width) |w| cssPx(w) else std.math.nan(f64),
                    .height = if (box.height) |h| cssPx(h) else std.math.nan(f64),
                };
                count += 1;
                report.ancestor_visits += 1;
            }
            const outcome = edge.parsed().evaluate(records[0..count], cssPx(self.root_font_px64));
            if (outcome != edge.state) return error.Unproved;
            report.evaluations += 1;
        }
        return report;
    }

    pub fn selectedContainer(self: *const Worklist, subject: Id, rule: Id) Failure!?Id {
        if (subject.generation != self.generation or rule.generation != self.generation) return error.Stale;
        for (self.edges[0..self.edge_count]) |*edge| {
            if (edge.subject.same(subject) and edge.rule.same(rule))
                return if (edge.nearest) |i| self.nodes[i].id else null;
        }
        return error.Topology;
    }

    pub fn get(self: *const Worklist, subject: Id, rule: Id) Failure!values.State {
        if (subject.generation != self.generation or rule.generation != self.generation) return error.Stale;
        for (self.edges[0..self.edge_count]) |*edge|
            if (edge.subject.same(subject) and edge.rule.same(rule)) return edge.state;
        return error.Topology;
    }

    fn hasChangedAncestor(self: *const Worklist, subject: usize, changed: std.StaticBitSet(max_nodes)) bool {
        var at = self.nodes[subject].parent;
        while (at) |idx| : (at = self.nodes[idx].parent) {
            if (changed.isSet(idx)) return true;
        }
        return false;
    }

    fn rebuildLinks(self: *Worklist) void {
        self.root_head = null;
        for (self.nodes[0..self.node_count]) |*node| {
            node.width_head = null;
            node.height_head = null;
        }
        for (self.edges[0..self.edge_count], 0..) |*edge, i| {
            edge.width_next = null;
            edge.height_next = null;
            edge.root_next = null;
            if (edge.nearest) |owner| {
                if (edge.axes.width) {
                    edge.width_next = self.nodes[owner].width_head;
                    self.nodes[owner].width_head = i;
                }
                if (edge.axes.height) {
                    edge.height_next = self.nodes[owner].height_head;
                    self.nodes[owner].height_head = i;
                }
                if (edge.axes.root_font) {
                    edge.root_next = self.root_head;
                    self.root_head = i;
                }
            }
        }
    }

    /// Handle name, containment and writing-mode edits without a resize.
    /// Node ancestry and the complete matched-rule roster remain immutable.
    /// A detached copy keeps exposed bindings/links/sequences atomic if a
    /// newly selected provider's geometry is unproved.
    pub fn applyTopology(self: *Worklist, revision: TopologyRevision) Failure!TopologyReport {
        if (revision.generation != self.generation or revision.base != self.seq or self.seq == std.math.maxInt(u64) or
            revision.next != self.seq + 1) return error.Stale;
        if (revision.changes.len > max_nodes) return error.Capacity;

        var staged = self.*;
        var seen: std.StaticBitSet(max_nodes) = .empty;
        var changed: std.StaticBitSet(max_nodes) = .empty;
        var report: TopologyReport = .{ .query = .{ .full_evaluations = self.edge_count } };
        for (revision.changes) |edit| {
            if (edit.container.generation != self.generation) return error.Stale;
            const i = self.find(edit.container) orelse return error.Topology;
            if (seen.isSet(i)) return error.Duplicate;
            seen.set(i);
            if (edit.names.len > max_names) return error.Capacity;
            const before = &self.nodes[i];
            const after = &staged.nodes[i];
            const metrics = try measured(edit.principal, edit.writing_mode);
            const old_metrics = try measured(before.principal, before.writing_mode);
            var differs = before.writing_mode != edit.writing_mode or before.containment != edit.containment or
                before.name_count != edit.names.len or !std.meta.eql(old_metrics, metrics);
            after.name_count = 0;
            for (edit.names, 0..) |name, n| {
                if (n >= before.name_count or !std.mem.eql(u8, name, before.names[n].view())) differs = true;
                after.names[n] = try Name.copy(name);
                after.name_count += 1;
            }
            after.principal = edit.principal;
            after.containment = edit.containment;
            after.writing_mode = edit.writing_mode;
            if (differs) changed.set(i);
        }

        for (staged.edges[0..staged.edge_count], self.edges[0..self.edge_count]) |*edge, *old| {
            const subject = staged.find(edge.subject) orelse return error.Topology;
            if (!staged.hasChangedAncestor(subject, changed)) continue;
            report.affected_edges += 1;
            const q = edge.parsed();
            edge.nearest = staged.select(subject, q);
            const rebound = edge.nearest != old.nearest;
            if (rebound) report.changed_bindings += 1;
            edge.axes = if (edge.nearest) |i| q.requirements(staged.nodes[i].writing_mode) else .{};
            if (!rebound and (edge.nearest == null or !changed.isSet(edge.nearest.?))) continue;

            const next = try staged.eval(edge, null, staged.root_font_px64);
            report.query.evaluations += 1;
            if (next != old.state) {
                report.query.transitions[report.query.changed] = .{
                    .subject = edge.subject,
                    .rule = edge.rule,
                    .source_order = edge.source_order,
                    .layer_rank = edge.layer_rank,
                    .from = old.state,
                    .to = next,
                };
                report.query.changed += 1;
            }
            edge.state = next;
        }
        if (report.affected_edges != 0) staged.rebuildLinks();
        staged.seq = revision.next;
        self.* = staged;
        return report;
    }

    /// Changes are staged in an overlay and all dirty dependencies are
    /// validated before *any* revision, measurement, or result is committed.
    pub fn apply(self: *Worklist, revision: Revision) Failure!Report {
        if (revision.generation != self.generation or revision.base != self.seq or self.seq == std.math.maxInt(u64) or
            revision.next != self.seq + 1) return error.Stale;
        if (revision.box_changes.len > max_nodes) return error.Capacity;
        const root = revision.root_font_px64 orelse self.root_font_px64;
        if (root == 0 or root > max_dim) return error.Unproved;
        var overlay: [max_nodes]?stage.Principal = @splat(null);
        var dirty: std.StaticBitSet(max_edges) = .empty;
        var report: Report = .{ .full_evaluations = self.edge_count };
        for (revision.box_changes) |change| {
            if (change.container.generation != self.generation) return error.Stale;
            const owner = self.find(change.container) orelse return error.Topology;
            if (overlay[owner] != null) return error.Duplicate;
            const node = &self.nodes[owner];
            const before = try measured(node.principal, node.writing_mode);
            const after = try measured(change.principal, node.writing_mode);
            overlay[owner] = change.principal;
            const width = before.width != after.width or before.absent != after.absent;
            const height = before.height != after.height or before.absent != after.absent;
            if (width) {
                var at = node.width_head;
                while (at) |i| : (at = self.edges[i].width_next) {
                    report.visited_edges += 1;
                    dirty.set(i);
                }
            }
            if (height) {
                var at = node.height_head;
                while (at) |i| : (at = self.edges[i].height_next) {
                    report.visited_edges += 1;
                    dirty.set(i);
                }
            }
        }
        if (root != self.root_font_px64) {
            var at = self.root_head;
            while (at) |i| : (at = self.edges[i].root_next) {
                report.visited_edges += 1;
                const owner = self.edges[i].nearest.?;
                // With a proved absent principal box, changing rem cannot
                // change unknown. If the box also gains geometry this batch,
                // its physical-axis dependency already schedules it.
                if ((overlay[owner] orelse self.nodes[owner].principal) != .absent) dirty.set(i);
            }
        }
        var next: [max_edges]values.State = undefined;
        var work = dirty.iterator(.{});
        while (work.next()) |i| {
            const edge = &self.edges[i];
            next[i] = try self.eval(edge, &overlay, root);
            report.evaluations += 1;
            if (next[i] == edge.state) continue;
            report.transitions[report.changed] = .{ .subject = edge.subject, .rule = edge.rule, .source_order = edge.source_order, .layer_rank = edge.layer_rank, .from = edge.state, .to = next[i] };
            report.changed += 1;
        }
        for (overlay[0..self.node_count], self.nodes[0..self.node_count]) |staged, *node|
            if (staged) |p| {
                node.principal = p;
            };
        work = dirty.iterator(.{});
        while (work.next()) |i| self.edges[i].state = next[i];
        self.root_font_px64 = root;
        self.seq = revision.next;
        return report;
    }
};

const generation = 41;
fn stable(value: u32) Id {
    return .{ .generation = generation, .value = value };
}
fn sized(w: u32, h: u32) stage.Principal {
    return .{ .single = .{ .inline_extent = .{ .used_content_px64 = w * 64 }, .block_extent = .{ .used_content_px64 = h * 64 } } };
}
fn fixtureNode(id: u32, parent: ?u32, names: []const []const u8, containment: values.SizeContainment, geometry: stage.Principal) Node {
    return .{
        .id = stable(id),
        .parent = if (parent) |p| stable(p) else null,
        .fact = .{
            .generation = generation,
            .names = names,
            .containment = containment,
            .writing_mode = .horizontal,
            .principal = geometry,
        },
    };
}
fn witness() Failure!Worklist {
    const nodes = [_]Node{
        fixtureNode(1, null, &.{"main"}, .size, sized(840, 240)),
        fixtureNode(2, 1, &.{"main"}, .size, sized(420, 180)),
        fixtureNode(3, 2, &.{}, .none, .absent), // inner subject
        fixtureNode(4, 1, &.{}, .none, .absent), // outer sibling subject
        fixtureNode(5, null, &.{}, .none, .absent), // no eligible owner
    };
    const rules = [_]RuleEdge{
        .{ .subject = stable(3), .rule = stable(44), .source_order = 44, .layer_rank = 2, .prelude = "main (min-height:100px)" },
        .{ .subject = stable(5), .rule = stable(20), .source_order = 20, .layer_rank = 3, .prelude = "main (min-width:500px)" },
        .{ .subject = stable(3), .rule = stable(35), .source_order = 35, .layer_rank = 1, .prelude = "main not (min-width:28rem)" },
        .{ .subject = stable(3), .rule = stable(20), .source_order = 20, .layer_rank = 3, .prelude = "main (min-width:500px)" },
        .{ .subject = stable(4), .rule = stable(20), .source_order = 20, .layer_rank = 3, .prelude = "main (min-width:500px)" },
    };
    return Worklist.init(.{ .generation = generation, .scope = .complete_nearest_first, .root_font_px64 = 16 * 64 }, 0, &nodes, &rules);
}

test "same-name inner resize touches only its width rules and preserves published order" {
    const expect = std.testing.expectEqual;
    var work = try witness();
    try expect(values.State.does_not_match, try work.get(stable(3), stable(20)));
    try expect(values.State.matches, try work.get(stable(4), stable(20)));
    try expect(values.State.unknown, try work.get(stable(5), stable(20)));

    const applied = try work.apply(.{ .generation = generation, .base = 0, .next = 1, .box_changes = &.{.{ .container = stable(2), .principal = sized(520, 180) }} });
    const audit = try work.auditFull();
    try expect(@as(usize, 2), applied.visited_edges);
    try expect(@as(usize, 2), applied.evaluations);
    try expect(@as(usize, 5), audit.evaluations);
    try expect(audit.evaluations, applied.full_evaluations);
    try expect(@as(usize, 2), applied.entries().len);
    try expect(@as(u32, 20), applied.entries()[0].source_order);
    try expect(@as(?u8, 3), applied.entries()[0].layer_rank);
    try expect(values.State.does_not_match, applied.entries()[0].from);
    try expect(values.State.matches, applied.entries()[0].to);
    try expect(@as(u32, 35), applied.entries()[1].source_order);
    try expect(@as(?u8, 1), applied.entries()[1].layer_rank);
    try expect(values.State.matches, applied.entries()[1].from);
    try expect(values.State.does_not_match, applied.entries()[1].to);

    const outer = try work.apply(.{ .generation = generation, .base = 1, .next = 2, .box_changes = &.{.{ .container = stable(1), .principal = sized(450, 240) }} });
    try expect(@as(usize, 1), outer.evaluations);
    try expect(@as(u32, 4), outer.entries()[0].subject.value);
    try expect(values.State.matches, try work.get(stable(3), stable(20)));
    _ = try work.auditFull();

    const root = try work.apply(.{ .generation = generation, .base = 2, .next = 3, .root_font_px64 = 20 * 64 });
    try expect(@as(usize, 1), root.evaluations);
    try expect(@as(u32, 35), root.entries()[0].rule.value);
    try expect(values.State.matches, root.entries()[0].to);
    _ = try work.auditFull();

    const same = try work.apply(.{ .generation = generation, .base = 3, .next = 4, .box_changes = &.{.{ .container = stable(2), .principal = .{ .single = .{
        .inline_extent = .{ .fixed_border_box = .{ .independent_css_px64 = 530 * 64, .padding_start = 3 * 64, .padding_end = 3 * 64, .border_start = 2 * 64, .border_end = 2 * 64 } },
        .block_extent = .{ .used_content_px64 = 180 * 64 },
    } } }} });
    try expect(@as(usize, 0), same.visited_edges);
    try expect(@as(usize, 0), same.evaluations);
}

test "stale or unproved revisions roll back geometry, state and sequence" {
    const expect = std.testing.expectEqual;
    var work = try witness();
    try std.testing.expectError(error.Stale, work.apply(.{ .generation = generation + 1, .base = 0, .next = 1 }));
    try std.testing.expectError(error.Stale, work.apply(.{ .generation = generation, .base = 1, .next = 2 }));
    const mixed = [_]FactChange{
        .{ .container = stable(1), .principal = sized(400, 240) },
        .{ .container = stable(2), .principal = .{ .single = .{ .inline_extent = .{ .used_content_px64 = 400 * 64 }, .block_extent = .unresolved } } },
    };
    try std.testing.expectError(error.Unproved, work.apply(.{ .generation = generation, .base = 0, .next = 1, .box_changes = &mixed }));
    try expect(@as(u64, 0), work.seq);
    try expect(values.State.matches, try work.get(stable(4), stable(20)));
    try expect(values.State.does_not_match, try work.get(stable(3), stable(20)));
    _ = try work.auditFull();

    const absent = try work.apply(.{ .generation = generation, .base = 0, .next = 1, .box_changes = &.{.{ .container = stable(2), .principal = .absent }} });
    try expect(@as(usize, 3), absent.evaluations);
    try expect(values.State.unknown, try work.get(stable(3), stable(20)));
    try expect(values.State.unknown, try work.get(stable(3), stable(35)));
    try expect(values.State.matches, try work.get(stable(4), stable(20)));
    _ = try work.auditFull();
    try std.testing.expectError(error.Stale, work.apply(.{ .generation = generation, .base = 0, .next = 1 }));
}

fn topologyEdit(value: u32, names: []const []const u8, kind: values.SizeContainment, mode: values.WritingMode, principal: stage.Principal) TopologyChange {
    return .{ .container = stable(value), .names = names, .containment = kind, .writing_mode = mode, .principal = principal };
}

test "fixed-size name rebind is incremental, ordered, and unknown under negation" {
    const expect = std.testing.expectEqual;
    const nodes = [_]Node{
        fixtureNode(1, null, &.{"gauge"}, .inline_size, sized(320, 90)),
        fixtureNode(2, 1, &.{"other"}, .inline_size, sized(160, 55)),
        fixtureNode(3, 2, &.{}, .none, .absent),
        fixtureNode(4, null, &.{"isolated"}, .inline_size, sized(500, 70)),
        fixtureNode(5, 4, &.{}, .none, .absent),
    };
    const rules = [_]RuleEdge{
        .{ .subject = stable(3), .rule = stable(10), .source_order = 10, .layer_rank = 0, .prelude = "gauge (width > 240px)" },
        .{ .subject = stable(3), .rule = stable(11), .source_order = 11, .layer_rank = 1, .prelude = "gauge not (width > 240px)" },
        .{ .subject = stable(5), .rule = stable(12), .source_order = 12, .layer_rank = null, .prelude = "isolated (width > 240px)" },
    };
    const context: stage.Context = .{ .generation = generation, .scope = .complete_nearest_first, .root_font_px64 = 16 * 64 };
    var work = try Worklist.init(context, 0, &nodes, &rules);
    const states = [_]struct {
        seq: u64,
        edits: []const TopologyChange,
        outer: []const []const u8,
        inner: []const []const u8,
        owner: ?Id,
        yes: values.State,
        no: values.State,
    }{
        .{ .seq = 1, .edits = &.{topologyEdit(2, &.{"gauge"}, .inline_size, .horizontal, sized(160, 55))}, .outer = &.{"gauge"}, .inner = &.{"gauge"}, .owner = stable(2), .yes = .does_not_match, .no = .matches },
        .{ .seq = 2, .edits = &.{ topologyEdit(1, &.{"other"}, .inline_size, .horizontal, sized(320, 90)), topologyEdit(2, &.{"other"}, .inline_size, .horizontal, sized(160, 55)) }, .outer = &.{"other"}, .inner = &.{"other"}, .owner = null, .yes = .unknown, .no = .unknown },
        .{ .seq = 3, .edits = &.{topologyEdit(1, &.{"gauge"}, .inline_size, .horizontal, sized(320, 90))}, .outer = &.{"gauge"}, .inner = &.{"other"}, .owner = stable(1), .yes = .matches, .no = .does_not_match },
    };
    for (states) |step| {
        const r = try work.applyTopology(.{ .generation = generation, .base = step.seq - 1, .next = step.seq, .changes = step.edits });
        try expect(@as(usize, 2), r.affected_edges);
        try expect(@as(usize, 2), r.changed_bindings);
        try expect(@as(usize, 2), r.query.evaluations);
        try expect(@as(u32, 10), r.query.entries()[0].source_order);
        try expect(@as(u32, 11), r.query.entries()[1].source_order);
        try expect(step.owner, try work.selectedContainer(stable(3), stable(10)));
        try expect(step.yes, try work.get(stable(3), stable(10)));
        try expect(step.no, try work.get(stable(3), stable(11)));
        try expect(values.State.matches, try work.get(stable(5), stable(12)));
        _ = try work.auditFull();
        var rebuilt_nodes = nodes;
        rebuilt_nodes[0].fact.names = step.outer;
        rebuilt_nodes[1].fact.names = step.inner;
        const rebuilt = try Worklist.init(context, step.seq, &rebuilt_nodes, &rules);
        for (rules) |rule| {
            try expect(try rebuilt.get(rule.subject, rule.rule), try work.get(rule.subject, rule.rule));
            try expect(try rebuilt.selectedContainer(rule.subject, rule.rule), try work.selectedContainer(rule.subject, rule.rule));
        }
    }
    const noop = try work.applyTopology(.{ .generation = generation, .base = 3, .next = 4, .changes = states[2].edits });
    try expect(@as(usize, 0), noop.query.evaluations);
    try expect(@as(usize, 0), noop.affected_edges);
    const detached = try work.apply(.{ .generation = generation, .base = 4, .next = 5, .box_changes = &.{.{ .container = stable(2), .principal = sized(500, 55) }} });
    try expect(@as(usize, 0), detached.evaluations);
    const resize = try work.apply(.{ .generation = generation, .base = 5, .next = 6, .box_changes = &.{.{ .container = stable(1), .principal = sized(200, 90) }} });
    try expect(@as(usize, 2), resize.evaluations);
    try expect(values.State.does_not_match, try work.get(stable(3), stable(10)));
    _ = try work.auditFull();
}

test "unproved and stale topology edits roll back ownership and resize subscriptions" {
    const expect = std.testing.expectEqual;
    var work = try witness();
    const steered: TopologyChange = topologyEdit(2, &.{"main"}, .size, .horizontal, .{ .single = .{
        .inline_extent = .unresolved,
        .block_extent = .{ .used_content_px64 = 180 * 64 },
    } });
    try std.testing.expectError(error.Unproved, work.applyTopology(.{ .generation = generation, .base = 0, .next = 1, .changes = &.{
        topologyEdit(1, &.{"other"}, .size, .horizontal, sized(840, 240)), steered,
    } }));
    try std.testing.expectError(error.Stale, work.applyTopology(.{ .generation = generation + 1, .base = 0, .next = 1, .changes = &.{steered} }));
    try std.testing.expectError(error.Duplicate, work.applyTopology(.{ .generation = generation, .base = 0, .next = 1, .changes = &.{ steered, steered } }));
    try expect(@as(u64, 0), work.seq);
    try expect(@as(?Id, stable(1)), try work.selectedContainer(stable(4), stable(20)));
    try expect(values.State.matches, try work.get(stable(4), stable(20)));
    _ = try work.auditFull();
    const after = try work.apply(.{ .generation = generation, .base = 0, .next = 1, .box_changes = &.{.{ .container = stable(1), .principal = sized(450, 240) }} });
    try expect(@as(usize, 1), after.evaluations);
}

test "writing-mode-only topology update moves the inline resize subscription to the physical height" {
    const expect = std.testing.expectEqual;
    const nodes = [_]Node{
        fixtureNode(1, null, &.{"gauge"}, .size, sized(500, 300)),
        fixtureNode(2, 1, &.{}, .none, .absent),
    };
    const rules = [_]RuleEdge{
        .{ .subject = stable(2), .rule = stable(10), .source_order = 10, .layer_rank = null, .prelude = "gauge (inline-size = 300px)" },
        .{ .subject = stable(2), .rule = stable(11), .source_order = 11, .layer_rank = null, .prelude = "gauge (width = 500px)" },
    };
    const scope: stage.Context = .{ .generation = generation, .scope = .complete_nearest_first, .root_font_px64 = 16 * 64 };
    var work = try Worklist.init(scope, 0, &nodes, &rules);
    try expect(values.State.does_not_match, try work.get(stable(2), stable(10)));
    const r = try work.applyTopology(.{ .generation = generation, .base = 0, .next = 1, .changes = &.{
        topologyEdit(1, &.{"gauge"}, .size, .vertical, sized(300, 500)),
    } });
    try expect(@as(usize, 0), r.changed_bindings);
    try expect(@as(usize, 1), r.query.changed);
    try expect(values.State.matches, try work.get(stable(2), stable(10)));
    try expect(values.State.matches, try work.get(stable(2), stable(11)));
    const resize = try work.apply(.{ .generation = generation, .base = 1, .next = 2, .box_changes = &.{.{ .container = stable(1), .principal = sized(280, 500) }} });
    try expect(@as(usize, 1), resize.evaluations);
    try expect(@as(u32, 10), resize.entries()[0].rule.value);
    _ = try work.auditFull();
}
