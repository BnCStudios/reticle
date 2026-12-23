const std = @import("std");

pub const max_nodes: usize = 16384;
pub const max_children_per_node: usize = 4096;
pub const max_depth: usize = 128;
pub const max_grid_tracks: usize = 64;
pub const max_grid_cells: usize = 4096;
pub const max_table_cols: usize = 64;
pub const max_table_rows: usize = 2048;
pub const max_floats_per_bfc: usize = 256;
pub const max_inline_items: usize = 16384;
pub const max_line_runs: usize = 65536;
pub const max_display_commands: usize = 65536;
pub const unbounded_clip_min: f32 = -1.0e6;
pub const unbounded_clip_size: f32 = 2.0e6;

pub const NodeId = u32;
pub const invalid_node: NodeId = std.math.maxInt(u32);

pub const LayoutError = error{
    TooManyNodes,
    TooManyChildren,
    MaxDepthExceeded,
    InvalidNode,
    InvalidTrackSpec,
    TooManyTracks,
    TooManyCells,
    TooManyCommands,
    OutOfMemory,
};

pub const Rect = struct {
    x: f32 = 0,
    y: f32 = 0,
    w: f32 = 0,
    h: f32 = 0,

    pub fn right(self: Rect) f32 {
        return self.x + self.w;
    }

    pub fn bottom(self: Rect) f32 {
        return self.y + self.h;
    }

    pub fn contains(self: Rect, px: f32, py: f32) bool {
        return px >= self.x and px < self.x + self.w and py >= self.y and py < self.y + self.h;
    }

    pub fn intersect(self: Rect, other: Rect) Rect {
        const x0 = @max(self.x, other.x);
        const y0 = @max(self.y, other.y);
        const x1 = @min(self.x + self.w, other.x + other.w);
        const y1 = @min(self.y + self.h, other.y + other.h);
        if (x1 <= x0 or y1 <= y0) return .{ .x = x0, .y = y0, .w = 0, .h = 0 };
        return .{ .x = x0, .y = y0, .w = x1 - x0, .h = y1 - y0 };
    }

    pub fn expand(self: Rect, e: Edges) Rect {
        return .{
            .x = self.x - e.left,
            .y = self.y - e.top,
            .w = @max(0.0, self.w + e.left + e.right),
            .h = @max(0.0, self.h + e.top + e.bottom),
        };
    }

    pub fn inset(self: Rect, e: Edges) Rect {
        return .{
            .x = self.x + e.left,
            .y = self.y + e.top,
            .w = @max(0.0, self.w - e.left - e.right),
            .h = @max(0.0, self.h - e.top - e.bottom),
        };
    }
};

/// Builds a clip rectangle for independent `overflow-x` / `overflow-y` clipping.
/// Unclipped axes remain unbounded within `[-1e6, 1e6]` so parent intersections
/// and downstream integer clippers preserve single-axis clipping cleanly.
pub fn buildAxisClipRect(pad: Rect, clip_x: bool, clip_y: bool) Rect {
    return .{
        .x = if (clip_x) pad.x else unbounded_clip_min,
        .y = if (clip_y) pad.y else unbounded_clip_min,
        .w = if (clip_x) pad.w else unbounded_clip_size,
        .h = if (clip_y) pad.h else unbounded_clip_size,
    };
}

pub const Edges = struct {
    top: f32 = 0,
    right: f32 = 0,
    bottom: f32 = 0,
    left: f32 = 0,

    pub fn all(v: f32) Edges {
        return .{ .top = v, .right = v, .bottom = v, .left = v };
    }

    pub fn symmetric(v: f32, h: f32) Edges {
        return .{ .top = v, .right = h, .bottom = v, .left = h };
    }

    pub fn horiz(self: Edges) f32 {
        return self.left + self.right;
    }

    pub fn vert(self: Edges) f32 {
        return self.top + self.bottom;
    }

    pub fn any(self: Edges) bool {
        return self.top != 0 or self.right != 0 or self.bottom != 0 or self.left != 0;
    }
};

pub const Size = struct {
    w: f32 = 0,
    h: f32 = 0,
};

