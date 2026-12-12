//! Exact terminal Plan → native Block/Positioned input producer consumer.
//! Reuses the original normalized label/font inputs and actual source-owned
//! measure; never publishes a geometry ID, image, clip, or action.
const std = @import("std");
const layout = @import("layout");
const flow = @import("source_owned_grid_flow.zig");
const positional = @import("positioned.zig");
const plan_graph = @import("document_layout_links.zig");
const lease = @import("document_owner_lease.zig");
const execution = @import("document_owner_execution.zig");
const mixed = @import("verified_mixed_grid_owner.zig");
const partition = @import("steps_mixed_partition.zig");
const triplet = @import("step_triplet_grid.zig");
const panel = @import("owned_steps_code.zig");
pub const held = error.UnprovedExpandedStepsDescriptors;
const u = layout.subpixels_per_px;

pub const Inputs = struct {
    blocks: []const layout.Block,
    placements: []const positional.Placement,
    ranks: []const ?i64,
    ports: []const ?usize,
};

pub const Report = struct {
    generation: u64,
    logical: usize,
    warm_width: u32,
    positioned: usize = 0,
    detached: usize = 0,
    prose_all: usize = 0,
    prose_ok: usize = 0,
    rows_all: usize = 0,
    rows_ok: usize = 0,
    copy_all: usize = 0,
    copy_ok: usize = 0,
    first: ?anyerror = null,

    fn reject(r: *Report, e: anyerror) anyerror!void {
        // A resource failure isn't permission to continue charging more
        // sources, and cannot be relabeled as an unimplemented feature.
        if (e == error.OutOfMemory or e == error.DocumentOwnerLeaseBudget) return e;
        if (r.first == null) r.first = e;
    }

    pub fn firstHold(r: Report) []const u8 {
        return if (r.first) |e| @errorName(e) else "awaiting-real-outer-origin";
    }
};

fn add(a: usize, b: usize) !usize {
    return std.math.add(usize, a, b) catch return error.InputLimit;
}

fn mul(a: usize, b: usize) !usize {
    return std.math.mul(usize, a, b) catch return error.InputLimit;
}

