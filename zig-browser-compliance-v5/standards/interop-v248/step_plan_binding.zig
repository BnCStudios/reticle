//! Pure source/Plan proof for one nested Grid compound. No CSS or paint
//! privileges follow from this receipt, nor does it consume any DOM nodes.
const std = @import("std");
const dom = @import("dom");
const layout = @import("layout");
const source = @import("step_outer_source.zig");

pub const Slot = struct {
    id: u32,
    flow_parent: ?usize = null,
    grid_owner: ?usize = null,
    ordinary: bool = false,
    flow_leaf: bool = false,
    flow_root: bool = false,
    centered_grid: bool = false,
};
pub const Read = struct {
    ctx: *const anyopaque,
    at: *const fn (*const anyopaque, usize) Slot,
    count: usize,
    fn get(self: Read, index: usize) Slot {
        return self.at(self.ctx, index);
    }
};
pub const Proof = struct {
    roster: source.Roster,
    parent: u16,
    parent_plan: usize,
    flow_root: u16,
    centered_grid: u16,
    existing_root_members: usize,
    existing_plans: usize,

    /// Use only after normal typed CSS/provider proof; this authenticates
    /// projection identity and a terminal normal-flow role, not the callback.
    pub fn project(self: Proof, parent: layout.Block, candidate: layout.Block, payload: *const layout.OwnedGridNestedContent) ?layout.Block {
        if (parent.id != @as(u32, self.parent) + 1 or !parent.owned_grid_flow_leaf or
            candidate.id != @as(u32, self.roster.owner.first) + 1 or candidate.flow_parent != self.parent_plan or
            !candidate.owned_grid_flow_leaf or candidate.owned_grid_flow_root or candidate.grid_owner != null or
            candidate.grid_item != null or candidate.grid_template != null or candidate.flex_item or candidate.text.len != 0 or
            candidate.owned_grid_nested_content != null or payload.source_id != candidate.id or payload.parent_id != parent.id)
            return null;
        var bound = candidate;
        bound.owned_grid_nested_content = payload;
        return bound;
    }
};

const Error = source.Error || error{UnprovedLivePlan};
fn matches(doc: dom.Document, read: Read, index: usize, dom_id: u16) bool {
    return index < read.count and dom_id < doc.nodes.len and read.get(index).id == @as(u32, dom_id) + 1;
}

pub fn capture(doc: dom.Document, host: u16, inherited_owner: ?usize, read: Read) Error!Proof {
    if (host >= doc.nodes.len or read.count == 0) return error.UnprovedLivePlan;
    const parent = doc.nodes[host].parent orelse return error.UnprovedLivePlan;
    const parent_plan = inherited_owner orelse return error.UnprovedLivePlan;
    if (!matches(doc, read, parent_plan, parent) or !dom.eq(doc.nodes[parent].value, "section"))
        return error.UnprovedLivePlan;
    const first = read.get(parent_plan);
    if (!first.ordinary or !first.flow_leaf or first.flow_root) return error.UnprovedLivePlan;
    var current = parent_plan;
    var dom_id = parent;
    for (0..12) |_| {
        const child = read.get(current);
        const source_parent = doc.nodes[dom_id].parent orelse return error.UnprovedLivePlan;
        if (child.flow_parent) |slot| {
            if (!child.flow_leaf or slot >= current or !matches(doc, read, slot, source_parent)) return error.UnprovedLivePlan;
            current = slot;
            dom_id = source_parent;
        } else {
            const grid_plan = child.grid_owner orelse return error.UnprovedLivePlan;
            if (!child.flow_root or grid_plan >= current or !matches(doc, read, grid_plan, source_parent) or
                !read.get(grid_plan).centered_grid)
                return error.UnprovedLivePlan;
            const roster = try source.collect(doc, host);
            if (roster.len != roster.triplets.len) return error.UnprovedStepsOwner;
            var members: usize = 0;
            for ((current + 1)..read.count) |start| {
                if (!read.get(start).flow_leaf) continue;
                var at = start;
                while (read.get(at).flow_parent) |up| {
                    if (up >= at) return error.UnprovedLivePlan;
                    if (up == current) {
                        members += 1;
                        break;
                    }
                    if (!read.get(up).flow_leaf) break;
                    at = up;
                }
            }
            return .{ .roster = roster, .parent = parent, .parent_plan = parent_plan, .flow_root = dom_id,
                .centered_grid = source_parent, .existing_root_members = members, .existing_plans = read.count };
        }
    }
    return error.UnprovedLivePlan;
}