pub const Color = struct {
    r: u8 = 0,
    g: u8 = 0,
    b: u8 = 0,
    a: u8 = 255,

    pub const transparent: Color = .{ .r = 0, .g = 0, .b = 0, .a = 0 };
    pub const black: Color = .{ .r = 0, .g = 0, .b = 0, .a = 255 };
    pub const white: Color = .{ .r = 255, .g = 255, .b = 255, .a = 255 };

    pub fn isVisible(self: Color) bool {
        return self.a > 0;
    }
};

pub const Length = union(enum) {
    auto,
    px: f32,
    pct: f32,
    min_content,
    max_content,
    /// `fit-content(<limit-px>)`; a non-positive limit uses available space directly.
    fit_content: f32,

    pub fn isIntrinsic(self: Length) bool {
        return switch (self) {
            .min_content, .max_content, .fit_content => true,
            else => false,
        };
    }

    pub fn resolve(self: Length, basis: f32) ?f32 {
        return switch (self) {
            .auto, .min_content, .max_content, .fit_content => null,
            .px => |v| sanitizeNonNeg(v),
            .pct => |p| sanitizeNonNeg(basis * p * 0.01),
        };
    }

    pub fn resolveIntrinsic(self: Length, basis: f32, avail: f32, min_c: f32, max_c: f32) ?f32 {
        return switch (self) {
            .auto => null,
            .px => |v| sanitizeNonNeg(v),
            .pct => |p| sanitizeNonNeg(basis * p * 0.01),
            .min_content => sanitizeNonNeg(min_c),
            .max_content => sanitizeNonNeg(max_c),
            .fit_content => |limit| blk: {
                const eff_avail = if (std.math.isFinite(limit) and limit > 0.0)
                    @min(sanitizeNonNeg(avail), limit)
                else
                    sanitizeNonNeg(avail);
                const lo = sanitizeNonNeg(min_c);
                const hi = @max(lo, sanitizeNonNeg(max_c));
                break :blk @min(hi, @max(lo, eff_avail));
            },
        };
    }

    pub fn resolveOr(self: Length, basis: f32, fallback: f32) f32 {
        return self.resolve(basis) orelse fallback;
    }

    pub fn resolveSigned(self: Length, basis: f32) ?f32 {
        return switch (self) {
            .auto, .min_content, .max_content, .fit_content => null,
            .px => |v| sanitizeFinite(v),
            .pct => |p| sanitizeFinite(basis * p * 0.01),
        };
    }
};

pub const Display = enum {
    none,
    block,
    inline_flow,
    inline_block,
    flex,
    grid,
    table,
    table_row_group,
    table_header_group,
    table_footer_group,
    table_row,
    table_cell,
    table_caption,
};

pub const TableLayout = enum {
    auto,
    fixed,
};

pub const BorderCollapse = enum {
    separate,
    collapse,
};

pub const CaptionSide = enum {
    top,
    bottom,
};

pub const Float = enum {
    none,
    left,
    right,
};

pub const Clear = enum {
    none,
    left,
    right,
    both,
};

pub const WhiteSpace = enum {
    normal,
    nowrap,
    pre,
    pre_wrap,
};

pub const WordBreak = enum {
    normal,
    break_all,
};

pub const OverflowWrap = enum {
    normal,
    break_word,
};

pub const BoxSizing = enum {
    content_box,
    border_box,
};

pub const Position = enum {
    static,
    relative,
    absolute,
    fixed,
    sticky,
};

pub const Overflow = enum {
    visible,
    hidden,
    scroll,
    auto,

    pub fn clips(self: Overflow) bool {
        return self != .visible;
    }

    pub fn scrolls(self: Overflow) bool {
        return self == .scroll or self == .auto;
    }
};

pub const TextAlign = enum {
    left,
    center,
    right,
};

pub const VerticalAlign = enum {
    baseline,
    middle,
    top,
    bottom,
};

pub const FlexDirection = enum {
    row,
    column,
    row_reverse,
    column_reverse,

    pub fn isRow(self: FlexDirection) bool {
        return self == .row or self == .row_reverse;
    }

    pub fn isReverse(self: FlexDirection) bool {
        return self == .row_reverse or self == .column_reverse;
    }
};