pub noinline fn inspect(owner: *execution.Execution, native: *const partition.Partition, measured: *const flow.Proof, found: mixed.Candidate, inputs: Inputs, viewport: layout.Options) !Report {
    const issued = owner.issued orelse return held;
    const keys = issued.view();
    const expected = owner.steps_census orelse return held;
    if (owner.phase != .collected or keys.generation != native.generation or keys.keys.ptr != native.lease_keys.ptr or
        expected.original != native.order.len or expected.original != inputs.blocks.len or inputs.blocks.len != keys.keys.len or
        inputs.blocks.len != inputs.placements.len or inputs.blocks.len != inputs.ranks.len or inputs.blocks.len != inputs.ports.len or
        inputs.blocks.len <= layout.max_blocks or measured.count != native.count or native.count != found.complete_member_count or
        found.source != native.root_source or found.parent_source != native.parent_source or measured.width != found.inline_64)
        return held;
    const authority = if (measured.natural) |*value| switch (value.*) {
        .measured => |*v| v,
        .held => return held,
    } else return held;

    const slots = expected.original;
    const graph_bytes = try mul(slots, plan_graph.bytes_per_owner);
    const graph_work = try mul(slots, plan_graph.work_per_owner);
    try owner.chargeAt(.expanded_descriptors, graph_bytes, try add(graph_work, try mul(slots, 12)));
    const a = owner.allocator();
    var links = try plan_graph.build(a, inputs.blocks, inputs.placements, inputs.ports, .{ .bytes = graph_bytes, .work = graph_work });
    defer links.deinit(a);
    var out: Report = .{ .generation = keys.generation, .logical = slots, .warm_width = found.inline_64 };
    for (inputs.blocks, inputs.placements, keys.keys, 0..) |b, place, key, i| {
        if (key.slot != i or key.generation != keys.generation or b.id != key.identity.geometry) return held;
        for ([_]?usize{ b.flow_parent, b.admitted_flex_owner, b.grid_owner, place.parent, place.static_position_parent, place.owned_auto_port }) |edge| {
            if (edge) |target| if (target >= i) return held;
        }
        if (place.position != .static) out.positioned += 1;
        if (try links.resolve(.{ .original_slot = @intCast(i), .layout_id = b.id }) == null) out.detached += 1;
    }
    if (try add(links.survivor_count, out.detached) != slots) return held;

    // Use the exact complete sampled local solver. This basis is the
    // warm authored capture offer and isn't a finalized viewport offer.
    var cells: [18]triplet.Item = undefined;
    if (native.count != cells.len) return held;
    const solve = try native.direct_solve.solve(found.inline_64, &cells);
    if (solve.block_size != authority.block) return held;
    for (cells, 0..) |cell, member| {
        if (native.groups[member].source != cell.source_id) return held;
        switch (member % 3) {
            0 => {}, // Badge interrupted border overlap stays an independent formatter.
            1 => {
                out.prose_all += 1;
                if (formatProse(owner, native, inputs, member, cell, authority.prose[member / 3], viewport)) |_| {
                    out.prose_ok += 1;
                } else |e| try out.reject(e);
            },
            2 => {
                const original = authority.panels[member / 3];
                const material = original.material orelse return held;
                if (material.source != original.source or material.inline_size != cell.used.width or
                    material.count != original.lines or material.block_size > cell.used.height or
                    material.count > material.rows.len) return held;
                out.copy_all += 1;
                if (proveCopy(native, keys, inputs, member, material)) |_| {
                    out.copy_ok += 1;
                } else |e| try out.reject(e);
                for (material.rows[0..material.count]) |row| {
                    out.rows_all += 1;
                    if (formatCodeRow(owner, native, keys, inputs, member, row, viewport)) |_| {
                        out.rows_ok += 1;
                    } else |e| try out.reject(e);
                }
            },
            else => unreachable,
        }
    }
    return out;
}

fn staticOffset(v: ?typeOfOffset) bool {
    if (v) |n| return n == .auto or (n == .px and n.px == 0);
    return true;
}
const typeOfOffset = @import("cascade").Offset;

fn flowOnly(p: positional.Placement) bool {
    return (p.position == .static or (p.position == .relative and
        staticOffset(p.top) and staticOffset(p.right) and staticOffset(p.bottom) and staticOffset(p.left))) and
        p.level == null and p.owned_auto_port == null and !p.inline_static_block_start;
}

fn localIndex(p: ?partition.Partition.Parent) !?usize {
    return if (p) |v| switch (v) {
        .local => |index| index,
        .outer_grid => held,
    } else null;
}

