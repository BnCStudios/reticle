const std = @import("std");
const box = @import("box.zig");
const style_mod = @import("style.zig");
const frames = @import("frames.zig");
const sizing = @import("sizing.zig");
const Natural = @import("replaced_size.zig").Natural;
const MarginStrut = @import("margin_strut.zig").MarginStrut;

const Rect = box.Rect;
const Size = box.Size;
const NodeId = box.NodeId;
const Color = box.Color;
const LayoutStyle = style_mod.LayoutStyle;
const TextFont = @import("text_measure.zig").TextFont;
const writing_mode = @import("writing_mode.zig");
const Frame = writing_mode.Frame;
const Heights = @import("content_width.zig").Heights;
const WritingMode = writing_mode.WritingMode;
const invalid_node = box.invalid_node;
const sanitizeNonNeg = sizing.sanitizeNonNeg;
const LayoutError = box.LayoutError;
const max_nodes = box.max_nodes;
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
    /// From the top of the margin box down to the baseline of the line that it is in.
    line_ascent: f32 = 0,
    /// How far a box of text stands above the baseline of its line.
    raised: f32 = 0,
    /// Whether `baseline` is that of a line or an item inside, not just the lower edge.
    has_baseline: bool = false,
    /// The same for the last line, if `has_baseline`.
    last_baseline: f32 = 0,
    /// The used insets of a relative box.
    rel_left: f32 = 0,
    rel_top: f32 = 0,
    rel_right: f32 = 0,
    rel_bottom: f32 = 0,
    /// Sticky offset currently applied to this node's subtree so scroll updates can recompute cleanly.
    sticky_dx: f32 = 0,
    sticky_dy: f32 = 0,
};

/// A box in flow whose content has another frame than its parent.
pub const Turned = struct {
    /// The width of its content box if its lines run across those of the parent and nothing else says it.
    width: f32 = 0,
    /// The least that its lines take, whatever its style says.
    least: f32 = 0,
    /// From the edge of its border box where its first line is to the baseline of that.
    ascent: ?f32 = null,
    /// From the opposite edge to the last baseline.
    descent: ?f32 = null,
    /// The width for heights that were asked for last.
    asked: ?struct { heights: Heights, width: f32 } = null,
};

pub const LineRun = struct {
    /// `invalid_node` when a later layout of the text dropped the run.
    node_id: NodeId,
    text: []const u8,
    x: f32,
    y: f32,
    width: f32,
    height: f32,
    /// Where the baseline is: a y, or an x if the line `stands`.
    baseline: f32,
    /// How far that is above the baseline of the line.
    raised: f32 = 0,
    /// Whether the line runs from top to bottom or back in the frame that it is described in.
    stands: bool = false,
    mode: WritingMode = .horizontal_tb,
    font: TextFont,
    color: Color,
    /// The next run of the same text.
    next: ?u32 = null,
};

pub const LayoutNode = struct {
    id: NodeId,
    kind: NodeKind = .element,
    style: LayoutStyle = .{},
    text: []const u8 = "",
    image_id: u32 = 0,
    /// Of an image, or other content that is not laid out here.
    natural: Natural = .{},
    interactive: bool = false,
    parent: NodeId = invalid_node,
    /// Flow uses the flattened children. Positioning and compositing follow
    /// the original hierarchy, with each split inline visited just once.
    original_children: ?[]const NodeId = null,
    is_continuation: bool = false,
    next_fragment: NodeId = invalid_node,
    intervening_block: NodeId = invalid_node,

    children: std.ArrayList(NodeId) = .empty,
    geom: BoxGeom = .{},
    first_run: ?u32 = null,
    last_run: ?u32 = null,
    /// The margins that adjoin the top and bottom border edges, own and of descendants.
    margin_top: MarginStrut = .{},
    margin_bottom: MarginStrut = .{},
    /// The two sets above adjoin each other, as nothing separates them.
    collapses_through: bool = false,
    /// Content height that the parent will give the box. Percentages of the children resolve
    /// against it. Used up by the next layout of the node.
    definite_height: ?f32 = null,
    /// Whether the parent gave the box its height, so that percentages may refer to it.
    has_given_height: bool = false,
    /// The same for the content width, whatever the style says.
    definite_width: ?f32 = null,
    /// The height that the content has by itself.
    content_height: f32 = 0,
    /// Scroll offset persisted across layouts/scrollBy calls.
    scroll_x: f32 = 0,
    scroll_y: f32 = 0,
    pub fn logicalChildren(self: *const LayoutNode) []const NodeId {
        return self.original_children orelse self.children.items;
    }
};

