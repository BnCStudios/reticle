const std = @import("std");
const sizing = @import("sizing.zig");
const box = @import("box.zig");
const text_measure = @import("text_measure.zig");

const sanitizeNonNeg = sizing.sanitizeNonNeg;
const sanitizeFinite = sizing.sanitizeFinite;
const Edges = box.Edges;
const Color = box.Color;
const sanitizePos = sizing.sanitizePos;
const RelativeEdges = @import("edges.zig").RelativeEdges;
const writing_mode = @import("writing_mode.zig");
const Frame = writing_mode.Frame;

/// Height of a containing block that depends on its content. Percentages of it have no value.
pub const indefinite: f32 = std.math.inf(f32);

/// Truncates to 1/64 px, the unit in which Chrome lays out.
pub fn snap(v: f32) f32 {
    if (!(@abs(v) < 1 << 17)) return v;
    return @trunc(v * 64) / 64;
}

/// The closest multiple of 1/64 px.
pub fn roundUnit(v: f32) f32 {
    if (!(@abs(v) < 1 << 17)) return v;
    return @round(v * 64) / 64;
}

/// A length that is not linear in one unit, such as `calc(100% - 80px)`.
pub const Calc = struct {
    eval: *const fn (self: *const Calc, basis: f32) ?f32,
};

