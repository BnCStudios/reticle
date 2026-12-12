//! Exact document-sized slot partition around a proved mixed Steps Grid.
//! The small item limit applies to actual direct Grid members only. It
//! never limits the document or lets unmeasured participants disappear.
const std = @import("std");
const dom = @import("dom");
const css = @import("cascade");
const layout = @import("layout");
const execution_api = @import("document_owner_execution.zig");
const mixed_owner = @import("verified_mixed_grid_owner.zig");
const lease = @import("document_owner_lease.zig");
const source = @import("source_owned_grid_flow.zig");
const grid = @import("step_triplet_grid.zig");
const binding = @import("source_attachment.zig");
const limit = @import("nested_steps_owner.zig").max_roster;
pub const held = error.UnprovedCountedMixedFlow;
const outer: u8 = 254;
const root: u8 = 255;

pub const SlotRange = struct {
    start: usize,
    count: usize,
    pub fn slice(r: SlotRange, slots: []const usize) []const usize {
        return slots[r.start..][0..r.count];
    }
};

pub const Group = struct {
    source: u32 = 0,
    principal: usize = 0,
    output: SlotRange = .{ .start = 0, .count = 0 },
};

pub const Partition = struct {
    allocator: std.mem.Allocator,
    order: []usize,
    scopes: []u8,
    within_context: []usize,
    outside: SlotRange,
    groups: [limit]Group,
    count: usize,
    root_slot: usize,
    root_source: u32,
    generation: u64,
    source_count: usize,
    lease_keys: []const lease.Key,
    parent_slot: usize,
    parent_source: u32,
    copy_slots: [limit / 3]struct { pre: usize, button: usize },
    direct_solve: *const grid.Replay,

    pub fn deinit(self: *Partition) void {
        self.allocator.free(self.within_context);
        self.allocator.free(self.scopes);
        self.allocator.free(self.order);
        self.* = undefined;
    }

    pub const OuterSolve = struct {
        partition: *const Partition,
        source_slots: []const usize,
        projected: []layout.Block,
        measured: layout.CountedOuterLayout,

        pub fn deinit(self: *OuterSolve) void {
            const a = self.measured.allocator;
            self.measured.deinit();
            a.free(self.projected);
            self.* = undefined;
        }

        /// Gives each native child formatter its actual used track
        /// aperture, in the same original root's local document flow.
        /// Body phase must compose its normal origin before public output.
        pub fn directApertures(self: *const OuterSolve, cells: []grid.Item) !layout.CountedOuterLayout.UsedRoot {
            const base = try self.measured.measuredRoot();
            if (cells.len != self.partition.count) return held;
            const placed = try self.partition.direct_solve.solve(base.offer.content_inline_64, cells);
            if (placed.block_size != base.height_64) return held;
            for (cells, self.partition.groups[0..self.partition.count]) |cell, group| {
                if (cell.source_id != group.source) return held;
            }
            return base;
        }
    };

    /// Narrow typed crossing of the lower layout boundary. All input keys,
    /// including generated and anonymous owners, must still be live in the
    /// same issued transaction. This does not bind a partial tape as Frame.
    pub noinline fn solveOuter(self: *const Partition, execution: *execution_api.Execution, blocks: []const layout.Block, candidate: mixed_owner.Candidate, body_content_options: layout.Options, call_limit: layout.CountedOuterBudget) !OuterSolve {
        const issued = execution.issued orelse return held;
        const keys = issued.view();
        if (execution.phase != .collected or keys.generation != self.generation or keys.source_count != self.source_count or
            keys.keys.len != self.order.len or keys.keys.ptr != self.lease_keys.ptr or blocks.len != self.order.len or
            candidate.source != self.root_source or candidate.live_parent_slot != self.parent_slot or
            candidate.parent_source != self.parent_source or self.parent_slot >= blocks.len or
            self.parent_source != blocks[self.parent_slot].id or
            candidate.complete_member_count != self.count or self.outside.count > call_limit.owners or self.outside.count == 0)
            return held;
        for (blocks, keys.keys, 0..) |block, key, i| {
            if (key.slot != i or key.generation != self.generation or key.identity.geometry != block.id) return held;
        }
        const original = &blocks[self.root_slot];
        if (original.flow_parent != candidate.live_parent_slot or !candidate.usesTemplate(original.grid_template orelse return held))
            return held;
        const native_order = self.outside.slice(self.order);
        var native_text_bytes: usize = 0;
        for (native_order) |slot| native_text_bytes = try plus(native_text_bytes, blocks[slot].text.len);
        const due = try layout.countedOuterRosterCost(native_order.len, native_text_bytes);
        const projection_bytes = try cost(layout.Block, native_order.len);
        // Check the whole overlap and reserve actual work, then use the same
        // execution allocator to account for every live requested byte.
        if (try plus(projection_bytes, due.bytes) > call_limit.bytes or due.work > call_limit.work) return held;
        try execution.chargeAt(.counted_outer, try plus(projection_bytes, due.bytes), try plus(due.work, try plus(blocks.len, native_order.len)));
        const a = execution.allocator();
        const projected = try a.alloc(layout.Block, native_order.len);
        errdefer a.free(projected);
        for (native_order, projected, 0..) |slot, *out, i| {
            out.* = blocks[slot];
            out.flow_parent = try self.outerParent(slot, out.flow_parent);
            out.admitted_flex_owner = try self.outerParent(slot, out.admitted_flex_owner);
            out.grid_owner = try self.outerParent(slot, out.grid_owner);
            if (i != self.within_context[slot]) return held;
        }
        var measured = try layout.prepareCountedOuter(a, projected, body_content_options, .{
            .generation = self.generation,
            .parent = candidate.parent_source,
            .source = self.root_source,
            .ctx = self,
            .reflow = reflowAtRootOffer,
        }, .{ .owners = call_limit.owners, .bytes = call_limit.bytes - projection_bytes, .work = call_limit.work });
        errdefer measured.deinit();
        const joined = try measured.measuredRoot();
        if (joined.offer.content_inline_64 != candidate.inline_64 or joined.height_64 != candidate.final_block_64)
            return held;
        return .{ .partition = self, .source_slots = native_order, .projected = projected, .measured = measured };
    }

    fn outerParent(self: *const Partition, child: usize, maybe: ?usize) !?usize {
        const parent = maybe orelse return null;
        if (parent >= child or self.scopes[parent] != outer or self.within_context[parent] >= self.within_context[child])
            return held;
        return self.within_context[parent];
    }

    fn reflowAtRootOffer(raw: *const anyopaque, offer: layout.CountedOuterGrid.Offer) ?u32 {
        const part: *const Partition = @ptrCast(@alignCast(raw));
        if (offer.source != part.root_source or offer.parent != part.parent_source or offer.generation != part.generation or offer.parent_inline_64 == 0) return null;
        var used: [limit]grid.Item = undefined;
        const result = part.direct_solve.solve(offer.content_inline_64, used[0..part.count]) catch return null;
        for (used[0..part.count], part.groups[0..part.count]) |cell, group| {
            if (cell.source_id != group.source) return null;
        }
        return result.block_size;
    }

    pub const Parent = union(enum) {
        // Index in the same physical formatting context.
        local: usize,
        // Explicit authored grid boundary retained by the outer solver.
        // A solver must bind its actual used aperture, never clear it
        // or reuse a remembered width from another viewport.
        outer_grid: usize,
    };

    pub const Projected = struct {
        original_slot: usize,
        layout_input: *const layout.Block,
        flow_parent: ?Parent,
        flex_parent: ?Parent,
        grid_parent: ?Parent,
    };

    pub fn input(self: *const Partition, blocks: []const layout.Block, member: usize, local: usize) !Projected {
        if (member >= self.count or blocks.len != self.order.len) return held;
        const range = self.groups[member].output;
        if (local >= range.count) return held;
        const global_slot = self.order[range.start + local];
        if (self.within_context[global_slot] != local) return held;
        const native = &blocks[global_slot];
        if (local == 0 and (native.id != self.groups[member].source or native.grid_owner != self.root_slot))
            return held;
        return .{
            .original_slot = global_slot,
            .layout_input = native,
            .flow_parent = try self.inputParent(global_slot, member, native.flow_parent, false),
            .flex_parent = try self.inputParent(global_slot, member, native.admitted_flex_owner, false),
            .grid_parent = try self.inputParent(global_slot, member, native.grid_owner, local == 0),
        };
    }

    fn inputParent(self: *const Partition, from: usize, member: usize, owner: ?usize, is_grid_principal: bool) !?Parent {
        const target = owner orelse return null;
        if (target >= from) return held;
        if (target == self.root_slot and is_grid_principal) return .{ .outer_grid = target };
        if (self.scopes[target] != member) return held;
        return .{ .local = self.within_context[target] };
    }

    pub fn checkCell(boxes: anytype, owner: usize, witness: grid.Item, origin: binding.Rect64) !binding.Rect64 {
        if (owner >= boxes.len) return held;
        const got = &boxes[owner];
        if (!binding.stableSource(got.source_node, got.geometry, witness.source_id)) return held;
        const b = witness.used;
        const expected: binding.Rect64 = .{
            .x = std.math.add(u32, origin.x, b.x) catch return held,
            .y = std.math.add(u32, origin.y, b.y) catch return held,
            .width = b.width,
            .height = b.height,
        };
        if (!std.meta.eql(try binding.usedRect(got.geometry), expected)) return held;
        return expected;
    }

    /// Geometry emitted by the existing normal root/body solve must
    /// agree with a new run of the real, width-bound native Grid track
    /// solver. This does not replace geometry or reorder styled slots.
    pub noinline fn bindPhysical(self: *const Partition, view: anytype, keys: lease.View) !void {
        if (view.boxes.len != self.order.len or keys.keys.len != self.order.len or
            self.root_slot >= view.boxes.len or self.count != self.direct_solve.count or
            keys.generation != self.generation or keys.source_count != self.source_count)
            return held;
        const owner = &view.boxes[self.root_slot];
        if (!binding.stableSource(owner.source_node, owner.geometry, self.root_source) or owner.geometry.actionable) return held;
        const physical = try binding.usedRect(owner.geometry);
        var measured: [limit]grid.Item = undefined;
        const result = try self.direct_solve.solve(physical.width, measured[0..self.count]);
        if (result.block_size != physical.height) return held;
        for (self.groups[0..self.count], measured[0..self.count]) |g, expected| {
            if (g.source != expected.source_id or g.output.count == 0 or g.output.slice(self.order)[0] != g.principal)
                return held;
            _ = try checkCell(view.boxes, g.principal, expected, physical);
        }
        for (view.boxes, keys.keys, 0..) |*observed, key, slot| {
            const expected_source: u32 = switch (key.identity.role) {
                .authored => key.identity.source,
                .generated => 0,
                .anonymous => key.identity.geometry,
            };
            if (key.slot != slot or key.generation != self.generation or observed.geometry.id != key.identity.geometry or
                observed.source_node != expected_source)
                return held;
        }
        for (self.copy_slots[0 .. self.count / 3], 0..) |pair, panel| {
            const scope: u8 = @intCast(3 * panel + 2);
            if (self.scopes[pair.pre] != scope or self.scopes[pair.button] != scope or
                !view.boxes[pair.button].control or view.boxes[pair.button].disabled or
                view.boxes[pair.pre].paint_order > view.boxes[pair.button].paint_order or
                (view.boxes[pair.pre].paint_order == view.boxes[pair.button].paint_order and pair.pre >= pair.button))
                return held;
        }
    }
};