fn formatProse(owner: *execution.Execution, map: *const partition.Partition, input: Inputs, member: usize, cell: triplet.Item, expected_height: u32, opt: layout.Options) !void {
    const group = map.groups[member];
    const count = group.output.count;
    if (count == 0 or count > layout.grid_area_flow_child_limit or expected_height == 0 or expected_height > cell.used.height)
        return error.UnprovedExpandedProseFlow;
    const row_work = try mul(count, count + 16);
    const bytes = try mul(count, @sizeOf(layout.Block));
    try owner.chargeAt(.expanded_descriptors, bytes, row_work);
    const a = owner.allocator();
    const local = try a.alloc(layout.Block, count);
    defer a.free(local);
    var text_bytes: usize = 0;
    for (local, 0..) |*dest, i| {
        const item = try map.input(input.blocks, member, i);
        if (!flowOnly(input.placements[item.original_slot]) or input.ports[item.original_slot] != null or
            item.flex_parent != null or item.layout_input.kind != .text)
            return error.UnprovedExpandedProseFlow;
        dest.* = item.layout_input.*;
        text_bytes = try add(text_bytes, dest.text.len);
        if (i == 0) {
            const root = item.grid_parent orelse return held;
            if (root != .outer_grid or root.outer_grid != map.root_slot or item.flow_parent != null or
                dest.grid_item == null or !dest.flex_item or dest.id != cell.source_id or dest.text.len != 0 or
                (dest.grid_inline_self != null and dest.grid_inline_self.? != .stretch) or
                !std.meta.eql(dest.margin, layout.Margins{}) or
                !std.meta.eql(dest.padding orelse layout.Insets{}, layout.Insets{}) or
                !std.meta.eql(dest.border_edges orelse positional.uniformInsets(dest.border_width), layout.Insets{}))
                return error.UnprovedExpandedProseFlow;
            // The retained authored Block still owns the Grid item. This
            // private copy represents its external already validated area,
            // not the layout/paint identity consumed by the original grid.
            dest.grid_owner = null;
            dest.grid_item = null;
            dest.flex_item = false;
        } else {
            if (item.grid_parent != null or item.flow_parent == null) return error.UnprovedExpandedProseFlow;
            dest.flow_parent = try localIndex(item.flow_parent);
        }
        // Native Grid-area flow is the existing width-qualified plain flow.
        // The lower engine still checks every width/metric/effect guard.
        dest.owned_grid_flow_leaf = true;
    }
    try owner.chargeAt(.expanded_descriptors, 0, text_bytes);
    var output = try layout.settleGridAreaFlow(a, local, cell.used.width, opt);
    defer output.deinit();
    const root = output.boxes[0];
    const v = root.precise orelse layout.VerticalGeometry.fromRect(root.rect);
    if (v.height_64 != expected_height or v.y_64 != 0 or root.id != cell.source_id or root.actionable)
        return error.UnprovedExpandedProseFlow;
}

fn lookup(keys: lease.View, map: *const partition.Partition, member: usize, source: u32) !usize {
    const key = try keys.forGeometry(source);
    if (key.identity.role != .authored or key.identity.source != source or key.generation != map.generation) return held;
    const range = map.groups[member].output;
    const within = map.within_context[key.slot];
    if (within >= range.count or map.order[range.start + within] != key.slot) return held;
    return key.slot;
}

fn formatCodeRow(owner: *execution.Execution, map: *const partition.Partition, keys: lease.View, input: Inputs, member: usize, row: panel.Row, opt: layout.Options) !void {
    const slot = try lookup(keys, map, member, @as(u32, row.node) + 1);
    var text = input.blocks[slot];
    const used = row.position orelse return error.UnprovedExpandedPreFlow;
    if (input.ports[slot] != null or !flowOnly(input.placements[slot]) or text.kind != .text or
        text.white_space != .pre or text.flex_item or text.grid_item != null or text.admitted_flex_owner != null or
        text.grid_owner != null or text.flow_parent == null or !std.meta.eql(text.margin, layout.Margins{}))
        return error.UnprovedExpandedPreFlow;
    const same_scope = try lookup(keys, map, member, input.blocks[text.flow_parent.?].id);
    if (same_scope != text.flow_parent.?) return held;
    // Explicit independent scroll-inline aperture supplied by the
    // native PRE layout/real layout source, not the visual clipping width.
    text.flow_parent = null;
    text.owned_grid_flow_leaf = true;
    try owner.chargeAt(.expanded_descriptors, 0, try add(text.text.len, 16));
    var result = try layout.settleGridAreaFlow(owner.allocator(), &.{text}, used.box.w, opt);
    defer result.deinit();
    if (result.boxes[0].id != used.id or result.lines.len != @intFromBool(row.natural_width != 0))
        return error.UnprovedExpandedPreFlow;
    if (result.lines.len != 0) {
        const line = result.lines[0];
        const font = line.font orelse return error.UnprovedExpandedPreFlow;
        if (line.node_id != used.id or line.byte_start != 0 or line.byte_end != text.text.len or font.face_id == 0 or
            font.advance_64 != row.natural_width or font.line_height_64 > row.block_size)
            return error.UnprovedExpandedPreFlow;
    }
}