pub const Length = union(enum) {
    auto,
    px: f32,
    pct: f32,
    min_content,
    max_content,
    /// `fit-content(<limit-px>)`; a non-positive limit uses available space directly.
    fit_content: f32,
    /// Fills the containing block, margins included. Only widths know this one.
    stretch,
    /// Depends on the containing block, like `pct`.
    calc: *const Calc,

    /// Whether the value is a share of the containing block.
    pub fn isRelative(self: Length) bool {
        return self == .pct or self == .calc;
    }

    fn relative(self: Length, basis: f32) ?f32 {
        if (!std.math.isFinite(basis)) return null;
        const v = switch (self) {
            .pct => |p| basis * p * 0.01,
            .calc => |c| c.eval(c, basis) orelse return null,
            else => return null,
        };
        return snap(sanitizeFinite(v));
    }

    pub fn isIntrinsic(self: Length) bool {
        return switch (self) {
            .min_content, .max_content, .fit_content, .stretch => true,
            else => false,
        };
    }

    pub fn resolve(self: Length, basis: f32) ?f32 {
        return switch (self) {
            .auto, .min_content, .max_content, .fit_content, .stretch => null,
            .px => |v| snap(sanitizeNonNeg(v)),
            .pct, .calc => sanitizeNonNeg(self.relative(basis) orelse return null),
        };
    }

    pub fn resolveIntrinsic(self: Length, basis: f32, avail: f32, min_c: f32, max_c: f32) ?f32 {
        return switch (self) {
            .auto => null,
            .px, .pct, .calc => self.resolve(basis),
            .min_content => sanitizeNonNeg(min_c),
            .max_content => sanitizeNonNeg(max_c),
            .stretch => if (std.math.isFinite(basis)) sanitizeNonNeg(avail) else null,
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
            .auto, .min_content, .max_content, .fit_content, .stretch => null,
            .px => |v| snap(sanitizeFinite(v)),
            .pct, .calc => self.relative(basis),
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
    table_column,
    table_column_group,

    /// Whether only cells give the box its size, and its borders and padding say nothing about that.
    pub fn isTrack(self: Display) bool {
        return switch (self) {
            .table_row_group, .table_header_group, .table_footer_group, .table_row => true,
            else => self.isColumn(),
        };
    }

    pub fn isColumn(self: Display) bool {
        return self == .table_column or self == .table_column_group;
    }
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
    pre_line,
    break_spaces,

    /// Whether lines may end at white space.
    pub fn wraps(self: WhiteSpace) bool {
        return self != .nowrap and self != .pre;
    }

    pub fn keepsSpaces(self: WhiteSpace) bool {
        return self == .pre or self == .pre_wrap or self == .break_spaces;
    }

    pub fn keepsNewlines(self: WhiteSpace) bool {
        return self != .normal and self != .nowrap;
    }
};

/// The distance between tab stops.
pub const TabSize = union(enum) {
    /// As a multiple of the space with its letter and word spacing.
    spaces: f32,
    px: f32,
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
    /// Cuts the content off, but nothing can scroll it.
    clip,
    hidden,
    scroll,
    auto,

    pub fn clips(self: Overflow) bool {
        return self != .visible;
    }

    /// Whether at least scripts can scroll the box, so that its content does not keep it large.
    pub fn isScrollContainer(self: Overflow) bool {
        return self != .visible and self != .clip;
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

/// How far a box or text on the baseline stands above it.
pub const Raise = union(enum) {
    /// A percentage is a share of the line height.
    by: Length,
    sub,
    super,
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
    wrap_reverse,
};

pub const JustifyContent = enum {
    /// Tracks take the free space themselves; flex items stay at the start.
    normal,
    start,
    end,
    flex_start,
    center,
    flex_end,
    space_between,
    space_around,
    space_evenly,
};

/// `stretch` hands the free space to the lines or tracks themselves.
pub const AlignContent = enum {
    stretch,
    start,
    end,
    flex_start,
    center,
    flex_end,
    space_between,
    space_around,
    space_evenly,

    /// How it spreads boxes that do not grow.
    pub fn spread(self: AlignContent) JustifyContent {
        return switch (self) {
            .stretch => .normal,
            inline else => |mode| @field(JustifyContent, @tagName(mode)),
        };
    }
};

/// `flex_start` and `flex_end` turn around with the lines of a flex container, `start` and `end` do
/// not.
pub const AlignItems = enum {
    /// Like `stretch`, but for boxes in a grid with a ratio of their own.
    normal,
    stretch,
    start,
    end,
    flex_start,
    center,
    flex_end,
    baseline,
    last_baseline,
    /// The sides where the lines of the box itself start.
    self_start,
    self_end,
    /// The sides of the lines of the container.
    left,
    right,

    /// What it means along an axis of `around`, the frame of the container, for a box of the frame `own`.
    pub fn within(self: AlignItems, own: Frame, around: Frame, axis: writing_mode.Axis) AlignItems {
        const at_start = switch (self) {
            .self_start => around.agrees(own, axis),
            .self_end => !around.agrees(own, axis),
            .left => !around.rtl,
            .right => around.rtl,
            else => return self,
        };
        return if (at_start) .start else .end;
    }
};

pub const AlignSelf = enum {
    /// What the container says.
    auto,
    normal,
    stretch,
    start,
    end,
    flex_start,
    center,
    flex_end,
    baseline,
    last_baseline,
    self_start,
    self_end,
    left,
    right,

    fn orElse(self: AlignSelf, parent: AlignItems) AlignItems {
        return switch (self) {
            .auto => parent,
            inline else => |mode| @field(AlignItems, @tagName(mode)),
        };
    }
};

/// The alignments that are `safe`: boxes that do not fit start at the start.
pub const SafeAlignment = packed struct {
    justify_content: bool = false,
    align_content: bool = false,
    justify_items: bool = false,
    align_items: bool = false,
    justify_self: bool = false,
    align_self: bool = false,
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
    calc: *const Calc,
    fr: f32,
    min_content,
    max_content,
};

pub const TrackSize = union(enum) {
    auto,
    px: f32,
    pct: f32,
    calc: *const Calc,
    fr: f32,
    min_content,
    max_content,
    /// `auto` for a percentage of an unknown size.
    fit_content: TrackBreadth,
    minmax: struct {
        min: TrackBreadth,
        max: TrackBreadth,
    },
};

pub const GridFlow = struct {
    /// Items fill columns instead of rows.
    by_column: bool = false,
    /// Later items may fill gaps that earlier ones left.
    dense: bool = false,
};

pub const LayoutStyle = struct {
    /// Which way the lines in the box run. Text and boxes in lines go with those around them.
    writing: Frame = .page,
    text_orientation: writing_mode.TextOrientation = .mixed,
    /// The frame in which sizes, sides and what `left` and `right` mean are given here. Styles start
    /// out as they are on the page, and layout restates them.
    frame: Frame = .page,
    display: Display = .block,
    /// Stands in a line, as `inline-flex`, `inline-grid` and `inline-table` do.
    inline_level: bool = false,
    /// In a line, the box stands on its lower border if there is no text in it, and not on its margin.
    stands_on_border: bool = false,
    /// Out of flow, the box starts in the line that it stands in, not below it.
    starts_in_line: bool = false,
    /// Lays out its content on its own, as `display: flow-root` and the root element do.
    flow_root: bool = false,
    box_sizing: BoxSizing = .content_box,
    position: Position = .static,
    overflow_x: Overflow = .visible,
    overflow_y: Overflow = .visible,
    z_index: ?i32 = null,
    opacity: f32 = 1.0,
    visible: bool = true,
    /// `visibility: collapse`, which takes rows and columns out of their table.
    collapses: bool = false,
    pointer_events: bool = true,

    width: Length = .auto,
    height: Length = .auto,
    min_width: Length = .auto,
    max_width: Length = .auto,
    min_height: Length = .auto,
    max_height: Length = .auto,
    /// Optional preferred aspect ratio (`width / height`, e.g. `16.0 / 9.0`).
    /// `null`, non-positive, or non-finite values are treated as `auto`. Always as on the page.
    aspect_ratio: ?f32 = null,
    /// `aspect-ratio: auto <ratio>`, which is for content without a ratio of its own.
    prefers_natural_ratio: bool = false,

    margin: Edges = .{},
    padding: Edges = .{},
    /// Set when a margin or padding is not a plain length. Layout then derives `margin` and `padding`.
    relative_edges: ?*const RelativeEdges = null,
    border: Edges = .{},
    border_radius: f32 = 0,

    top: Length = .auto,
    right: Length = .auto,
    bottom: Length = .auto,
    left: Length = .auto,

    font_size: f32 = 16.0,
    /// The text measurer's number for the font.
    font: u32 = 0,
    /// Null is what the font wants.
    line_height: ?f32 = null,
    text_align: TextAlign = .left,
    /// Whether spaces grow until a line is full, but for the last one.
    justify: bool = false,
    vertical_align: VerticalAlign = .baseline,
    /// Counts if `vertical_align` is `baseline`.
    raise: Raise = .{ .by = .{ .px = 0 } },

    white_space: WhiteSpace = .normal,
    word_break: WordBreak = .normal,
    letter_spacing: f32 = 0,
    word_spacing: f32 = 0,
    tab_size: TabSize = .{ .spaces = 8 },
    /// Where the first line starts.
    text_indent: Length = .{ .px = 0 },
    overflow_wrap: OverflowWrap = .normal,

    float: Float = .none,
    clear: Clear = .none,

    background_color: Color = Color.transparent,
    border_color: Color = Color.transparent,
    color: Color = Color.black,

    flex_direction: FlexDirection = .row,
    flex_wrap: FlexWrap = .nowrap,
    justify_content: JustifyContent = .normal,
    align_items: AlignItems = .normal,
    align_content: AlignContent = .stretch,
    align_self: AlignSelf = .auto,
    safe: SafeAlignment = .{},
    flex_grow: f32 = 0.0,
    flex_shrink: f32 = 1.0,
    flex_basis: Length = .auto,
    order: i32 = 0,

    row_gap: f32 = 0.0,
    column_gap: f32 = 0.0,
    /// Gaps that depend on the content box, instead of `row_gap` and `column_gap`.
    relative_row_gap: Length = .auto,
    relative_column_gap: Length = .auto,

    table_layout: TableLayout = .auto,
    border_collapse: BorderCollapse = .separate,
    border_spacing_x: f32 = 0.0,
    border_spacing_y: f32 = 0.0,
    caption_side: CaptionSide = .top,
    colspan: u16 = 1,
    rowspan: u16 = 1,

    justify_items: AlignItems = .normal,
    justify_self: AlignSelf = .auto,

    grid_template_columns: []const TrackSize = &.{},
    grid_template_rows: []const TrackSize = &.{},
    /// Optional CSS track template string (e.g. `"repeat(auto-fill, minmax(120px, 1fr))"`).
    /// When non-empty and `grid_template_columns` is empty, `layoutGrid` parses and expands it.
    grid_template_columns_spec: []const u8 = "",
    grid_template_rows_spec: []const u8 = "",
    /// What a grid asks for beyond the lists above, which this replaces.
    grid: ?*const @import("grid_template.zig").Grid = null,
    grid_flow: GridFlow = .{},
    /// Grid lines count from 1, or from -1 at the end of the explicit grid; 0 is `auto`.
    grid_column_start: i16 = 0,
    grid_column_end: i16 = 0,
    /// 0 where the style names no span, which then is 1.
    grid_column_span: u16 = 0,
    grid_row_start: i16 = 0,
    grid_row_end: i16 = 0,
    grid_row_span: u16 = 0,
    /// Names of the lines above, in case any has one.
    grid_line_names: ?*const @import("grid_placement.zig").LineNames = null,

    /// CSS Containment Level 3 container query properties.
    container_type: ContainerType = .normal,
    container_name: []const u8 = "",

    /// CSS Transform properties establishing a containing block for `absolute` and `fixed` descendants.
    has_transform: bool = false,
    /// Whether a transform, a filter or containment makes it hold what is positioned in it.
    holds_fixed: bool = false,
    transform_dx: f32 = 0.0,
    transform_dy: f32 = 0.0,
    transform_scale_x: f32 = 1.0,
    transform_scale_y: f32 = 1.0,

    pub fn textFont(self: *const LayoutStyle) text_measure.TextFont {
        return .{ .size = self.font_size, .id = self.font, .letter_spacing = self.letter_spacing, .word_spacing = self.word_spacing, .letters = self.letters() };
    }

    fn letters(self: *const LayoutStyle) writing_mode.Letters {
        return switch (self.writing.mode) {
            .horizontal_tb, .sideways_rl, .sideways_lr => .along,
            .vertical_rl, .vertical_lr => switch (self.text_orientation) {
                .mixed => .mixed,
                .upright => .upright,
                .sideways => .along,
            },
        };
    }

    pub fn isScrollContainer(self: *const LayoutStyle) bool {
        return self.overflow_x.isScrollContainer() or self.overflow_y.isScrollContainer();
    }

    /// Whether lines have their baseline in the middle, as those of upright letters.
    pub fn hasMiddleBaseline(self: *const LayoutStyle) bool {
        return self.letters() != .along;
    }

    /// Whether what is above the text in a line lies towards the next line.
    pub fn flipsLines(self: *const LayoutStyle) bool {
        return self.writing.mode == .vertical_lr;
    }

    /// How a box or text lies in its line, whose top is where lines start.
    pub fn alignmentInLine(self: *const LayoutStyle) VerticalAlign {
        if (!self.flipsLines()) return self.vertical_align;
        return switch (self.vertical_align) {
            .top => .bottom,
            .bottom => .top,
            else => |mode| mode,
        };
    }

    /// The baseline of a box of this height without lines, in a line of this style.
    pub fn baselineWithout(self: *const LayoutStyle, height: f32) f32 {
        if (self.hasMiddleBaseline()) return snap(height / 2);
        return if (self.flipsLines()) 0 else height;
    }

    /// The gap between rows in a content box of this height, which may be `indefinite`. What a share of that adds is zero then.
    pub fn usedRowGap(self: LayoutStyle, content_h: f32) f32 {
        return sanitizeNonNeg(self.relative_row_gap.resolve(content_h) orelse self.relative_row_gap.resolve(0) orelse self.row_gap);
    }

    pub fn usedColumnGap(self: LayoutStyle, content_w: f32) f32 {
        return sanitizeNonNeg(self.relative_column_gap.resolve(content_w) orelse self.relative_column_gap.resolve(0) orelse self.column_gap);
    }

    pub fn effectiveAspectRatio(self: LayoutStyle) ?f32 {
        const r = self.aspect_ratio orelse return null;
        if (!std.math.isFinite(r) or r <= 0.0) return null;
        return if (self.frame.isVertical()) 1 / r else r;
    }

    pub fn isQueryContainer(self: LayoutStyle) bool {
        return self.container_type != .normal;
    }

    /// Whether a box with a ratio grows to the height of its content (css-sizing-4, 5.1.2).
    pub fn keepsContentHeight(self: *const LayoutStyle) bool {
        return self.min_height == .auto and !self.overflow_y.clips() and self.container_type != .size;
    }

    /// The same for its width, if that comes from the height.
    pub fn keepsContentWidth(self: *const LayoutStyle) bool {
        return self.min_width == .auto and !self.overflow_x.clips() and self.container_type == .normal;
    }

    /// Whether some line or span says where the box lies in a grid.
    pub fn asksForGridArea(self: *const LayoutStyle) bool {
        return self.grid_column_start != 0 or self.grid_column_end != 0 or self.grid_column_span != 0 or
            self.grid_row_start != 0 or self.grid_row_end != 0 or self.grid_row_span != 0 or self.grid_line_names != null;
    }

    pub fn establishesFixedContainingBlock(self: LayoutStyle) bool {
        return self.has_transform or self.holds_fixed;
    }

    pub fn establishesAbsoluteContainingBlock(self: LayoutStyle, is_root: bool) bool {
        return is_root or self.position != .static or self.establishesFixedContainingBlock();
    }

    pub fn establishesBfc(self: LayoutStyle, is_root: bool) bool {
        if (is_root or self.flow_root) return true;
        if (self.position == .absolute or self.position == .fixed) return true;
        if (self.float != .none) return true;
        if (self.overflow_x.clips() or self.overflow_y.clips()) return true;
        if (self.container_type != .normal) return true;
        return switch (self.display) {
            .inline_block, .flex, .grid, .table, .table_cell, .table_caption => true,
            else => false,
        };
    }

    /// Whether the content of the cells of a table says nothing about its columns.
    pub fn hasFixedColumns(self: *const LayoutStyle) bool {
        return self.table_layout == .fixed and self.width != .auto;
    }

    /// Whether the box takes part in a line as a whole.
    pub fn isInlineAtomic(self: *const LayoutStyle) bool {
        return self.display == .inline_block or self.inline_level;
    }

    pub fn createsStackingContext(self: LayoutStyle, is_root: bool) bool {
        if (is_root) return true;
        if (self.position == .sticky) return true;
        if (self.position != .static and self.z_index != null) return true;
        if (self.opacity < 1.0) return true;
        if (self.has_transform) return true;
        return false;
    }

    /// `around` is the frame of the content of the container.
    /// `axis` is the one of `around` that the container aligns its items along.
    pub fn effectiveAlign(self: *const LayoutStyle, parent_align: AlignItems, around: Frame, axis: writing_mode.Axis) AlignItems {
        return self.align_self.orElse(parent_align).within(self.writing, around, axis);
    }

    pub fn hasSafeAlign(self: *const LayoutStyle, parent: *const LayoutStyle) bool {
        return if (self.align_self == .auto) parent.safe.align_items else self.safe.align_self;
    }

    pub fn hasSafeJustify(self: *const LayoutStyle, parent: *const LayoutStyle) bool {
        return if (self.justify_self == .auto) parent.safe.justify_items else self.safe.justify_self;
    }

    pub fn effectiveJustify(self: *const LayoutStyle, parent_justify: AlignItems, around: Frame) AlignItems {
        return self.justify_self.orElse(parent_justify).within(self.writing, around, .x);
    }
};