fn plus(a: usize, b: usize) !usize {
    return std.math.add(usize, a, b) catch held;
}
fn cost(comptime T: type, n: usize) !usize {
    return std.math.mul(usize, @sizeOf(T), n) catch held;
}

pub fn workspaceBytes(doc_count: usize, owners: usize) !usize {
    const index_bytes = try cost(usize, owners);
    return plus(try cost(u8, doc_count), try plus(try cost(u8, owners), try plus(index_bytes, index_bytes)));
}

fn validParent(scopes: []const u8, current: usize, member: u8, maybe: ?usize, allow_root: bool) bool {
    const p = maybe orelse return true;
    return p < current and (scopes[p] == member or (allow_root and scopes[p] == root));
}

/// Only a finalized parser/Plan transaction and the same just-issued
/// generation can produce the partition. Passing stylesheet counts,
/// fake rectangles, hard-coded descendant ranges or isolated HTML
/// fragments cannot infer this global owner roster.
pub noinline fn collect(a: std.mem.Allocator, doc: dom.Document, actual_root_slot: usize, measured: *const source.Proof, issued: lease.View, plans: anytype, states: anytype, byte_limit: usize) !Partition {
    if (plans.len == 0 or plans.len != issued.keys.len or states.len != doc.nodes.len or doc.nodes.len != issued.source_count or
        actual_root_slot >= plans.len or issued.generation == 0 or measured.owner >= doc.nodes.len or measured.count == 0 or
        measured.count > limit or measured.count % 3 != 0 or try workspaceBytes(doc.nodes.len, plans.len) > byte_limit)
        return held;
    const root_source = @as(u32, measured.owner) + 1;
    const natural = if (measured.natural) |*outcome| switch (outcome.*) {
        .held => return held,
        .measured => |*v| v,
    } else return held;
    const solver = natural.solve_tape orelse return held;
    if (!solver.usable or solver.count != measured.count or plans[actual_root_slot].id != root_source or
        states[measured.owner].owner != null or states[measured.owner].grid_parent != actual_root_slot)
        return held;
    const docs = try a.alloc(u8, doc.nodes.len);
    defer a.free(docs);
    const by_slot = try a.alloc(u8, plans.len);
    errdefer a.free(by_slot);
    const order = try a.alloc(usize, plans.len);
    errdefer a.free(order);
    const local_slots = try a.alloc(usize, plans.len);
    errdefer a.free(local_slots);
    var out: Partition = .{
        .allocator = a,
        .order = order,
        .scopes = by_slot,
        .within_context = local_slots,
        .outside = .{ .start = 0, .count = 0 },
        .groups = @splat(.{}),
        .count = measured.count,
        .root_slot = actual_root_slot,
        .root_source = root_source,
        .generation = issued.generation,
        .source_count = issued.source_count,
        .lease_keys = issued.keys,
        .parent_slot = measured.parent.plan_slot,
        .parent_source = measured.parent.plan_source,
        .copy_slots = undefined,
        .direct_solve = solver,
    };
    var next_member: usize = 0;
    for (doc.nodes, docs, 0..) |node, *scope, i| {
        if (node.parent) |p| if (p >= i) return held;
        if (i == measured.owner) {
            scope.* = root;
        } else if (node.parent) |p| {
            const inherited = docs[p];
            if (inherited != root) {
                scope.* = inherited;
            } else if (node.kind == .text) {
                // No direct renderable anonymous track is admitted there.
                if (dom.trim(node.value).len != 0) return held;
                scope.* = root;
            } else {
                const wanted = @as(u32, @intCast(i)) + 1;
                if (next_member >= measured.count or measured.members[next_member].source_id != wanted or
                    natural.members[next_member].source_id != wanted or solver.source[next_member].id != wanted)
                    return held;
                const pslot = states[i].owner orelse return held;
                if (pslot >= plans.len or pslot <= actual_root_slot or plans[pslot].id != wanted)
                    return held;
                out.groups[next_member] = .{ .source = wanted, .principal = pslot, .output = .{ .start = 0, .count = 0 } };
                scope.* = @intCast(next_member);
                next_member += 1;
            }
        } else scope.* = outer;
    }
    if (next_member != measured.count) return held;
    for (plans, issued.keys, 0..) |*part, key, i| {
        if (key.slot != i or key.generation != issued.generation or part.id != key.identity.geometry or
            key.identity.source > docs.len) return held;
        if (key.identity.role == .anonymous) {
            if (!part.anonymous_body or key.identity.source != 0) return held;
            by_slot[i] = outer;
        } else {
            if (key.identity.source == 0 or part.generated != (key.identity.role == .generated)) return held;
            const scope = docs[key.identity.source - 1];
            if (scope == root and (i != actual_root_slot or key.identity.role != .authored or key.identity.source != root_source)) return held;
            by_slot[i] = scope;
        }
        const scope = by_slot[i];
        if (scope == outer or scope == root) {
            for ([_]?usize{ part.flow_parent, part.grid_owner, part.admitted_flex_owner }) |maybe| {
                const parent = maybe orelse continue;
                if (parent >= i or (by_slot[parent] != outer and by_slot[parent] != root)) return held;
            }
            out.outside.count += 1;
            continue;
        }
        if (scope >= measured.count) return held;
        const g = &out.groups[scope];
        const is_principal = i == g.principal;
        if (g.output.count == 0 and !is_principal) return held;
        if (is_principal and (part.grid_owner != actual_root_slot or part.grid_item == null or part.flow_parent != null or
            part.admitted_flex_owner != null or !part.flex_item or part.generated or key.identity.source != g.source))
            return held;
        if (!validParent(by_slot, i, scope, part.flow_parent, false) or
            !validParent(by_slot, i, scope, part.admitted_flex_owner, false) or
            !validParent(by_slot, i, scope, part.grid_owner, is_principal))
            return held;
        const position = part.style.position orelse css.Position.static;
        if (position == .fixed or position == .sticky) return held;
        if (position == .absolute and
            (part.positioned_parent == null or !validParent(by_slot, i, scope, part.positioned_parent, false)))
            return held;
        g.output.count += 1;
    }

    var end: usize = out.outside.count;
    var next: [limit]usize = undefined;
    for (out.groups[0..out.count], next[0..out.count]) |*part, *slot| {
        if (part.output.count == 0) return held;
        part.output.start = end;
        slot.* = end;
        end = try plus(end, part.output.count);
    }
    if (end != order.len) return held;
    var outside_next: usize = 0;
    for (by_slot, 0..) |scope, i| {
        if (scope == outer or scope == root) {
            local_slots[i] = outside_next;
            order[outside_next] = i;
            outside_next += 1;
        } else {
            local_slots[i] = next[scope] - out.groups[scope].output.start;
            order[next[scope]] = i;
            next[scope] += 1;
        }
    }
    if (outside_next != out.outside.count) return held;
    for (out.groups[0..out.count], next[0..out.count]) |p, consumed| {
        if (consumed != p.output.start + p.output.count) return held;
    }
    for (natural.panels[0 .. out.count / 3], 0..) |panel, i| {
        const expected_scope: u8 = @intCast(i * 3 + 2);
        const retained = panel.material orelse return held;
        const copy = retained.copy_material orelse return held;
        if (panel.source + @as(u32, 1) != out.groups[expected_scope].source or
            copy.button != panel.copy or copy.header != retained.header or retained.pre != panel.pre or
            panel.pre >= states.len or panel.copy >= states.len or copy.header >= states.len)
            return held;
        const pre = states[panel.pre].owner orelse return held;
        const action = states[panel.copy].owner orelse return held;
        const header = states[copy.header].owner orelse return held;
        if (pre >= plans.len or action >= plans.len or header >= plans.len or by_slot[pre] != expected_scope or
            by_slot[action] != expected_scope or by_slot[header] != expected_scope or
            plans[pre].id != @as(u32, panel.pre) + 1 or plans[action].id != @as(u32, panel.copy) + 1 or
            plans[header].id != @as(u32, copy.header) + 1 or plans[action].positioned_parent != header or
            plans[pre].white_space != .pre or !plans[action].block or plans[action].disabled)
            return held;
        out.copy_slots[i] = .{ .pre = pre, .button = action };
    }
    return out;
}

test "counted mixed work charges global slots rather than one direct row count" {
    try std.testing.expectEqual(@as(usize, 655 + 513 * (1 + 2 * @sizeOf(usize))), try workspaceBytes(655, 513));
    try std.testing.expectError(held, workspaceBytes(80, std.math.maxInt(usize)));
    const slots = [_]usize{ 5, 9, 14, 22, 37, 513 };
    const group: SlotRange = .{ .start = 2, .count = 3 };
    try std.testing.expectEqualSlices(usize, &.{ 14, 22, 37 }, group.slice(&slots));
}