/// Column and row sizes a grid container ended up with.
pub const UsedTracks = struct {
    columns: []const f32,
    rows: []const f32,
    column_lines: Lines = .{},
    row_lines: Lines = .{},

    /// What tells which lines have the names of the template.
    pub const Lines = struct {
        /// Implicit tracks before the explicit ones.
        before: usize = 0,
        /// How often the repeated tracks appear.
        repeats: usize = 1,
    };

    fn deinit(self: UsedTracks, allocator: std.mem.Allocator) void {
        allocator.free(self.columns);
        allocator.free(self.rows);
    }
};

/// The lines of a grid between which an absolutely positioned box lies, from the content box of the
/// grid. Null stands for the padding edge.
pub const OuterArea = struct {
    left: ?f32 = null,
    right: ?f32 = null,
    top: ?f32 = null,
    bottom: ?f32 = null,
};

pub const LayoutTree = struct {
    allocator: std.mem.Allocator,
    nodes: std.ArrayList(LayoutNode) = .empty,
    /// Holds the `children` of all nodes.
    child_lists: std.heap.ArenaAllocator,
    /// The lines of all texts. `runsOf` goes through those of one.
    line_runs: std.ArrayList(LineRun) = .empty,
    /// The first dropped run, whose place is free.
    free_run: ?u32 = null,
    used_tracks: std.AutoHashMapUnmanaged(NodeId, UsedTracks) = .empty,
    /// By the box in the grid that is its containing block. Those that lie between padding edges are not in it.
    outer_areas: std.AutoHashMapUnmanaged(NodeId, OuterArea) = .empty,
    /// How often layout may still repeat a box because its height became definite late. Nested
    /// boxes multiply the repeats.
    relayouts_left: u32 = 0,
    /// How many floats layout may still look at to find places beside them.
    float_checks_left: u64 = 0,
    /// How many rows and columns under cells of several of them a layout may look at. After that
    /// such cells no longer change the sizes of rows and columns.
    max_span_steps: u64 = 1 << 29,
    /// What is left of these, during a layout. Tables in each other are measured many times.
    span_steps_left: ?*u64 = null,
    /// Whether some box out of flow asks for an area of a grid.
    has_outer_areas: bool = false,
    /// What is known of the boxes in flow with a frame of their own.
    turned: std.AutoHashMapUnmanaged(NodeId, Turned) = .empty,
    /// Whether some box has a ratio or is an image.
    has_ratios: bool = false,
    /// The tree itself while it is laid out. To measure a box can mean to lay it out.
    working: ?*LayoutTree = null,
    /// Whether the lines of some box do not run from left to right and from top to bottom.
    has_frames: bool = false,
    root: NodeId = invalid_node,
    viewport_width: f32 = 800,
    viewport_height: f32 = 600,

    pub fn init(allocator: std.mem.Allocator, viewport_width: f32, viewport_height: f32) LayoutTree {
        return .{
            .allocator = allocator,
            .child_lists = .init(allocator),
            .viewport_width = sanitizeNonNeg(viewport_width),
            .viewport_height = sanitizeNonNeg(viewport_height),
        };
    }

    pub fn deinit(self: *LayoutTree) void {
        self.child_lists.deinit();
        self.nodes.deinit(self.allocator);
        self.line_runs.deinit(self.allocator);
        self.clearUsedTracks();
        self.used_tracks.deinit(self.allocator);
        self.outer_areas.deinit(self.allocator);
        self.turned.deinit(self.allocator);
        self.* = undefined;
    }

    /// Forgets what grids left behind.
    pub fn clearUsedTracks(self: *LayoutTree) void {
        var it = self.used_tracks.valueIterator();
        while (it.next()) |tracks| tracks.deinit(self.allocator);
        self.used_tracks.clearRetainingCapacity();
        self.outer_areas.clearRetainingCapacity();
        self.turned.clearRetainingCapacity();
    }

    /// Whether the lines of a box in flow run across those of its parent.
    pub fn isTurned(self: *const LayoutTree, id: NodeId) bool {
        return self.has_frames and frames.isTurned(&self.nodes.items[id]);
    }

    /// Keeps a copy of `tracks`.
    pub fn setUsedTracks(self: *LayoutTree, id: NodeId, tracks: UsedTracks) LayoutError!void {
        const c = try self.allocator.dupe(f32, tracks.columns);
        errdefer self.allocator.free(c);
        const r = try self.allocator.dupe(f32, tracks.rows);
        errdefer self.allocator.free(r);
        const entry = try self.used_tracks.getOrPut(self.allocator, id);
        if (entry.found_existing) entry.value_ptr.deinit(self.allocator);
        entry.value_ptr.* = .{ .columns = c, .rows = r, .column_lines = tracks.column_lines, .row_lines = tracks.row_lines };
    }

    /// Whether some height below `id` is a share of the height of `id`. In flex and grid containers
    /// the heights of items follow from that of the container.
    pub fn hasRelativeHeights(self: *const LayoutTree, id: NodeId, depth: usize) bool {
        if (depth > box.max_depth) return false;
        const container = &self.nodes.items[id].style;
        const sizes_items = container.display == .flex or container.display == .grid;
        const in_column = container.display == .flex and !container.flex_direction.isRow();
        for (self.nodes.items[id].children.items) |cid| {
            const s = &self.nodes.items[cid].style;
            if (s.height.isRelative() or s.min_height.isRelative() or s.max_height.isRelative()) return true;
            if (in_column and s.flex_basis.isRelative()) return true;
            if (sizes_items and s.height == .auto and self.hasRelativeHeights(cid, depth + 1)) return true;
        }
        return false;
    }

    /// Whether the content of a box that was laid out comes out differently if the box is `height`
    /// high. `definite` tells whether percentages may refer to that height.
    pub fn dependsOnHeight(self: *const LayoutTree, id: NodeId, height: f32, definite: bool) bool {
        if (definite and self.hasRelativeHeights(id, 0)) return true;
        const n = &self.nodes.items[id];
        // Its lines are longer then, or start elsewhere.
        if (@abs(height - n.geom.content.h) > 1.0 / 128.0 and !frames.sharesLines(n)) return true;
        const lays_out_by_height = n.style.display == .flex or n.style.display == .grid;
        return lays_out_by_height and @abs(height - n.geom.content.h) > 1.0 / 128.0;
    }

    /// How long a line of the viewport is in a frame.
    pub fn viewportWidth(self: *const LayoutTree, frame: Frame) f32 {
        return if (frame.isVertical()) self.viewport_height else self.viewport_width;
    }

    pub fn viewportHeight(self: *const LayoutTree, frame: Frame) f32 {
        return if (frame.isVertical()) self.viewport_width else self.viewport_height;
    }

    /// Whether so many steps are left. They are gone after that.
    pub fn takeSpanSteps(self: *const LayoutTree, count: u64) bool {
        const left = self.span_steps_left orelse return true;
        const has_enough = left.* >= count;
        left.* -|= count;
        return has_enough;
    }

    /// Whether an element with the boxes that it needs may have no room any more.
    pub fn isFull(self: *const LayoutTree) bool {
        return self.nodes.items.len + 4 > max_nodes;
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
        if (!style.writing.same(.page)) self.has_frames = true;
        if (kind == .image or style.aspect_ratio != null) self.has_ratios = true;
        if ((style.position == .absolute or style.position == .fixed) and style.asksForGridArea()) self.has_outer_areas = true;
        return id;
    }

    pub fn addText(self: *LayoutTree, text: []const u8, style: LayoutStyle) LayoutError!NodeId {
        var s = style;
        s.display = .inline_flow;
        const id = try self.addNode(.text, s);
        self.nodes.items[id].text = text;
        return id;
    }

    /// A box whose content is not laid out here. `image_id` is 0 if nothing is painted for it.
    pub fn addReplaced(self: *LayoutTree, image_id: u32, natural: Natural, style: LayoutStyle) LayoutError!NodeId {
        const id = try self.addNode(.image, style);
        self.nodes.items[id].image_id = image_id;
        self.nodes.items[id].natural = natural;
        return id;
    }

    pub fn addImage(
        self: *LayoutTree,
        image_id: u32,
        intrinsic_width: f32,
        intrinsic_height: f32,
        style: LayoutStyle,
    ) LayoutError!NodeId {
        return self.addReplaced(image_id, .of(intrinsic_width, intrinsic_height), style);
    }

    /// Makes room for as many children as are about to come.
    pub fn reserveChildren(self: *LayoutTree, id: NodeId, count: usize) LayoutError!void {
        const children = &self.nodes.items[id].children;
        try children.ensureTotalCapacityPrecise(self.child_lists.allocator(), children.items.len + count);
    }

    pub fn appendChild(self: *LayoutTree, parent_id: NodeId, child_id: NodeId) LayoutError!void {
        if (parent_id >= self.nodes.items.len or child_id >= self.nodes.items.len) {
            return error.InvalidNode;
        }
        if (parent_id == child_id) return error.InvalidNode;
        // Prevent trivial ancestor cycles.
        var cur: NodeId = parent_id;
        var steps: usize = 0;
        while (cur != invalid_node and steps <= max_depth) : (steps += 1) {
            if (cur == child_id) return error.InvalidNode;
            cur = self.nodes.items[cur].parent;
        }
        try self.nodes.items[parent_id].children.append(self.child_lists.allocator(), child_id);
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
        const at: u32 = if (self.free_run) |free| free else blk: {
            if (self.line_runs.items.len >= max_line_runs) return;
            try self.line_runs.append(self.allocator, run);
            break :blk @intCast(self.line_runs.items.len - 1);
        };
        const place = &self.line_runs.items[at];
        if (self.free_run != null) self.free_run = place.next;
        place.* = run;
        place.next = null;
        const n = &self.nodes.items[run.node_id];
        if (n.last_run) |last| self.line_runs.items[last].next = at else n.first_run = at;
        n.last_run = at;
    }

    /// Forgets the lines of a text before it is laid out, perhaps for the second time.
    pub fn dropLineRuns(self: *LayoutTree, id: NodeId) void {
        const n = &self.nodes.items[id];
        const last = n.last_run orelse return;
        var cur = n.first_run;
        while (cur) |at| : (cur = self.line_runs.items[at].next) self.line_runs.items[at].node_id = invalid_node;
        self.line_runs.items[last].next = self.free_run;
        self.free_run = n.first_run;
        n.first_run = null;
        n.last_run = null;
    }

    pub fn clearLineRuns(self: *LayoutTree) void {
        self.line_runs.clearRetainingCapacity();
        self.free_run = null;
        for (self.nodes.items) |*n| {
            n.first_run = null;
            n.last_run = null;
        }
    }

    pub const RunIterator = struct {
        tree: *const LayoutTree,
        at: ?u32,

        pub fn next(self: *RunIterator) ?*const LineRun {
            const run = &self.tree.line_runs.items[self.at orelse return null];
            self.at = run.next;
            return run;
        }
    };

    pub fn turnedOf(self: *const LayoutTree, id: NodeId) Turned {
        return self.turned.get(id) orelse .{};
    }

    /// The lines of a text from the first to the last.
    pub fn runsOf(self: *const LayoutTree, id: NodeId) RunIterator {
        return .{ .tree = self, .at = self.nodes.items[id].first_run };
    }

    pub fn syncBoxes(self: *LayoutTree, id: NodeId, content_rect: Rect) void {
        const n = &self.nodes.items[id];
        const s = &n.style;
        n.geom.content = content_rect;
        n.geom.padding = content_rect.expand(s.padding);
        n.geom.border = n.geom.padding.expand(s.border);
        n.geom.margin = n.geom.border.expand(s.margin);
    }

    /// Remembers where an absolutely positioned box would start if it were in flow.
    pub fn setStaticPosition(self: *LayoutTree, id: NodeId, x: f32, y: f32) void {
        self.setStaticArea(id, .{ .x = x, .y = y });
    }

    /// The same for a box that its alignment places in an area.
    pub fn setStaticArea(self: *LayoutTree, id: NodeId, area: Rect) void {
        const g = &self.nodes.items[id].geom;
        g.content = area;
        g.padding = area;
        g.border = area;
        g.margin = area;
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
        var cur = n.first_run;
        while (cur) |at| {
            const run = &self.line_runs.items[at];
            run.x += dx;
            run.y += dy;
            run.baseline += if (run.stands) dx else dy;
            cur = run.next;
        }
        for (n.children.items) |cid| {
            self.shiftSubtreeImpl(cid, dx, dy, depth + 1, skip_fixed_descendants and !n.style.establishesFixedContainingBlock(), false);
        }
    }
};
