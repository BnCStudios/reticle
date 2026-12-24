const std = @import("std");
const box = @import("box.zig");
const style_mod = @import("style.zig");
const sizing = @import("sizing.zig");

const Rect = box.Rect;
const Size = box.Size;
const NodeId = box.NodeId;
const Color = box.Color;
const LayoutStyle = style_mod.LayoutStyle;
const TextFont = @import("text_measure.zig").TextFont;
const invalid_node = box.invalid_node;
const sanitizeNonNeg = sizing.sanitizeNonNeg;
const LayoutError = box.LayoutError;
const max_nodes = box.max_nodes;
const max_children_per_node = box.max_children_per_node;
const max_depth = box.max_depth;
const max_line_runs = box.max_line_runs;

pub const ScrollBoxMetrics = struct {
    client_width: f32 = 0,
    client_height: f32 = 0,
    scroll_width: f32 = 0,
    scroll_height: f32 = 0,
    scroll_left: f32 = 0,
    scroll_top: f32 = 0,
    max_scroll_x: f32 = 0,
    max_scroll_y: f32 = 0,
};

pub const NodeKind = enum {
    document,
    element,
    text,
    image,
};

pub const BoxGeom = struct {
    content: Rect = .{},
    padding: Rect = .{},
    border: Rect = .{},
    margin: Rect = .{},
    clip: ?Rect = null,
    scroll_offset: Size = .{},
    scroll_size: Size = .{},
    baseline: f32 = 0,
    /// Relative offset applied during positioning pass (kept separate so layout can rerun cleanly).
    rel_dx: f32 = 0,
    rel_dy: f32 = 0,
    /// Sticky offset currently applied to this node's subtree so scroll updates can recompute cleanly.
    sticky_dx: f32 = 0,
    sticky_dy: f32 = 0,
};

pub const LineRun = struct {
    node_id: NodeId,
    text: []const u8,
    x: f32,
    y: f32,
    width: f32,
    height: f32,
    baseline: f32,
    font: TextFont,
    color: Color,
};

pub const LayoutNode = struct {
    id: NodeId,
    kind: NodeKind = .element,
    style: LayoutStyle = .{},
    text: []const u8 = "",
    image_id: u32 = 0,
    intrinsic_width: f32 = 0,
    intrinsic_height: f32 = 0,
    interactive: bool = false,
    parent: NodeId = invalid_node,
    children: std.ArrayList(NodeId) = .empty,
    geom: BoxGeom = .{},
    /// Margin collapse metadata produced during normal block flow.
    collapsed_top: f32 = 0,
    collapsed_bottom: f32 = 0,
    /// Scroll offset persisted across layouts/scrollBy calls.
    scroll_x: f32 = 0,
    scroll_y: f32 = 0,
};