fn requiredPx(v: ?typeOfOffset) !i64 {
    const n = v orelse return error.UnprovedExpandedCopyAxis;
    if (n != .px) return error.UnprovedExpandedCopyAxis;
    return @as(i64, (try positional.used(n, null)) orelse return error.UnprovedExpandedCopyAxis) * u;
}

fn proveCopy(map: *const partition.Partition, keys: lease.View, input: Inputs, member: usize, material: *const panel.Result) !void {
    const copy = material.copy_material orelse return error.UnprovedExpandedCopyAxis;
    const own = try lookup(keys, map, member, @as(u32, material.header) + 1);
    const shell = try lookup(keys, map, member, @as(u32, material.shell) + 1);
    const button = try lookup(keys, map, member, @as(u32, copy.button) + 1);
    const port = try lookup(keys, map, member, @as(u32, material.pre) + 1);
    if (button != map.copy_slots[member / 3].button or port != map.copy_slots[member / 3].pre or
        copy.header != material.header or copy.disabled or !flowOnly(input.placements[own]) or
        input.placements[own].position != .relative or input.blocks[own].flow_parent != shell or
        input.blocks[button].kind != .control or input.blocks[button].disabled or
        input.placements[button].parent != own or input.placements[button].position != .absolute or
        input.placements[button].level != copy.layer or input.ports[button] != null)
        return error.UnprovedExpandedCopyAxis;
    const placed = input.placements[button];
    if (placed.left != null and placed.left.? != .auto or placed.bottom != null and placed.bottom.? != .auto or
        placed.static_position_parent != null or placed.inline_static_block_start or placed.auto_left or placed.auto_right or
        placed.auto_top or placed.auto_bottom or !std.meta.eql(input.blocks[button].margin, layout.Margins{}))
        return error.UnprovedExpandedCopyAxis;
    const host = input.blocks[own];
    if (host.text.len != 0 or host.content_width != null or host.relative_width != null or host.fractional_width != null or
        !std.meta.eql(host.margin, layout.Margins{}) or !std.meta.eql(host.padding orelse layout.Insets{}, layout.Insets{}) or
        !std.meta.eql(host.border_edges orelse positional.uniformInsets(host.border_width), layout.Insets{}))
        return error.UnprovedExpandedCopyAxis;
    const pad = input.blocks[shell].padding orelse return error.UnprovedExpandedCopyAxis;
    const bounds = input.blocks[button];
    if (!std.meta.eql(bounds.padding orelse layout.Insets{}, layout.Insets{}) or
        !std.meta.eql(bounds.border_edges orelse positional.uniformInsets(bounds.border_width), layout.Insets{}))
        return error.UnprovedExpandedCopyAxis;
    const w = try mul(bounds.content_width orelse return error.UnprovedExpandedCopyAxis, u);
    const h = try mul(bounds.content_height orelse return error.UnprovedExpandedCopyAxis, u);
    const outer_inline = @as(i64, material.inline_size);
    const header_right = outer_inline - @as(i64, pad.right) * u;
    const button_x = header_right - @as(i64, @intCast(w)) - try requiredPx(placed.right);
    const button_y = @as(i64, pad.top) * u + try requiredPx(placed.top);
    if (button_x < 0 or button_y < 0 or
        copy.control.x != button_x or copy.control.y != button_y or copy.control.w != w or copy.control.h != h)
        return error.UnprovedExpandedCopyAxis;
    // Actual source stamp only: do not install an action or SVG shape.
    const rank = input.ranks[button] orelse placed.paintOrder();
    if (rank <= (input.ranks[port] orelse input.placements[port].paintOrder()))
        return error.UnprovedExpandedCopyAxis;
}
