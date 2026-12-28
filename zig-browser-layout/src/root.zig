//! Layout: boxes, their geometry and the display list.
//!
//! Module map
//! - box: limits, ids, rectangles, edges and colours. style: `LayoutStyle` and its value types.
//! - tree: nodes and the layout tree. text_measure: how text is measured.
//! - positioning: `layoutTree`; relative, absolute, fixed and sticky boxes, and clips.
//! - flow: one box and the choice of its formatting context. block_flow: the children of a block
//!   container. margin_strut: collapsing margins. float_context: floats.
//! - edges: margins and paddings that depend on the containing block, `auto` margins.
//! - inline_items: the words and boxes of a paragraph. inline_flow: its lines. bidi_order: lines that run in both directions.
//! - flex_widths: how wide a flex container is if its items decide.
//! - static_position: where an absolutely positioned box lies by its alignment.
//! - content_width, intrinsic_width, sizing: used widths, min/max-content widths, clamping and ratios.
//!   replaced_size: boxes whose content has a size of its own.
//! - flex: flexbox.
//! - grid: grid layout. grid_template: track lists. grid_tracks: track sizes. grid_placement: cells.
//!   grid_columns: the cells and columns that layout and the widths of the content share.
//! - table: table layout. table_rows: its rows. table_cells: where the cells are. table_columns: column widths.
//! - scroll_extents: scrollable size. container: container queries.
//! - geometry: DOM rectangles and intersection. hit: hit tests and scrolling.
//! - paint_list: the display list in paint order.

const box_mod = @import("box.zig");
const style = @import("style.zig");
const scroll_extents = @import("scroll_extents.zig");
const tree = @import("tree.zig");
const text_measure = @import("text_measure.zig");
const replaced_size = @import("replaced_size.zig");
const sizing = @import("sizing.zig");
const grid_template = @import("grid_template.zig");
const paint_list = @import("paint_list.zig");
const positioning = @import("positioning.zig");
const hit = @import("hit.zig");
const geometry = @import("geometry.zig");

pub const container = @import("container.zig");

pub const box = struct {
    pub const max_depth = box_mod.max_depth;
    pub const max_display_commands = box_mod.max_display_commands;
    pub const invalid_node = box_mod.invalid_node;
    pub const Float = style.Float;
    pub const Clear = style.Clear;
    pub const WhiteSpace = style.WhiteSpace;
    pub const buildAxisClipRect = box_mod.buildAxisClipRect;
};

pub const flow = struct {
    pub const accumulateScrollExtents = scroll_extents.accumulateScrollExtents;
};

pub const NodeId = box_mod.NodeId;
pub const invalid_node = box_mod.invalid_node;
pub const Rect = box_mod.Rect;
pub const Edges = box_mod.Edges;
pub const Color = box_mod.Color;
pub const Length = style.Length;
pub const Calc = style.Calc;
pub const RelativeEdges = @import("edges.zig").RelativeEdges;
pub const UsedTracks = tree.UsedTracks;
pub const Display = style.Display;
pub const Position = style.Position;
pub const Overflow = style.Overflow;
pub const FlexDirection = style.FlexDirection;
pub const JustifyContent = style.JustifyContent;
pub const AlignContent = style.AlignContent;
pub const AlignItems = style.AlignItems;
pub const AlignSelf = style.AlignSelf;
pub const TrackSize = style.TrackSize;
pub const LayoutStyle = style.LayoutStyle;
pub const LayoutNode = tree.LayoutNode;
pub const LayoutTree = tree.LayoutTree;
pub const LayoutError = box_mod.LayoutError;
pub const TextMeasurer = text_measure.TextMeasurer;
pub const TextMetrics = text_measure.TextMetrics;
pub const FallbackMeasurer = text_measure.FallbackMeasurer;
pub const TextFont = text_measure.TextFont;
pub const zero_width_space = text_measure.zero_width_space;
pub const tabWidth = text_measure.tabWidth;
pub const ClusterQuery = text_measure.ClusterQuery;
pub const ClusterPosition = text_measure.ClusterPosition;
pub const collapseVerticalMargins = sizing.collapseVerticalMargins;
pub const Natural = replaced_size.Natural;
pub const resolveReplacedSize = replaced_size.resolve;
pub const parseTrackList = grid_template.parseTrackList;
pub const parseTemplate = grid_template.parseTemplate;
pub const parseAreas = grid_template.parseAreas;
pub const Grid = grid_template.Grid;
pub const GridLengths = grid_template.Lengths;
pub const GridLineNames = @import("grid_placement.zig").LineNames;

pub const DisplayList = paint_list.DisplayList;
pub const layoutTree = positioning.layoutTree;
pub const containingBlock = @import("static_position.zig").containingBlock;
pub const buildDisplayList = paint_list.buildDisplayList;

pub const hitTest = hit.hitTest;
pub const scrollBy = hit.scrollBy;
pub const scrollTo = hit.scrollTo;

pub const ContainerRule = container.ContainerRule;
pub const findQueryContainer = container.findQueryContainer;
pub const evaluateContainerQuery = container.evaluateContainerQuery;
pub const layoutTreeWithContainerQueries = container.layoutTreeWithContainerQueries;

pub const getScrollBoxMetrics = geometry.getScrollBoxMetrics;
pub const getBoundingClientRect = geometry.getBoundingClientRect;
pub const getClientRects = geometry.getClientRects;
pub const getOffsetMetrics = geometry.getOffsetMetrics;
pub const isFixedToViewport = geometry.isFixedToViewport;
pub const computeIntersection = geometry.computeIntersection;
pub const hasCrossedThreshold = geometry.hasCrossedThreshold;