pub const LayoutTree = struct {
    allocator: std.mem.Allocator,
    nodes: std.ArrayList(LayoutNode) = .empty,
    line_runs: std.ArrayList(LineRun) = .empty,
    root: NodeId = invalid_node,
    viewport_width: f32 = 800,
    viewport_height: f32 = 600,

    pub fn init(allocator: std.mem.Allocator, viewport_width: f32, viewport_height: f32) LayoutTree {
        return .{
            .allocator = allocator,
            .viewport_width = sanitizeNonNeg(viewport_width),
            .viewport_height = sanitizeNonNeg(viewport_height),
        };
    }

    pub fn deinit(self: *LayoutTree) void {
        for (self.nodes.items) |*n| {
            n.children.deinit(self.allocator);
        }
        self.nodes.deinit(self.allocator);
        self.line_runs.deinit(self.allocator);
        self.* = undefined;
    }

    pub fn addNode(self: *LayoutTree, kind: NodeKind, style: LayoutStyle) LayoutError!NodeId {
        if (self.nodes.items.len >= max_nodes) return error.TooManyNodes;
        const id: NodeId = @intCast(self.nodes.items.len);
        try self.nodes.append(self.allocator, .{
            .id = id,
            .kind = kind,
            .style = style,
        });
        if (self.root == invalid_node) self.root = id;
        return id;
    }

    pub fn addText(self: *LayoutTree, text: []const u8, style: LayoutStyle) LayoutError!NodeId {
        var s = style;
        s.display = .inline_flow;
        const id = try self.addNode(.text, s);
        self.nodes.items[id].text = text;
        return id;
    }

    pub fn addImage(
        self: *LayoutTree,
        image_id: u32,
        intrinsic_width: f32,
        intrinsic_height: f32,
        style: LayoutStyle,
    ) LayoutError!NodeId {
        const id = try self.addNode(.image, style);
        self.nodes.items[id].image_id = image_id;
        self.nodes.items[id].intrinsic_width = sanitizeNonNeg(intrinsic_width);
        self.nodes.items[id].intrinsic_height = sanitizeNonNeg(intrinsic_height);
        return id;
    }

    pub fn appendChild(self: *LayoutTree, parent_id: NodeId, child_id: NodeId) LayoutError!void {
        if (parent_id >= self.nodes.items.len or child_id >= self.nodes.items.len) {
            return error.InvalidNode;
        }
        if (parent_id == child_id) return error.InvalidNode;
        if (self.nodes.items[parent_id].children.items.len >= max_children_per_node) {
            return error.TooManyChildren;
        }
        // Prevent trivial ancestor cycles.
        var cur: NodeId = parent_id;
        var steps: usize = 0;
        while (cur != invalid_node and steps <= max_depth) : (steps += 1) {
            if (cur == child_id) return error.InvalidNode;
            cur = self.nodes.items[cur].parent;
        }
        try self.nodes.items[parent_id].children.append(self.allocator, child_id);
        self.nodes.items[child_id].parent = parent_id;
    }

    pub fn getNode(self: *const LayoutTree, id: NodeId) ?*const LayoutNode {
        if (id >= self.nodes.items.len) return null;
        return &self.nodes.items[id];
    }

    pub fn getNodeMut(self: *LayoutTree, id: NodeId) ?*LayoutNode {
        if (id >= self.nodes.items.len) return null;
        return &self.nodes.items[id];
    }

    pub fn addLineRun(self: *LayoutTree, run: LineRun) LayoutError!void {
        if (self.line_runs.items.len >= max_line_runs) return error.TooManyCommands;
        try self.line_runs.append(self.allocator, run);
    }

    pub fn syncBoxes(self: *LayoutTree, id: NodeId, content_rect: Rect) void {
        const n = &self.nodes.items[id];
        const s = n.style;
        n.geom.content = content_rect;
        n.geom.padding = content_rect.expand(s.padding);
        n.geom.border = n.geom.padding.expand(s.border);
        n.geom.margin = n.geom.border.expand(s.margin);
    }

    pub fn shiftSubtree(self: *LayoutTree, id: NodeId, dx: f32, dy: f32, depth: usize) void {
        self.shiftSubtreeImpl(id, dx, dy, depth, false, true);
    }

    pub fn shiftSubtreeExcludingFixed(self: *LayoutTree, id: NodeId, dx: f32, dy: f32, depth: usize) void {
        self.shiftSubtreeImpl(id, dx, dy, depth, true, true);
    }

    fn shiftSubtreeImpl(
        self: *LayoutTree,
        id: NodeId,
        dx: f32,
        dy: f32,
        depth: usize,
        skip_fixed_descendants: bool,
        is_root_call: bool,
    ) void {
        if (dx == 0 and dy == 0) return;
        if (id >= self.nodes.items.len or depth > max_depth) return;
        const n = &self.nodes.items[id];
        if (skip_fixed_descendants and !is_root_call and n.style.position == .fixed) return;
        n.geom.content.x += dx;
        n.geom.content.y += dy;
        n.geom.padding.x += dx;
        n.geom.padding.y += dy;
        n.geom.border.x += dx;
        n.geom.border.y += dy;
        n.geom.margin.x += dx;
        n.geom.margin.y += dy;
        if (n.geom.clip) |*c| {
            c.x += dx;
            c.y += dy;
        }
        for (self.line_runs.items) |*run| {
            if (run.node_id == id) {
                run.x += dx;
                run.y += dy;
                run.baseline += dy;
            }
        }
        for (n.children.items) |cid| {
            self.shiftSubtreeImpl(cid, dx, dy, depth + 1, skip_fixed_descendants, false);
        }
    }
};