pub const FlexWrap = enum {
    nowrap,
    wrap,
};

pub const JustifyContent = enum {
    flex_start,
    center,
    flex_end,
    space_between,
    space_around,
    space_evenly,
};

pub const AlignItems = enum {
    stretch,
    flex_start,
    center,
    flex_end,
    baseline,
};

pub const AlignSelf = enum {
    auto,
    stretch,
    flex_start,
    center,
    flex_end,
    baseline,
};

pub const ContainerType = enum {
    normal,
    inline_size,
    size,
};

pub const TrackBreadth = union(enum) {
    auto,
    px: f32,
    pct: f32,
    fr: f32,
    min_content,
    max_content,
};

pub const TrackSize = union(enum) {
    auto,
    px: f32,
    pct: f32,
    fr: f32,
    min_content,
    max_content,
    fit_content: f32,
    minmax: struct {
        min: TrackBreadth,
        max: TrackBreadth,
    },
};

pub const GridAutoRepeatMode = enum {
    none,
    auto_fill,
    auto_fit,
};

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

pub const LayoutStyle = struct {
    display: Display = .block,
    box_sizing: BoxSizing = .content_box,
    position: Position = .static,
    overflow_x: Overflow = .visible,
    overflow_y: Overflow = .visible,
    z_index: ?i32 = null,
    opacity: f32 = 1.0,
    visible: bool = true,
    pointer_events: bool = true,

    width: Length = .auto,
    height: Length = .auto,
    min_width: Length = .auto,
    max_width: Length = .auto,
    min_height: Length = .auto,
    max_height: Length = .auto,
    /// Optional preferred aspect ratio (`width / height`, e.g. `16.0 / 9.0`).
    /// `null`, non-positive, or non-finite values are treated as `auto`.
    aspect_ratio: ?f32 = null,

    margin: Edges = .{},
    padding: Edges = .{},
    border: Edges = .{},
    border_radius: f32 = 0,

    top: Length = .auto,
    right: Length = .auto,
    bottom: Length = .auto,
    left: Length = .auto,

    font_size: f32 = 16.0,
    line_height: f32 = 0.0, // 0 means auto (1.25 * font_size)
    text_align: TextAlign = .left,
    vertical_align: VerticalAlign = .baseline,

    white_space: WhiteSpace = .normal,
    word_break: WordBreak = .normal,
    overflow_wrap: OverflowWrap = .normal,

    float: Float = .none,
    clear: Clear = .none,

    background_color: Color = Color.transparent,
    border_color: Color = Color.transparent,
    color: Color = Color.black,

    flex_direction: FlexDirection = .row,
    flex_wrap: FlexWrap = .nowrap,
    justify_content: JustifyContent = .flex_start,
    align_items: AlignItems = .stretch,
    align_self: AlignSelf = .auto,
    flex_grow: f32 = 0.0,
    flex_shrink: f32 = 1.0,
    flex_basis: Length = .auto,
    order: i32 = 0,

    row_gap: f32 = 0.0,
    column_gap: f32 = 0.0,

    table_layout: TableLayout = .auto,
    border_collapse: BorderCollapse = .separate,
    border_spacing_x: f32 = 0.0,
    border_spacing_y: f32 = 0.0,
    caption_side: CaptionSide = .top,
    colspan: u16 = 1,
    rowspan: u16 = 1,

    justify_items: AlignItems = .stretch,
    justify_self: AlignSelf = .auto,

    grid_template_columns: []const TrackSize = &.{},
    grid_template_rows: []const TrackSize = &.{},
    /// Optional CSS track template string (e.g. `"repeat(auto-fill, minmax(120px, 1fr))"`).
    /// When non-empty and `grid_template_columns` is empty, `layoutGrid` parses and expands it.
    grid_template_columns_spec: []const u8 = "",
    grid_template_rows_spec: []const u8 = "",
    grid_column_start: u16 = 0, // 0 = auto, 1-based otherwise
    grid_column_span: u16 = 1,
    grid_row_start: u16 = 0, // 0 = auto, 1-based otherwise
    grid_row_span: u16 = 1,

    /// CSS Containment Level 3 container query properties.
    container_type: ContainerType = .normal,
    container_name: []const u8 = "",

    /// CSS Transform properties establishing a containing block for `absolute` and `fixed` descendants.
    has_transform: bool = false,
    transform_dx: f32 = 0.0,
    transform_dy: f32 = 0.0,
    transform_scale_x: f32 = 1.0,
    transform_scale_y: f32 = 1.0,

    pub fn effectiveLineHeight(self: LayoutStyle) f32 {
        if (self.line_height > 0 and std.math.isFinite(self.line_height)) {
            return self.line_height;
        }
        return @max(1.0, sanitizePos(self.font_size, 16.0) * 1.25);
    }

    pub fn effectiveAspectRatio(self: LayoutStyle) ?f32 {
        const r = self.aspect_ratio orelse return null;
        if (!std.math.isFinite(r) or r <= 0.0) return null;
        return r;
    }

    pub fn isQueryContainer(self: LayoutStyle) bool {
        return self.container_type != .normal;
    }

    pub fn establishesFixedContainingBlock(self: LayoutStyle) bool {
        return self.has_transform;
    }

    pub fn establishesAbsoluteContainingBlock(self: LayoutStyle, is_root: bool) bool {
        return is_root or self.position != .static or self.has_transform;
    }

    pub fn establishesBfc(self: LayoutStyle, is_root: bool) bool {
        if (is_root) return true;
        if (self.position == .absolute or self.position == .fixed) return true;
        if (self.float != .none) return true;
        if (self.overflow_x.clips() or self.overflow_y.clips()) return true;
        if (self.container_type != .normal) return true;
        return switch (self.display) {
            .inline_block, .flex, .grid, .table, .table_cell, .table_caption => true,
            else => false,
        };
    }

    pub fn createsStackingContext(self: LayoutStyle, is_root: bool) bool {
        if (is_root) return true;
        if (self.position == .sticky) return true;
        if (self.position != .static and self.z_index != null) return true;
        if (self.opacity < 1.0) return true;
        if (self.has_transform) return true;
        return false;
    }

    pub fn effectiveAlign(self: LayoutStyle, parent_align: AlignItems) AlignItems {
        return switch (self.align_self) {
            .auto => parent_align,
            .stretch => .stretch,
            .flex_start => .flex_start,
            .center => .center,
            .flex_end => .flex_end,
            .baseline => .baseline,
        };
    }

    pub fn effectiveJustify(self: LayoutStyle, parent_justify: AlignItems) AlignItems {
        return switch (self.justify_self) {
            .auto => parent_justify,
            .stretch => .stretch,
            .flex_start => .flex_start,
            .center => .center,
            .flex_end => .flex_end,
            .baseline => .baseline,
        };
    }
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
    font_size: f32,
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

pub const TextMetrics = struct {
    width: f32,
    ascent: f32,
    descent: f32,
    line_height: f32,
};

pub const TextMeasurer = struct {
    ctx: *const anyopaque,
    measure_fn: *const fn (ctx: *const anyopaque, text: []const u8, font_size: f32) TextMetrics,

    pub fn measure(self: TextMeasurer, text: []const u8, font_size: f32) TextMetrics {
        const fs = sanitizePos(font_size, 16.0);
        if (text.len == 0) {
            return .{
                .width = 0,
                .ascent = fs * 0.8,
                .descent = fs * 0.2,
                .line_height = fs * 1.25,
            };
        }
        return self.measure_fn(self.ctx, text, fs);
    }
};

pub const FallbackMeasurer = struct {
    advance_ratio: f32 = 0.6,

    pub fn measurer(self: *const FallbackMeasurer) TextMeasurer {
        return .{
            .ctx = @ptrCast(self),
            .measure_fn = measureImpl,
        };
    }

    fn measureImpl(ctx: *const anyopaque, text: []const u8, font_size: f32) TextMetrics {
        const self: *const FallbackMeasurer = @ptrCast(@alignCast(ctx));
        var count: usize = 0;
        var i: usize = 0;
        while (i < text.len) {
            const seq_len = std.unicode.utf8ByteSequenceLength(text[i]) catch {
                i += 1;
                count += 1;
                continue;
            };
            if (i + seq_len > text.len) {
                count += 1;
                break;
            }
            i += seq_len;
            count += 1;
        }
        const width = @as(f32, @floatFromInt(count)) * font_size * self.advance_ratio;
        return .{
            .width = width,
            .ascent = font_size * 0.8,
            .descent = font_size * 0.2,
            .line_height = font_size * 1.25,
        };
    }
};

/// Comptime adapter bridging a `zig-browser-font-v1` Font (or any type exposing
/// `measureText(font, text, px_size_quarter_pt)`) into a `TextMeasurer`.
pub fn fontV1Measurer(
    comptime FontType: type,
    comptime measure_text_fn: anytype,
    font_ptr: *const FontType,
) TextMeasurer {
    const Wrapper = struct {
        fn call(ctx: *const anyopaque, text: []const u8, font_size: f32) TextMetrics {
            const f: *const FontType = @ptrCast(@alignCast(ctx));
            const qp_f = std.math.clamp(@round(font_size * 4.0), 4.0, 1024.0);
            const qp: u16 = @intFromFloat(qp_f);
            const m = measure_text_fn(f.*, text, qp);
            return .{
                .width = m.width,
                .ascent = m.ascent,
                .descent = -m.descent,
                .line_height = m.line_height,
            };
        }
    };
    return .{
        .ctx = @ptrCast(font_ptr),
        .measure_fn = Wrapper.call,
    };
}

/// CSS vertical margin collapsing rule:
/// - Both non-negative: max(a, b)
/// - Both negative: min(a, b)
/// - Mixed sign: a + b
pub fn collapseVerticalMargins(a: f32, b: f32) f32 {
    if (a >= 0 and b >= 0) return @max(a, b);
    if (a < 0 and b < 0) return @min(a, b);
    return a + b;
}

pub fn contentSizeFromSpecified(style: LayoutStyle, len_w: ?f32, len_h: ?f32) struct { w: ?f32, h: ?f32 } {
    var cw = len_w;
    var ch = len_h;
    if (style.box_sizing == .border_box) {
        if (cw) |w| {
            cw = @max(0.0, w - style.padding.horiz() - style.border.horiz());
        }
        if (ch) |h| {
            ch = @max(0.0, h - style.padding.vert() - style.border.vert());
        }
    }
    return .{ .w = cw, .h = ch };
}

pub fn clampAxis(val: f32, min_len: Length, max_len: Length, basis: f32, box_sizing: BoxSizing, extra_pad_border: f32) f32 {
    var result = val;
    if (max_len.resolve(basis)) |raw_max| {
        const lim = if (box_sizing == .border_box) @max(0.0, raw_max - extra_pad_border) else raw_max;
        result = @min(result, lim);
    }
    if (min_len.resolve(basis)) |raw_min| {
        const lim = if (box_sizing == .border_box) @max(0.0, raw_min - extra_pad_border) else raw_min;
        result = @max(result, lim);
    }
    return @max(0.0, result);
}

pub fn clampAxisWithIntrinsic(
    val: f32,
    min_len: Length,
    max_len: Length,
    basis: f32,
    avail: f32,
    min_c: f32,
    max_c: f32,
    box_sizing: BoxSizing,
    extra_pad_border: f32,
) f32 {
    var result = val;
    if (max_len.resolveIntrinsic(basis, avail, min_c, max_c)) |raw_max| {
        const lim = if (box_sizing == .border_box and !max_len.isIntrinsic()) @max(0.0, raw_max - extra_pad_border) else raw_max;
        result = @min(result, lim);
    }
    if (min_len.resolveIntrinsic(basis, avail, min_c, max_c)) |raw_min| {
        const lim = if (box_sizing == .border_box and !min_len.isIntrinsic()) @max(0.0, raw_min - extra_pad_border) else raw_min;
        result = @max(result, lim);
    }
    return @max(0.0, result);
}

/// Derives content height from content width using `style.aspect_ratio`,
/// honoring `box-sizing: content-box` vs `border-box`.
pub fn resolveAspectRatioHeight(style: LayoutStyle, content_w: f32) ?f32 {
    const ratio = style.effectiveAspectRatio() orelse return null;
    const cw = sanitizeNonNeg(content_w);
    if (style.box_sizing == .border_box) {
        const bw = cw + style.padding.horiz() + style.border.horiz();
        const bh = bw / ratio;
        return @max(0.0, bh - style.padding.vert() - style.border.vert());
    }
    return @max(0.0, cw / ratio);
}

/// Derives content width from content height using `style.aspect_ratio`,
/// honoring `box-sizing: content-box` vs `border-box`.
pub fn resolveAspectRatioWidth(style: LayoutStyle, content_h: f32) ?f32 {
    const ratio = style.effectiveAspectRatio() orelse return null;
    const ch = sanitizeNonNeg(content_h);
    if (style.box_sizing == .border_box) {
        const bh = ch + style.padding.vert() + style.border.vert();
        const bw = bh * ratio;
        return @max(0.0, bw - style.padding.horiz() - style.border.horiz());
    }
    return @max(0.0, ch * ratio);
}

/// Resolves replaced `<img>` content size preserving intrinsic or CSS `aspect-ratio` when one or both axes are auto.
pub fn resolveImageSize(
    style: LayoutStyle,
    intrinsic_w: f32,
    intrinsic_h: f32,
    containing_w: f32,
    containing_h: f32,
) Size {
    const spec_raw = contentSizeFromSpecified(
        style,
        style.width.resolve(containing_w),
        style.height.resolve(containing_h),
    );
    const iw = sanitizeNonNeg(intrinsic_w);
    const ih = sanitizeNonNeg(intrinsic_h);
    const style_ratio = style.effectiveAspectRatio();

    const pad_border_h = style.padding.horiz() + style.border.horiz();
    const pad_border_v = style.padding.vert() + style.border.vert();

    var w: f32 = 0;
    var h: f32 = 0;
    if (spec_raw.w != null and spec_raw.h != null) {
        w = clampAxis(spec_raw.w.?, style.min_width, style.max_width, containing_w, style.box_sizing, pad_border_h);
        h = clampAxis(spec_raw.h.?, style.min_height, style.max_height, containing_h, style.box_sizing, pad_border_v);
    } else if (spec_raw.w) |sw| {
        w = clampAxis(sw, style.min_width, style.max_width, containing_w, style.box_sizing, pad_border_h);
        const derived_h: f32 = if (style_ratio != null)
            resolveAspectRatioHeight(style, w) orelse ih
        else if (iw > 0)
            w * (ih / iw)
        else
            ih;
        h = clampAxis(derived_h, style.min_height, style.max_height, containing_h, style.box_sizing, pad_border_v);
    } else if (spec_raw.h) |sh| {
        h = clampAxis(sh, style.min_height, style.max_height, containing_h, style.box_sizing, pad_border_v);
        const derived_w: f32 = if (style_ratio != null)
            resolveAspectRatioWidth(style, h) orelse iw
        else if (ih > 0)
            h * (iw / ih)
        else
            iw;
        w = clampAxis(derived_w, style.min_width, style.max_width, containing_w, style.box_sizing, pad_border_h);
    } else {
        w = clampAxis(iw, style.min_width, style.max_width, containing_w, style.box_sizing, pad_border_h);
        const derived_h: f32 = if (style_ratio != null and w > 0)
            resolveAspectRatioHeight(style, w) orelse ih
        else if (iw > 0)
            w * (ih / iw)
        else
            ih;
        h = clampAxis(derived_h, style.min_height, style.max_height, containing_h, style.box_sizing, pad_border_v);
    }

    return .{ .w = w, .h = h };
}

pub fn sanitizeFinite(v: f32) f32 {
    return if (std.math.isFinite(v)) v else 0.0;
}

pub fn sanitizeNonNeg(v: f32) f32 {
    if (!std.math.isFinite(v) or v < 0.0) return 0.0;
    return v;
}

pub fn sanitizePos(v: f32, fallback: f32) f32 {
    if (!std.math.isFinite(v) or v <= 0.0) return fallback;
    return v;
}
