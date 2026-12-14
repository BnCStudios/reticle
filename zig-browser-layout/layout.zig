pub const ContainedAutoColumn = @import("contained_auto_column.zig");
pub const ContainedFlexBoundary = @import("contained_flex_boundary.zig");
pub const root_scroll_axis = @import("root_scroll_axis.zig");
pub const inline_grid_text = @import("inline_grid_text.zig");
const builtin = @import("builtin");
const std = @import("std");
const tab_strip = @import("tab_strip.zig");
pub const TabRole = enum { none, row, item, wrapper, anchor };
pub const AutoTable = @import("auto_table.zig");
pub const floats = @import("float_flow.zig");
pub const multicol = @import("multicol_flow.zig");
pub const grid = @import("grid_tracks.zig");
pub const IntrinsicColumnSubgrid = @import("intrinsic_column_subgrid.zig");
pub const OwnedSubgridRowFlow = @import("owned_subgrid_row_flow.zig");
pub const GapRuleGeometry = @import("gap_rule_geometry.zig");
pub const ImageFallbackGeometry = @import("image_fallback_geometry.zig");
pub const ImageFallbackInk = @import("image_fallback_ink.zig");
pub const grouped_grid_flow = @import("grouped_grid_flow.zig");
pub const OwnedGridCard = @import("owned_grid_card.zig");
pub const GridReplacedFlex = @import("grid_replaced_flex.zig").Fit;
const subgrid_scene = @import("grid_subgrid_scene.zig");
const grid_subgrid = @import("grid_subgrid.zig");
const intrinsic_grid_tracks = @import("grid_intrinsic_tracks.zig");
const flexible_grid_minimum = @import("grid_flex_minimum.zig");
const GridNoninkSpan = @import("grid_nonink_span.zig");
pub const GridItemAlignment = enum { stretch, start, center, end };
const grid_end_text = @import("grid_end_text.zig");
pub const GridEndTextPaint = grid_end_text.Paint;
pub const GridTemplate = struct {
    pub const Repeat = grid.AutoRepeat;
    columns: []const grid.Track,
    rows: []const grid.Track,
    subgrid_columns: bool = false,
    subgrid_column_gap: ?u32 = null,
    auto_columns: []const grid.Track = &.{},
    auto_rows: []const grid.Track = &.{},
    column_repeat: ?Repeat = null,
    row_repeat: ?Repeat = null,
    mode: grid.Mode = .row_sparse,
    column_gap: u32 = 0,
    row_gap: u32 = 0,
    stretch_columns: bool = true,
    stretch_rows: bool = true,
    align_columns: grid.Alignment = .start,
    align_rows: grid.Alignment = .start,
    justify_items_inline: GridItemAlignment = .stretch,
    align_items_at_center: bool = false,
    allow_visible_overflow: bool = false,
    passive_root_track_overhang: ?GridOverhangSource = null,
    passive_root_intrinsic_span: ?GridNoninkSpan.Source = null,
    pinned_equal_flex_rounding: bool = false,
    checked_dual_text_halves: bool = false,
};

/// Static source authorization is separate from the exact track/area
/// measurement. This cannot authorize an overlarge child paint box.
pub const GridOverhangSource = struct { owner: u32, cells: usize };

const flex_rows = @import("flex_row.zig");
const advanced_flex = @import("flex_advanced.zig");
pub const PairedCtaLayout = @import("paired_cta_layout.zig");
pub const FlexRow = flex_rows.Row;
pub const FlexAlign = flex_rows.Align;
pub const FlexBasis = union(enum) { auto, content, px: u32, percent: u32 };
pub const FlexSizing = struct {
    basis: FlexBasis = .auto,
    grow: f64 = 0,
    shrink: f64 = 1,
    order: i32 = 0,
    alignment_override: ?FlexAlign = null,
};

pub const max_blocks = 256;
pub const max_text_bytes = 65_536;
pub const max_document_height = 16_777_216;
pub const max_viewport_axis = 32_768;
pub const max_metric = 128;

/// Owned inline and block bounds produced by an independently formatted
/// compound in-flow row. The outer flex solver may not resize its payload.
pub const CompoundRowSize = struct { width_64: u32, height_64: u32 };

/// Inline contribution of a single neutral, centered control carrier,
/// whose child was measured from its actual CSS and source roster.
pub const CenteredControlBasis = struct {
    child: u32,
    intrinsic_minimum_64: u32,
    block_height_64: u32,
    child_inline: union(enum) { fill, definite_px64: u32 },

    pub fn minimum(self: CenteredControlBasis) LayoutError!u32 {
        if (self.child == 0 or self.intrinsic_minimum_64 == 0 or self.block_height_64 == 0 or
            self.intrinsic_minimum_64 > max_viewport_axis * subpixels_per_px or
            self.block_height_64 > max_viewport_axis * subpixels_per_px)
            return error.UnsupportedFlexDescendantFlow;
        return switch (self.child_inline) {
            .fill => self.intrinsic_minimum_64,
            .definite_px64 => |width| if (width >= self.intrinsic_minimum_64 and width <= max_viewport_axis * subpixels_per_px)
                width
            else
                error.UnsupportedFlexDescendantFlow,
        };
    }

    pub fn localButton(self: CenteredControlBasis, width_64: u32, height_64: u32) LayoutError!struct { x_64: u32, y_64: u32, width_64: u32, height_64: u32 } {
        if (width_64 < try self.minimum() or height_64 < self.block_height_64)
            return error.UnsupportedFlexDescendantFlow;
        const used = switch (self.child_inline) {
            .fill => width_64,
            .definite_px64 => |v| v,
        };
        return .{ .x_64 = (width_64 - used) / 2, .y_64 = (height_64 - self.block_height_64) / 2, .width_64 = used, .height_64 = self.block_height_64 };
    }
};

/// The real regular desktop adjacent cluster: an already measured
/// nowrap local-link group, followed by the complete visible icon run.
/// This is a private sizing lease, not a new DOM box or paint receipt.
pub const AdjacentNavBasis = struct {
    pub const Group = struct {
        source: u32,
        min_inline_64: u32,
        block_64: u32,
        before_64: u32 = 0,
        after_64: u32 = 0,
    };
    owner: u32,
    parent: u32,
    links: Group,
    icons: Group,
    gap_64: u32,

    pub fn dimensions(self: AdjacentNavBasis) LayoutError!struct { inline_64: u32, block_64: u32 } {
        if (self.parent == 0 or self.parent >= self.owner or self.owner >= self.links.source or self.links.source >= self.icons.source or
            self.links.min_inline_64 == 0 or self.icons.min_inline_64 == 0 or self.links.block_64 == 0 or self.icons.block_64 == 0 or
            self.icons.before_64 != 0 or self.icons.after_64 != 0 or self.gap_64 > 64 * subpixels_per_px or
            self.links.block_64 % subpixels_per_px != 0 or self.icons.block_64 % subpixels_per_px != 0)
            return error.UnsupportedFlexDescendantFlow;
        const inline_64 = @as(u64, self.links.before_64) + self.links.min_inline_64 + self.links.after_64 + self.gap_64 + self.icons.min_inline_64;
        const block_64 = @max(self.links.block_64, self.icons.block_64);
        if (inline_64 > max_viewport_axis * subpixels_per_px or block_64 > 128 * subpixels_per_px)
            return error.UnsupportedFlexDescendantFlow;
        return .{ .inline_64 = @intCast(inline_64), .block_64 = block_64 };
    }
};

pub const AspectRatio = struct { wide: u32, tall: u32, content_basis: bool = false };

pub const BlockKind = enum { text, control, link };
pub const BoxSizing = enum { content_box, border_box };
pub const WhiteSpace = enum {
    normal,
    nowrap,
    pre,
    pre_wrap,
    pre_line,
    break_spaces,

    fn collapsedSoftWrap(mode: WhiteSpace) bool {
        return mode == .normal or mode == .pre_line;
    }

    fn segmentBreaks(mode: WhiteSpace) bool {
        return mode == .pre or mode == .pre_wrap or mode == .pre_line or mode == .break_spaces;
    }
};
// break_all is an internal effective line policy, not a value of the
// authored overflow-wrap property.
pub const OverflowWrap = enum { normal, anywhere, break_word, break_all };
pub const AsciiWordBreak = @import("ascii_word_break.zig");
pub const Insets = struct {
    top: u32 = 0,
    right: u32 = 0,
    bottom: u32 = 0,
    left: u32 = 0,

    fn horizontal(self: Insets) u32 {
        return self.left + self.right;
    }

    fn vertical(self: Insets) u32 {
        return self.top + self.bottom;
    }

    fn bounded(self: Insets) bool {
        return self.top <= max_viewport_axis and self.right <= max_viewport_axis and
            self.bottom <= max_viewport_axis and self.left <= max_viewport_axis;
    }

    fn uniform(value: u32) Insets {
        return .{ .top = value, .right = value, .bottom = value, .left = value };
    }
};
/// Signed margins move a box without changing its painted dimensions.
pub const Margins = struct {
    top: i32 = 0,
    right: i64 = 0,
    bottom: i32 = 0,
    left: i64 = 0,

    fn bounded(m: Margins) bool {
        return @abs(m.top) <= max_viewport_axis and @abs(m.bottom) <= max_viewport_axis and
            @abs(m.left) <= max_viewport_axis and @abs(m.right) <= max_viewport_axis;
    }
};

/// Extrema of one adjoining vertical-margin set. The net margin alone is
/// insufficient when joining another set (e.g., across the body boundary).
pub const MarginStrut = struct {
    /// Largest positive and most negative adjoining margins in px64.
    positive: i32 = 0,
    negative: i32 = 0,

    pub fn include(self: MarginStrut, margin: i32) MarginStrut {
        return self.include64(margin * subpixels_per_px);
    }

    pub fn include64(self: MarginStrut, margin: i32) MarginStrut {
        return .{ .positive = @max(self.positive, margin), .negative = @min(self.negative, margin) };
    }

    pub fn merge(a: MarginStrut, b: MarginStrut) MarginStrut {
        return .{ .positive = @max(a.positive, b.positive), .negative = @min(a.negative, b.negative) };
    }

    pub fn value64(self: MarginStrut) i32 {
        return self.positive + self.negative;
    }

    pub fn value(self: MarginStrut) i32 {
        return @divTrunc(self.value64(), subpixels_per_px);
    }
};

pub const Width = union(enum) { px: u32, percent: u32 };

/// A bounded base-ten authored coefficient. Convert once at used sizing,
/// not during parsing or certificate admission.
pub const FractionalWidth = struct {
    significand: u64,
    scale: u8,
    unit: enum { px, percent },

    pub fn resolve(self: FractionalWidth, containing_px64: u32) LayoutError!u32 {
        @setFloatMode(.strict);
        if (self.scale == 0 or self.scale > 12) return error.InvalidMetrics;
        var divisor: u64 = 1;
        for (0..self.scale) |_| divisor *= 10;
        if (self.significand > max_viewport_axis * divisor) return error.InvalidMetrics;
        var spelling: [32]u8 = undefined;
        const decimal = std.fmt.bufPrint(&spelling, "{d}e-{d}", .{ self.significand, self.scale }) catch unreachable;
        const magnitude = std.fmt.parseFloat(f32, decimal) catch return error.InvalidMetrics;
        const basis: f32 = @as(f32, @floatFromInt(containing_px64)) / subpixels_per_px;
        const used = if (self.unit == .px) magnitude else (magnitude * basis) / 100;
        const scaled = used * subpixels_per_px;
        if (!std.math.isFinite(scaled) or scaled > max_viewport_axis * subpixels_per_px) return error.InvalidMetrics;
        return @intFromFloat(scaled);
    }
};
pub const FlexOverflow = enum { visible, clip, scrollable };
pub const IntrinsicWidth = enum { min_content, max_content, fit_content };

pub const InlineIntrinsic = struct {
    min_64: u32,
    max_64: u32,

    fn used(self: InlineIntrinsic, mode: IntrinsicWidth, available: u32) LayoutError!u32 {
        const size = switch (mode) {
            .min_content => self.min_64,
            .max_content => self.max_64,
            .fit_content => @min(self.max_64, @max(self.min_64, available * subpixels_per_px)),
        };
        if (size % subpixels_per_px != 0) return error.UnsupportedIntrinsicInlineSize;
        return size / subpixels_per_px;
    }
};

pub const ascii_printable_count = 95;
pub const subpixels_per_px = 64;
pub const max_unicode_glyphs = 32;
pub const UnicodeGlyph = struct {
    source: enum { scalar, ascii_base_mark_pair, captured_latin_ligature, captured_latin_scalar } = .scalar,
    byte_start: usize,
    byte_len: u8,
    glyph_id: u16,
    advance_64: u32,
    /// A fallback affects this glyph, not the block's line strut.
    fallback_face_id: ?u32 = null,
};
pub const Cluster = struct { byte_len: u8, advance_64: u32 };
/// Unhinted capture outline bounds relative to the positioned run's pen
/// origin and baseline. Coordinates are signed px64 in paint space (y down),
/// rounded outwards; they describe outlines, not Chromium raster coverage.
pub const OutlineRunInk = struct {
    left_64: i32,
    top_64: i32,
    right_64: i32,
    bottom_64: i32,
};

pub const FaceMetrics = struct {
    face_id: u32,
    ascent_64: u32,
    descent_64: u32,
    normal_line_height: u32,
    x_height_64: ?u32 = null,
    cap_height_64: ?u32 = null,
    /// Provider-attested ink confinement to each advance/ascent/descent cell.
    tight_cell_ink: bool = false,
    /// Distinct from Ahem: the trusted outline fits the natural cell.
    ordinary_cell_ink: bool = false,
    /// Rounded outward design-outline extents for the exact approved run.
    ordinary_cell_extents_64: ?struct { above: u32, below: u32 } = null,
    /// Whole-run proof; valid only when publishing one uninterrupted line.
    nominal_vertical_ink: ?struct { above: u32, below: u32 } = null,
    ordinary_single_line_ink: ?struct { above: u32, below: u32 } = null,
    /// Outward right edge of the exact verified positioned glyph run.
    clipped_run_right_ink_64: ?u32 = null,
    measured_outline_run_ink: ?OutlineRunInk = null,
    /// Prepared-byte-specific captured alphabetic baseline policy.
    /// Only consumers with the initial pinned Chromium profile may use it.
    pinned_capture_integral_baseline: bool = false,
    /// Exact captured metrics policy for a calibrated mixed-font inline box.
    capture_inline_band_role: enum { none, strut, strut_24_regular_for_500, ink, bolder_24_authentic_700, badge_14_authentic_700 } = .none,
    /// Whole shaped run, not isolated nominal advances. Left edge is
    /// proved nonnegative by the producer before it sets this witness.
    positioned_inline_ink: ?struct { above: u32, below: u32, right: u32 } = null,
    /// Zero marks an unavailable glyph, not a usable zero advance.
    advances_64: [ascii_printable_count]u32,
    unicode: [max_unicode_glyphs]UnicodeGlyph = undefined,
    unicode_count: u8 = 0,

    pub fn advance(self: *const FaceMetrics, byte: u8) u32 {
        if (byte < ' ' or byte > '~') return 0;
        return self.advances_64[byte - ' '];
    }

    pub fn unicodeAt(self: *const FaceMetrics, start: usize) ?UnicodeGlyph {
        if (self.unicode_count > self.unicode.len) return null;
        var lo: usize = 0;
        var hi: usize = self.unicode_count;
        while (lo < hi) {
            const mid = lo + (hi - lo) / 2;
            const g = self.unicode[mid];
            if (start < g.byte_start) hi = mid else if (start > g.byte_start) lo = mid + 1 else return g;
        }
        return null;
    }

    pub fn clusterAt(self: *const FaceMetrics, text: []const u8, start: usize) ?Cluster {
        if (start >= text.len) return null;
        const g = self.unicodeAt(start) orelse {
            const advance_64 = self.advance(text[start]);
            return if (advance_64 == 0) null else .{ .byte_len = 1, .advance_64 = advance_64 };
        };
        if (g.byte_len == 0 or g.byte_len > text.len - start or g.glyph_id == 0 or g.advance_64 == 0) return null;
        const original = text[start..][0..g.byte_len];
        const skip: usize = switch (g.source) {
            .captured_latin_ligature => {
                if (g.fallback_face_id != null or original.len < 2 or original.len > 4) return null;
                for (original) |c| if (!std.ascii.isAlphabetic(c)) return null;
                return .{ .byte_len = g.byte_len, .advance_64 = g.advance_64 };
            },
            .scalar, .captured_latin_scalar => 0,
            .ascii_base_mark_pair => ahem: {
                if (original.len < 3 or !std.ascii.isAlphabetic(original[0])) return null;
                break :ahem 1;
            },
        };
        const n = std.unicode.utf8ByteSequenceLength(original[skip]) catch return null;
        if (n == 1 or skip + n != original.len) return null;
        _ = std.unicode.utf8Decode(original[skip..]) catch return null;
        return .{ .byte_len = g.byte_len, .advance_64 = g.advance_64 };
    }
};

pub const Align = enum { left, center, right, justify };
pub const TextBoxTrim = struct {
    start: bool,
    end: bool,
    cap_start: bool,
    alphabetic_end: bool,

    pub fn extents(self: TextBoxTrim, face: FaceMetrics, line_height: u32) ?[2]i64 {
        const ascent = @divFloor(@as(i64, face.ascent_64) + subpixels_per_px / 2, subpixels_per_px) * subpixels_per_px;
        const descent = @divFloor(@as(i64, face.descent_64) + subpixels_per_px / 2, subpixels_per_px) * subpixels_per_px;
        const leading = @as(i64, line_height) - ascent - descent;
        const untrimmed = ascent + @divFloor(leading, 2);
        const cap = if (self.start and self.cap_start) face.cap_height_64 orelse return null else ascent;
        if (cap <= 0 or cap > max_metric * subpixels_per_px) return null;
        const above = if (self.start) cap else untrimmed;
        const below = if (self.end) (if (self.alphabetic_end) @as(i64, 0) else descent) else @as(i64, line_height) - untrimmed;
        if (above + below <= 0 or above + below > max_metric * subpixels_per_px) return null;
        return .{ above, below };
    }
};

pub const TextMetrics = struct {
    face: FaceMetrics,
    font_px: f64,
    line_height: u32,
    line_height_64: ?u32 = null,
    trim: ?TextBoxTrim = null,
    alignment: Align = .left,
    /// A paragraph's final line and the line before a forced break.
    /// Null means auto: inherit text-align except justify, which becomes left.
    alignment_last: ?Align = null,
    /// Restricted stock line baseline relative to the line box. Derived
    /// from the same witnessed shaping/profile as the published pens.
    calibrated_baseline_64: ?u32 = null,

    fn valid(self: *const TextMetrics) bool {
        return self.face.face_id != 0 and std.math.isFinite(self.font_px) and self.font_px > 0 and
            self.font_px <= max_metric and self.line_height > 0 and self.line_height <= max_metric and
            (self.line_height_64 == null or (self.line_height_64.? > 0 and self.line_height_64.? <= max_metric * subpixels_per_px)) and
            self.face.normal_line_height > 0 and self.face.normal_line_height <= max_metric and
            self.face.ascent_64 <= max_metric * subpixels_per_px and
            self.face.descent_64 <= max_metric * subpixels_per_px and
            self.face.ascent_64 + self.face.descent_64 != 0 and
            (if (self.calibrated_baseline_64) |y| self.trim == null and y <= self.advanceY() else true) and
            (if (self.trim) |t| t.extents(self.face, self.advanceY()) != null else true);
    }

    pub fn advanceY(self: *const TextMetrics) u32 {
        return self.line_height_64 orelse self.line_height * subpixels_per_px;
    }

    /// The native line strut, independent from any parent line placement.
    pub fn strutExtents(self: *const TextMetrics) ?[2]i32 {
        if (!self.valid()) return null;
        const baseline_64 = self.baseline(0);
        if (baseline_64 < 0 or baseline_64 > self.advanceY()) return null;
        return .{ @intCast(baseline_64), @intCast(@as(i64, self.advanceY()) - baseline_64) };
    }

    pub fn canFitInkInLine(self: *const TextMetrics) bool {
        if (self.advanceY() >= self.face.ascent_64 + self.face.descent_64) return true;
        const ink = self.face.ordinary_cell_extents_64 orelse return false;
        if (!self.face.ordinary_cell_ink) return false;
        const y = self.baseline(0);
        return y >= ink.above and y + ink.below <= self.advanceY();
    }

    pub fn canFitNominalVerticalInkInLine(self: *const TextMetrics) bool {
        const ink = self.face.nominal_vertical_ink orelse return false;
        const base = self.baseline(0);
        return self.trim == null and base >= ink.above and base + ink.below <= self.advanceY();
    }

    pub fn canFitWholeRunInkInLine(self: *const TextMetrics) bool {
        const ink = self.face.ordinary_single_line_ink orelse return false;
        const y = self.baseline(0);
        return y >= ink.above and y + ink.below <= self.advanceY();
    }

    fn baseline(self: *const TextMetrics, top_64: u32) i64 {
        if (self.calibrated_baseline_64) |y| return @as(i64, top_64) + y;
        const ink_height = self.face.ascent_64 + self.face.descent_64;
        const leading = @as(i64, self.advanceY()) - ink_height;
        return @as(i64, top_64) + self.face.ascent_64 + @divFloor(leading, 2);
    }
};

pub const AutoMargins = struct {
    left: bool = false,
    right: bool = false,

    /// CSS 2.2 §10.3.3: receivers get positive leftover width; when
    /// overconstrained, auto margins are zero before the LTR end adjustment.
    pub fn leftOffset(auto: AutoMargins, leftover: i64) LayoutError!i64 {
        if (!auto.left or leftover <= 0) return 0;
        if (!auto.right) return leftover;
        if (@mod(leftover, 2) != 0) return error.UnsupportedFractionalMargin;
        return @divExact(leftover, 2);
    }
};

/// A computed font/line-height override over an exact normalized UTF-8 run.
/// The provider's non-ASCII glyph offsets are relative to this slice.
pub const InlineMetricRun = struct {
    start: usize,
    end: usize,
    metrics: *const TextMetrics,
    advances_64: []const u32 = &.{},
    raise_64: i32 = 0,
};
const max_inline_metric_runs = 32;

pub const PercentPadding = struct {
    top: ?f64 = null,
    right: ?f64 = null,
    bottom: ?f64 = null,
    left: ?f64 = null,

    pub fn any(padding: PercentPadding) bool {
        return padding.top != null or padding.right != null or padding.bottom != null or padding.left != null;
    }

    pub fn resolve(padding: PercentPadding, baseline: Insets, containing_width: u32) LayoutError!Insets {
        var used = baseline;
        inline for (.{ "top", "right", "bottom", "left" }) |side| {
            if (@field(padding, side)) |percent| {
                const value = (percent * @as(f64, @floatFromInt(containing_width))) / 100;
                if (!std.math.isFinite(value) or value < 0 or value > max_viewport_axis) return error.InvalidMetrics;
                const pixel = @round(value);
                if (@abs(value - pixel) > 1e-9) return error.UnsupportedFractionalPadding;
                @field(used, side) = @intFromFloat(pixel);
            }
        }
        return used;
    }
};

/// Resolved against the formatting context's own definite available
/// space, not treated as 100% of whichever box-sizing basis was selected.
pub const StretchSizing = packed struct {
    width: bool = false,
    min_width: bool = false,
    max_width: bool = false,
    height: bool = false,
    min_height: bool = false,
    max_height: bool = false,

    pub fn inlineAxis(value: StretchSizing) bool {
        return value.width or value.min_width or value.max_width;
    }
    pub fn blockAxis(value: StretchSizing) bool {
        return value.height or value.min_height or value.max_height;
    }
    pub fn any(value: StretchSizing) bool {
        return value.inlineAxis() or value.blockAxis();
    }
};

pub const CardTextAlignment = enum { start, center, end };

/// Authenticated, geometry-only picture contribution in one detached
/// ordered column. The actual viewport decision is owned by intake.
pub const OrderedGridPicture = struct {
    width: u32,
    height: u32,
    max_inline: u32,
    basis: enum { verified_response, author_fallback, settled_author_alternate } = .verified_response,
    settled_alternate: ?*const ImageFallbackGeometry.AltBlockFit = null,

    pub fn heightFor(self: OrderedGridPicture, width_64: u32) LayoutError!u32 {
        if (self.basis == .settled_author_alternate) {
            const alt = self.settled_alternate orelse return error.UnsupportedGridScope;
            const dimensions = alt.hints.axes;
            if (self.width != dimensions.inline_px or self.height != dimensions.block_px or self.max_inline != dimensions.inline_px)
                return error.UnsupportedGridScope;
            return (alt.resolve(width_64) catch return error.UnsupportedGridScope).holder_block_64;
        }
        if (self.settled_alternate != null) return error.UnsupportedGridScope;
        // An author presentational ratio is not a decoded image size.
        // Widen only the ratio terms, not the accepted response dimensions.
        const max_ratio_axis: u32 = if (self.basis == .author_fallback) 4096 else 1024;
        if (self.width == 0 or self.height == 0 or self.width > max_ratio_axis or self.height > max_ratio_axis or
            self.max_inline == 0 or self.max_inline > max_viewport_axis or width_64 == 0 or
            width_64 > self.max_inline * subpixels_per_px)
            return error.UnsupportedGridScope;
        const height = @as(u64, width_64) * self.height / self.width;
        if (height == 0 or height > max_viewport_axis * subpixels_per_px) return error.UnsupportedGridScope;
        return @intCast(height);
    }
};

/// Measured baseline strut + authenticated inline raster ratio. There
/// are no paint semantics here; intake certifies viewport disjointness
/// only after final placement of the real figure.
pub const OrdinaryRasterFigure = struct {
    width: u32,
    height: u32,
    strut_above_64: u32,
    strut_below_64: u32,

    pub const Used = struct { x_64: u32, y_64: u32, width_64: u32, height_64: u32, line_64: u32 };

    pub fn used(self: OrdinaryRasterFigure, width_64: u32) LayoutError!Used {
        if (self.width == 0 or self.height == 0 or self.width > 1536 or self.height > 1536 or
            self.strut_above_64 > 128 * subpixels_per_px or self.strut_below_64 > 128 * subpixels_per_px or
            width_64 == 0 or width_64 > max_viewport_axis * subpixels_per_px)
            return error.InvalidMetrics;
        const w = @min(width_64, self.width * subpixels_per_px);
        const h: u32 = @intCast(@as(u64, w) * self.height / self.width);
        if (h == 0) return error.InvalidMetrics;
        const a = @max(h, self.strut_above_64);
        return .{ .x_64 = (width_64 - w) / 2, .y_64 = a - h, .width_64 = w, .height_64 = h, .line_64 = a + self.strut_below_64 };
    }
};

/// One width-first, independently admitted nested content contribution.
/// Only owned Grid flow may call this; the input is a real local BoxModel,
/// not a viewport or estimated track width. The producer must be deterministic
/// and side-effect-free across trial and final measurement. It owns no paint.
pub const OwnedGridNestedContent = struct {
    role: enum { nested_in_grid, ordinary_in_flow } = .nested_in_grid,
    parent_id: u32,
    source_id: u32,
    ctx: *const anyopaque,
    measure: *const fn (*const anyopaque, Basis) ?Used,

    pub const Basis = struct {
        parent_id: u32,
        source_id: u32,
        containing_px64: u32,
        content_px64: u32,
    };
    pub const Used = struct {
        inline_px64: u32,
        block_px64: u32,
    };
};

pub const OwnedInitialBlockExtent = struct {
    source: u32,
    parent_source: u32,
    height_64: u32,
    preceding_source: ?u32 = null,
    role: enum { contained, ordinary_footer },
};

pub const OrdinaryInlineMath = @import("ordinary_inline_math.zig");
const ParentOwnedFlex = @import("parent_owned_flex.zig");

const AssignedBlock = @import("parent_assigned_block.zig");
pub const parent_assigned_block_child_limit = AssignedBlock.child_limit;
pub const ParentAssignedBlockFlow = AssignedBlock.Flow;
const BlockReflow = AssignedBlock.Reflow(Block, Insets, Margins, AutoMargins, directAssignedFlexLeaf, plainOwnedFlowChild, .{
    .subpixels_per_px = subpixels_per_px, .max_axis_px = max_viewport_axis,
});
const DefiniteFlexInline = OrdinaryInlineMath.DefiniteFlex;

/// A proved ordinary size-contained leaf contributes this empty-content
/// substitute to intrinsic sizing. It is not an author width, a child,
/// a new stacking context, or suppression of actual text paint.
pub const InitialSizeContainment = struct { inline_px: u32, block_px: u32 };
/// A sole in-flow word is measured by the same verified face that will
/// paint it. Merely setting flex_precise_text does not create this witness.
pub const OwnedFlexWord = @import("owned_flex_word.zig").OwnedFlexWord;

pub const Block = struct {
    /// A caller-bound, single text link can carry exact intrinsic geometry.
    owned_intrinsic_action: bool = false,
    id: u32,
    text: []const u8,
    kind: BlockKind = .text,
    disabled: bool = false,
    // Optional arena-owned observer of the actual solved formatting slot.
    // Publication belongs to intake after the full layout succeeds.
    gap_rule_stage: ?*GapRuleGeometry.Stage = null,
    content_width: ?u32 = null,
    owned_grid_nested_content: ?*const OwnedGridNestedContent = null,
    relative_width: ?u32 = null,
    fractional_width: ?FractionalWidth = null,
    ordinary_inline_math: ?*const OrdinaryInlineMath.Recipe = null,
    intrinsic_width: ?IntrinsicWidth = null,
    initial_size_containment: ?InitialSizeContainment = null,
    ordinary_max_content_parent: bool = false,
    /// Admitted ordinary non-replaced block box, not SVG/image/control or
    /// an anonymous/positioned paint plan. Only used as a child's witness.
    ordinary_fit_child: bool = false,
    min_width: ?Width = null,
    max_width: ?Width = null,
    content_height: ?u32 = null,
    /// CSS used content height of an independently proved replaced block.
    replaced_block_height_64: ?u32 = null,
    replaced_column_height_64: ?u32 = null,
    /// Single anonymous in-flow text item in a source-owned flex heading.
    owned_column_flex_text: ?struct { source: u32, parent: u32, kind: enum { word_heading, fitting_caption } = .word_heading } = null,
    owned_paired_cta_row: ?*const PairedCtaLayout.Row = null,
    ordinary_raster_figure: ?OrdinaryRasterFigure = null,
    /// Exact used block size of a separately proved terminal inert leaf.
    terminal_block_height_64: ?u32 = null,
    // A separately measured, source-bound block keeps its real parent,
    // margins and border. The caller must validate final aperture paint.
    owned_initial_block_extent: ?OwnedInitialBlockExtent = null,
    relative_height: ?u32 = null,
    aspect_ratio: ?AspectRatio = null,
    min_height: ?Width = null,
    max_height: ?Width = null,
    stretch: StretchSizing = .{},
    padding: ?Insets = null,
    percent_padding: PercentPadding = .{},
    border_width: u32 = 0,
    border_edges: ?Insets = null,
    margin: Margins = .{},
    auto_margin: AutoMargins = .{},
    percent_margin: Margins = .{},
    box_sizing: BoxSizing = .content_box,
    white_space: WhiteSpace = .normal,
    overflow_wrap: OverflowWrap = .normal,
    /// CSS 2 normal-flow constraint resolves the start margin in the
    /// containing box's direction when both physical margins are specified.
    rtl_containing: bool = false,
    // True only for internal segment markers inserted by HTML forced breaks.
    forced_break: bool = false,
    font: ?*const TextMetrics = null,
    /// Optional exact ASCII advance by normalized byte index. Zero delegates
    /// to the block strut face. Slices are borrowed for this layout only.
    inline_advances_64: []const u32 = &.{},
    inline_metric_runs: []const InlineMetricRun = &.{},
    /// Independent containing line strut, only with one inline-grid atom and
    /// no other inline participants (a sibling block terminates the line).
    inline_grid_line: ?[2]i32 = null,
    /// Solitary empty inline table with a synthesized bottom-edge baseline.
    empty_inline_table_strut: ?[2]i32 = null,
    blockified_grid_text: bool = false,
    clipped_initial_indent: ?i32 = null,
    clipped_control_label: bool = false,
    /// Source-owned, auto-main-size, stretch-cross-size flex column.
    /// Its members keep normal block models for inline formatting, but
    /// their outer vertical margins never collapse and the typed row gap
    /// applies only between real direct items.
    owned_auto_column_gap: ?u32 = null,
    owned_auto_column_start: bool = false,
    owned_column_text: bool = false,
    centered_independent_subgrid_child: bool = false,
    /// The scoped rectangular scrollport consumer clips detached output.
    owned_clipped_scrollport: bool = false,
    /// Preorder index of the direct normal-flow containing block.
    flow_parent: ?usize = null,
    // Transaction-internal auto cross-size from real ordinary flex-item
    // descendants; user-supplied Block values may not set it.
    flex_flow_height_64: ?u32 = null,
    grid_template: ?GridTemplate = null,
    grid_item: ?grid.Item = null,
    grid_owner: ?usize = null,
    grid_inline_self: ?GridItemAlignment = null,
    grid_end_text_paint: ?GridEndTextPaint = null,
    grid_block_self: ?GridItemAlignment = null,
    columns: ?multicol.Columns = null,
    floating: ?floats.Side = null,
    flow_root: bool = false,
    clear_float: floats.Clear = .none,
    /// Only an empty leaf or carrier whose visual/style scope is proved by intake.
    neutral_float_flow: bool = false,
    break_before: multicol.Break = .auto,
    break_after: multicol.Break = .auto,
    avoid_inner_break: bool = false,
    /// The caller has proved a carrier for solid color only. A physical
    /// continuation never reuses a UI action, border or decorated subtree.
    plain_column_slice: bool = false,
    /// An in-flow direct block spanning the containing multi-column box.
    column_spanner: bool = false,
    /// Host-proved transparent source block. It can emit its actual
    /// line fragments without needing split box decorations or hit regions.
    transparent_column_text: ?struct { widows: u16, orphans: u16 } = null,
    /// Opt-in after style intake has ruled out clipping, transforms and
    /// overlapping action/stacking contexts. Only fixed-height block parents
    /// with decorative overflowing leaves participate.
    allow_visible_child_overflow: bool = false,
    /// Certified paint-containment consumer clips simple descendant paint
    /// after normal layout. The formatting context's definite box keeps
    /// its own specified height even if the child list extends beyond it.
    clip_contained_child_overflow: bool = false,
    owned_contained_child: ?u32 = null,
    owned_contained_parent: ?u32 = null,
    grid_overflow_leaf: bool = false,
    grid_fractional_paint_leaf: bool = false,
    transparent_grid_intrinsic_span_owner: ?u32 = null,
    /// A direct Grid item owns separately represented static block flow.
    owned_grid_flow_root: bool = false,
    owned_grid_flow_leaf: bool = false,
    capped_paragraph_panel: bool = false,
    capped_paragraph_text: bool = false,
    signed_tabs: ?struct { left: u32, right: u32 } = null,
    tab_role: TabRole = .none,
    tab_gap: u32 = 0,
    tab_margin_after: i32 = 0,
    /// Detached ordered column, compacted and replayed at its real Grid area.
    owned_grid_column: bool = false,
    owned_grid_column_order: ?i32 = null,
    ordered_grid_picture: ?OrderedGridPicture = null,
    ordered_grid_summary: bool = false,
    ordered_grid_summary_paragraph: bool = false,
    owned_ordinary_inline_band: bool = false,
    owned_grid_margin_after_64: u32 = 0,
    /// Transaction-internal compact replay; never supplied by intake.
    grid_flow_contents: []const Block = &.{},
    grid_replaced_flex: ?GridReplacedFlex = null,
    owned_grid_card_role: OwnedGridCard.Role = .none,
    grid_card_text: ?CardTextAlignment = null,
    grid_direct_heading: bool = false,
    grid_direct_decimal_label: bool = false,
    grid_direct_inline_band: bool = false,
    grid_heading_margin_after_64: u32 = 0,
    grid_card_weighted_suffix: bool = false,
    grid_intrinsic_row_leaf: bool = false,
    allow_visible_text_overflow: bool = false,
    /// This static block subtree has no clearance, anonymous leading
    /// inline lines, positioned boxes or independent formatting context.
    allow_nested_leading_margin: bool = false,
    /// Intake proved an ordinary solid-color box with no action, text,
    /// transform, clip, or independent formatting context.
    allow_empty_sibling_overlap: bool = false,

    flex_row: ?FlexRow = null,
    flex_item: bool = false,
    /// Explicit DOM-certified immediate group for a nested flex root.
    admitted_flex_owner: ?usize = null,
    /// Intake proved a direct root Flex group of definite passive opaque leaves.
    /// Only its layout may use the stock distributed coordinate phase.
    stock_passive_flex_distribution: bool = false,
    /// Both computed axes are auto; success requires no actual overflow.
    fit_auto_scroll: bool = false,
    /// Computed axis selected by the owning flex container. Mixed
    /// clip/auto is not a scrollable minimum on the clipped axis.
    flex_main_scrollable: ?bool = null,
    // A measured passive anonymous text item may carry its used inline size
    // through flex reflow and paint without rounding at the line-break step.
    flex_precise_text: bool = false,
    owned_flex_word: ?OwnedFlexWord = null,
    precise_ordinary_row: bool = false,
    precise_ordinary_text: bool = false,
    /// Typed intrinsic-width flex row owned by an already measured row.
    nested_max_row: bool = false,
    parent_assigned_row: bool = false,
    parent_assigned_block: ?ParentAssignedBlockFlow = null,
    /// For fixed rows an automatic item minimum must be proven, not guessed.
    fixed_intrinsic_flex: bool = false,
    /// Measured, not authored, content width used only while replaying a
    /// detached subtree or carrying that subtree into a prior solver pass.
    measured_nested_row_inline_64: ?u32 = null,
    // Layout-internal automatic minimum of a measured owned subtree.
    measured_owned_min_64: ?u32 = null,
    /// Intake proved a passive sole-wrapper chain and direct owned flex items.
    /// This is eligibility, never an authored or supplied size.
    owned_intrinsic_row: bool = false,
    /// Intake proved a relative no-offset, zero-edge, full-available-width
    /// title with one real anonymous flex text child inside an owned row.
    owned_relative_title: bool = false,
    /// Explicit percentage widths in a static, integral-basis flex row.
    /// Preserve the fraction and genuinely distribute positive auto margins.
    fractional_track_leaf: bool = false,
    /// An independently measured ordinary auto-height flow owns this track.
    fractional_track_body: bool = false,
    /// Internal replay only: bridge the solved containing inline basis
    /// into the ordinary auto width equation; not an authored width.
    resolved_inline_basis_64: ?u32 = null,
    /// A nested flex formatting context replayed at its measured content width.
    measured_detached_flex_inline_64: ?u32 = null,
    fractional_sidebar_member: bool = false,
    marker_free_nav_item: bool = false,
    border_only_flex_rule: bool = false,
    exact_sidebar_nav_item: bool = false,
    proven_nav_row: bool = false,
    capped_nested_row: bool = false,
    /// Ordinary auto-width flex under a proved local flow ancestor chain.
    fixed_nested_row: bool = false,
    sticky_backdrop_nested_row: bool = false,
    owned_nested_replaced_column: bool = false,
    sticky_backdrop_row: bool = false,
    sticky_fill_row: bool = false,
    sticky_intrinsic_member: bool = false,
    sticky_transparent_member: bool = false,
    sticky_svg_anchor: bool = false,
    sticky_single_text_row: bool = false,
    sticky_row_action_text: bool = false,
    sticky_centered_control: ?*const CenteredControlBasis = null,
    sticky_adjacent_nav: ?*const AdjacentNavBasis = null,
    /// One proved replaced inline and the host line box it determines.
    replaced_line: ?struct { width_64: u32, height_64: u32 } = null,
    precise_inline_replaced: bool = false,
    measured_compound_row: ?CompoundRowSize = null,
    flex_sizing: ?FlexSizing = null,
    /// Real automatic edges on the vertical main axis; never cross-axis.
    flex_auto_block: ?struct { top: bool, bottom: bool } = null,
    flex_overflow: FlexOverflow = .visible,
    pub fn unicodeGlyphAt(block: Block, cursor: usize) ?UnicodeGlyph {
        for (block.inline_metric_runs) |run| {
            if (cursor < run.start) break;
            if (cursor < run.end) return run.metrics.face.unicodeAt(cursor - run.start);
        }
        return (block.font orelse return null).face.unicodeAt(cursor);
    }

    pub fn clusterAt(block: Block, cursor: usize) ?Cluster {
        return clusterInRuns(block.font orelse return null, block.text, block.inline_advances_64, block.inline_metric_runs, cursor);
    }
};

fn clusterInRuns(font: *const TextMetrics, text: []const u8, overrides: []const u32, runs: []const InlineMetricRun, cursor: usize) ?Cluster {
    // Bounded list; a single run lookup is cheaper than a per-byte font
    // assignment, and the stage-one path doesn't duplicate glyph storage.
    for (runs) |run| {
        if (cursor < run.start) break;
        if (cursor < run.end) {
            if (run.end > text.len) return null;
            return overrideCluster(run.metrics, text[run.start..run.end], run.advances_64, cursor - run.start);
        }
    }
    return overrideCluster(font, text, overrides, cursor);
}

const LineExtent = struct {
    above: i64,
    below: i64,

    fn fontExtent(font: *const TextMetrics) LineExtent {
        const line_height = font.advanceY();
        const baseline = font.baseline(0);
        return .{ .above = baseline, .below = @as(i64, line_height) - baseline };
    }

    fn height(extent: LineExtent) u32 {
        return @intCast(extent.above + extent.below);
    }
};

fn spanExtent(block: Block, span: Span, opt: Options) LineExtent {
    const font = block.font orelse return .{ .above = 0, .below = lineHeight64(block, opt) };
    var extent = LineExtent.fontExtent(font);
    if (font.trim) |trimmed| if (span.start == 0 and span.end == block.text.len) {
        const e = trimmed.extents(font.face, font.advanceY()).?;
        extent = .{ .above = e[0], .below = e[1] };
    };
    for (block.inline_metric_runs) |run| {
        if (run.start >= span.end) break;
        if (span.start >= run.end or span.start == span.end) continue;
        const local = LineExtent.fontExtent(run.metrics);
        extent.above = @max(extent.above, local.above + run.raise_64);
        extent.below = @max(extent.below, local.below - run.raise_64);
    }
    return extent;
}

fn overrideCluster(font: *const TextMetrics, text: []const u8, overrides: []const u32, cursor: usize) ?Cluster {
    const cluster = font.face.clusterAt(text, cursor) orelse return null;
    if (overrides.len != 0 and overrides.len != text.len) return null;
    if (overrides.len != 0 and overrides[cursor] != 0) {
        if (cluster.byte_len != 1) return null;
        return .{ .byte_len = 1, .advance_64 = overrides[cursor] };
    }
    return cluster;
}
pub const MarginCollapse = struct {
    before: bool = false,
    after: bool = false,
};

pub const Options = struct {
    width: u32,
    height: u32,
    scroll_y: u32 = 0,
    outer: u32 = 8,
    padding: u32 = 4,
    gap: u32 = 6,
    cell_width: u32 = 8,
    line_height: u32 = 16,
    margin_collapse: ?MarginCollapse = null,
    containing_height: ?u32 = null,
};
pub const Rect = struct {
    x: u32,
    y: u32,
    width: u32,
    height: u32,

    pub fn contains(r: Rect, x: u32, y: u32) bool {
        return x >= r.x and x - r.x < r.width and y >= r.y and y - r.y < r.height;
    }
};
pub const VerticalGeometry = struct {
    y_64: u32,
    height_64: u32,

    pub fn fromRect(rect: Rect) VerticalGeometry {
        return .{ .y_64 = rect.y * subpixels_per_px, .height_64 = rect.height * subpixels_per_px };
    }

    pub fn optional(self: VerticalGeometry) ?VerticalGeometry {
        return if (self.y_64 % subpixels_per_px != 0 or self.height_64 % subpixels_per_px != 0) self else null;
    }

    pub fn snapRect(self: VerticalGeometry, x: u32, width: u32) Rect {
        const y = snapEdge(self.y_64);
        return .{ .x = x, .y = y, .width = width, .height = snapEdge(self.y_64 + self.height_64) - y };
    }

    pub fn toRect(self: VerticalGeometry, x: u32, width: u32) Rect {
        const y = self.y_64 / subpixels_per_px;
        return .{
            .x = x,
            .y = y,
            .width = width,
            .height = if (self.height_64 == 0) 0 else ceilPx(self.y_64 + self.height_64) - y,
        };
    }
};

pub const FragmentSequence = struct {
    pitch: u32,
    capacity_64: u32,
    remaining_64: u32,
    first_consumed_64: u32,

    pub fn iterator(seq: FragmentSequence, first: Rect, precise: ?VerticalGeometry) FragmentIterator {
        const y = (precise orelse VerticalGeometry.fromRect(first)).y_64;
        return .{
            .x = first.x + seq.pitch,
            .y_64 = y - seq.first_consumed_64,
            .width = first.width,
            .pitch = seq.pitch,
            .capacity_64 = seq.capacity_64,
            .remaining_64 = seq.remaining_64,
        };
    }
};

pub const FragmentIterator = struct {
    x: u32,
    y_64: u32,
    width: u32,
    pitch: u32,
    capacity_64: u32,
    remaining_64: u32,

    /// Physical continuation rectangles, after the first fragment.
    pub fn next(self: *FragmentIterator) ?struct { rect: Rect, precise: ?VerticalGeometry } {
        if (self.remaining_64 == 0) return null;
        const height = @min(self.remaining_64, self.capacity_64);
        const vertical: VerticalGeometry = .{ .y_64 = self.y_64, .height_64 = height };
        const rect = vertical.toRect(self.x, self.width);
        self.remaining_64 -= height;
        self.x += self.pitch;
        return .{ .rect = rect, .precise = vertical.optional() };
    }
};

pub const ColumnDecoration = struct {
    width: u32,
    pitch: u32,
    occupied: usize,
    content_left: u32,
    content_top: u32,
    height_64: u32,
    set_offset_64: u32 = 0,
};

pub const ColumnBands = struct {
    const max_sets = 8;
    items: [max_sets]ColumnDecoration = undefined,
    len: u8 = 0,

    fn append(self: *ColumnBands, value: ColumnDecoration) LayoutError!void {
        if (self.len == self.items.len) return error.ColumnFragmentLimit;
        self.items[self.len] = value;
        self.len += 1;
    }
};

/// Exact horizontal border box and content width from native layout.
pub const HorizontalGeometry = struct {
    x_px64: u32,
    width_px64: u32,
    content_px64: u32,

    pub fn project(self: HorizontalGeometry, vertical: VerticalGeometry) Rect {
        const x = snapEdge(self.x_px64);
        return vertical.toRect(x, snapEdge(self.x_px64 + self.width_px64) - x);
    }
};

fn snapEdge(px64: u32) u32 {
    return (px64 + subpixels_per_px / 2) / subpixels_per_px;
}

pub const Box = struct {
    id: u32,
    rect: Rect,
    visible: ?Rect,
    first_line: usize,
    line_count: usize,
    actionable: bool,
    visible_text_overflow: bool = false,
    resolved_percent_padding: ?Insets = null,
    continuations: ?FragmentSequence = null,
    column_decoration: ?ColumnDecoration = null,
    column_bands: ?ColumnBands = null,
    precise: ?VerticalGeometry = null,
    visible_precise: ?VerticalGeometry = null,
    horizontal: ?HorizontalGeometry = null,

    pub fn containsVisible(self: Box, x: u32, y: u32) bool {
        const rect = self.visible orelse return false;
        if (!rect.contains(x, y)) return false;
        if (self.visible_precise) |precise| {
            const y_64 = @as(u64, y) * subpixels_per_px;
            return y_64 >= precise.y_64 and y_64 - precise.y_64 < precise.height_64;
        }
        return true;
    }
};
pub const LineFont = struct {
    face_id: u32,
    font_px: f64,
    baseline_64: i64,
    x_64: u32,
    advance_64: u32,
    top_64: u32 = 0,
    line_height_64: u32 = 0,
    justification_64: u32 = 0,
    justification_slots: u32 = 0,

    /// Fractional remainder carried forward from the same shared total,
    /// rather than independently rounding each word space.
    pub fn afterWordSpaces(self: LineFont, n: u32) u32 {
        if (self.justification_slots == 0) return 0;
        std.debug.assert(n <= self.justification_slots);
        return @intCast(@as(u64, self.justification_64) * n / self.justification_slots);
    }
};

pub const Line = struct {
    node_id: u32,
    byte_start: usize,
    byte_end: usize,
    rect: Rect,
    font: ?LineFont = null,
};
pub const Result = struct {
    boxes_written: usize,
    lines_written: usize,
    document_height: u32,
    collapsed_before: MarginStrut = .{},
    collapsed_after: MarginStrut = .{},
    collapses_through: bool = false,
    document_height_64: ?u32 = null,
    visible_child_overflow_end_64: ?u32 = null,
};
pub const LayoutError = error{
    UnsupportedFractionalMargin,
    UnsupportedFractionalPadding,
    UnsupportedNestedFlow,
    UnsupportedStretchScope,
    UnsupportedHeightOverflow,
    InvalidViewport,
    InvalidMetrics,
    InvalidNode,
    DuplicateNode,
    UnsupportedText,
    UnsupportedTextWrapping,
    UnsupportedFractionalWidthScope,
    UnsupportedNestedFlex,
    UnsupportedFlexDescendantFlow,
    UnsupportedIntrinsicInlineSize,
    UnsupportedAspectRatio,
    InputLimit,
    BufferCapacity,
    UnsupportedGridScope,
    UnsupportedOwnedGridCard,
    UnsupportedTextIndent,
    UnsupportedMulticolScope,
    UnsupportedFloatScope,
    UnsupportedPassiveClipInline,
} || flex_rows.Error || grid.Error || multicol.Error || floats.Error || GapRuleGeometry.Error;

pub const InlineMeasurement = struct {
    generation: u64,
    owner_id: u32,
    flow_index: usize,
    /// CSS pixels quantized to layout's 1/64 unit, not an AABB.
    content_px64: u32,
    border_box_px64: u32,

    pub fn confirms(expected: InlineMeasurement, actual: InlineMeasurement) bool {
        return expected.generation != 0 and expected.generation == actual.generation and
            expected.owner_id != 0 and expected.owner_id == actual.owner_id and expected.flow_index == actual.flow_index and
            expected.content_px64 == actual.content_px64 and expected.border_box_px64 == actual.border_box_px64;
    }
};

fn inlineMeasurement(generation: u64, owner: u32, flow_index: usize, model: BoxModel) InlineMeasurement {
    return .{
        .generation = generation,
        .owner_id = owner,
        .flow_index = flow_index,
        .content_px64 = model.exactWidth(),
        .border_box_px64 = model.exactWidth() + model.content_inset.horizontal() * subpixels_per_px,
    };
}

/// Owner proof for a single normal-flow principal box. Intake must bind
/// these facts to the same immutable DOM/style revision as the final frame.
/// Actual layout basis is not a substitute for a matching query ancestor.
pub const IndependentInlineScope = struct {
    generation: u64,
    flow_index: usize,
    containing: union(enum) {
        /// Used only to constrain placement of an independent ROOT box,
        /// never as a query measurement or as provenance for nested boxes.
        initial_containing_block_px: u32,
        /// Actual completed parent geometry from this same revision.
        solved_parent: InlineMeasurement,
    },
    ordinary_unfragmented_no_scrollbar: bool,
};

/// Prechild witness using the exact used-width model of the final native
/// flow. Child styles, enclosing viewport, intrinsic content, and unnamed
/// query fallback cannot become substitutes for that model. An absent
/// witness means deferred, while layout errors stay errors.
pub fn measureIndependentInline(block: Block, scope: IndependentInlineScope) LayoutError!?InlineMeasurement {
    if (scope.generation == 0 or scope.flow_index >= max_blocks or block.id == 0 or !scope.ordinary_unfragmented_no_scrollbar or
        block.kind != .text or (block.content_width == null and block.fractional_width == null) or block.relative_width != null or block.intrinsic_width != null or
        block.padding == null or block.percent_padding.any() or block.percent_margin.left != 0 or block.percent_margin.right != 0 or
        (block.min_width != null and block.min_width.? != .px) or (block.max_width != null and block.max_width.? != .px) or
        block.aspect_ratio != null or block.relative_height != null or block.stretch.any() or
        block.floating != null or block.clear_float != .none or block.columns != null or
        block.flex_item or block.flex_row != null or block.flex_sizing != null or block.flex_overflow != .visible or
        block.grid_item != null or block.grid_template != null)
        return null;
    const containing = switch (scope.containing) {
        .initial_containing_block_px => |width| if (block.flow_parent == null) width else return null,
        .solved_parent => |parent| parent: {
            if (block.flow_parent == null or parent.flow_index != block.flow_parent.? or parent.flow_index >= scope.flow_index or
                parent.generation != scope.generation or parent.owner_id == 0 or parent.owner_id == block.id or
                parent.content_px64 % subpixels_per_px != 0)
                return null;
            break :parent parent.content_px64 / subpixels_per_px;
        },
    };
    if (containing == 0 or containing > max_viewport_axis) return null;
    // Normalize to the actual containing content box. Legacy host padding
    // may not leak into this standards-only calculation. Block-axis used
    // shape is intentionally left to final layout and never exposed here.
    const options: Options = .{
        .width = containing,
        .height = 1,
        .outer = 0,
        .padding = 0,
        .gap = 0,
        .margin_collapse = .{},
    };
    const model = if (block.fractional_width != null)
        try modelForFractional(options, block, null)
    else
        try modelFor(options, block);
    return inlineMeasurement(scope.generation, block.id, scope.flow_index, model);
}

/// Boxes and lines use document coordinates; only Box.visible uses viewport coordinates.
/// Both caller-owned output arrays remain unchanged on every rejected layout.
pub fn layout(blocks: []const Block, opt: Options, boxes: []Box, lines: []Line) LayoutError!Result {
    return layoutMeasured(blocks, opt, boxes, lines, 0, null);
}

/// Opt-in transaction-local witnesses from the final prepared native boxes.
/// They never modify normal layout output and are written only on success.
pub fn layoutWithInlineMeasurements(blocks: []const Block, opt: Options, boxes: []Box, lines: []Line, generation: u64, measurements: []InlineMeasurement) LayoutError!Result {
    if (generation == 0) return error.InvalidNode;
    if (measurements.len < blocks.len) return error.BufferCapacity;
    return layoutMeasured(blocks, opt, boxes, lines, generation, measurements);
}

fn layoutMeasured(blocks: []const Block, opt: Options, boxes: []Box, lines: []Line, generation: u64, measurements: ?[]InlineMeasurement) LayoutError!Result {
    var prepared: [max_blocks]Prepared = undefined;
    return layoutMeasuredOnScratch(blocks, opt, boxes, lines, generation, measurements, &prepared, null) catch |err| switch (err) {
        error.OutOfMemory => unreachable, // Null keeps the original fixed caller-owned scratch.
        else => |layout_error| return layout_error,
    };
}

/// Registered styled callers with a transaction allocator need one record
/// per actual input, not the largest possible fixed stack reservation.
/// Layout admission and every local formatting-context cap remain unchanged.
pub fn layoutWithAllocatedScratch(a: std.mem.Allocator, blocks: []const Block, opt: Options, boxes: []Box, lines: []Line) (std.mem.Allocator.Error || LayoutError)!Result {
    return layoutAllocated(a, blocks, opt, boxes, lines, 0, null);
}

/// Preserve the normal caller-owned scratch path while recording the
/// optional transaction-local exact used width tape.
pub fn layoutWithAllocatedInlineMeasurements(a: std.mem.Allocator, blocks: []const Block, opt: Options, boxes: []Box, lines: []Line, generation: u64, measurements: []InlineMeasurement) (std.mem.Allocator.Error || LayoutError)!Result {
    if (generation == 0) return error.InvalidNode;
    if (measurements.len < blocks.len) return error.BufferCapacity;
    return layoutAllocated(a, blocks, opt, boxes, lines, generation, measurements);
}

fn layoutAllocated(a: std.mem.Allocator, blocks: []const Block, opt: Options, boxes: []Box, lines: []Line, generation: u64, measurements: ?[]InlineMeasurement) (std.mem.Allocator.Error || LayoutError)!Result {
    // Keep error precedence of the compatibility path, including an
    // unsupported owned-grid scope before its large-input refusal.
    if (blocks.len > max_blocks) return layoutMeasured(blocks, opt, boxes, lines, generation, measurements);
    const bytes = std.math.mul(usize, blocks.len, @sizeOf(Prepared)) catch return error.InputLimit;
    if (bytes > max_blocks * @sizeOf(Prepared)) return error.InputLimit;
    const prepared = try a.alloc(Prepared, blocks.len);
    defer a.free(prepared);
    return layoutMeasuredOnScratch(blocks, opt, boxes, lines, generation, measurements, prepared, a);
}

/// A proof from immutable ordinary intake, for normal flow geometry only.
/// It cannot authorize clipping, resources, interaction, or positioned paint.
pub const PassiveClipInlineOwner = struct {
    host_slot: usize,
    leaf_slot: usize,
    host_source: u32,
    leaf_source: u32,

    fn check(self: PassiveClipInlineOwner, blocks: []const Block, opt: Options) LayoutError!void {
        if (blocks.len < 2 or blocks.len > 3 or self.leaf_slot != blocks.len - 1 or
            self.host_slot != self.leaf_slot - 1 or self.host_source == 0 or self.leaf_source <= self.host_source or
            opt.outer != 0 or opt.padding != 0 or opt.gap != 0 or opt.scroll_y != 0 or opt.margin_collapse == null)
            return error.UnsupportedPassiveClipInline;
        const host = blocks[self.host_slot];
        const leaf = blocks[self.leaf_slot];
        const authored_host = host.content_width orelse return error.UnsupportedPassiveClipInline;
        const authored_leaf = leaf.content_width orelse return error.UnsupportedPassiveClipInline;
        if (host.id != self.host_source or leaf.id != self.leaf_source or !host.allow_visible_child_overflow or
            authored_host == 0 or authored_leaf == 0 or authored_leaf > opt.width or
            (host.content_height orelse 0) == 0 or (leaf.content_height orelse 0) == 0 or
            host.content_height.? > opt.height or leaf.content_height.? > opt.height)
            return error.UnsupportedPassiveClipInline;
        for (blocks, 0..) |row, slot| {
            const expected_parent: ?usize = if (slot == 0) null else slot - 1;
            if (row.flow_parent != expected_parent or row.kind != .text or row.text.len != 0 or row.font != null or
                row.disabled or row.flow_root or row.floating != null or row.clear_float != .none or row.rtl_containing or
                row.flex_item or row.flex_row != null or row.grid_item != null or row.grid_template != null or
                row.owned_grid_flow_root or row.owned_grid_flow_leaf or row.grid_flow_contents.len != 0 or
                row.columns != null or row.column_spanner or row.flex_overflow != .visible or
                row.owned_clipped_scrollport or row.clip_contained_child_overflow or row.initial_size_containment != null or
                row.fractional_width != null or row.relative_width != null or row.relative_height != null or
                row.intrinsic_width != null or row.min_width != null or row.max_width != null or row.min_height != null or row.max_height != null or
                row.aspect_ratio != null or row.stretch.any() or row.ordinary_inline_math != null or
                row.replaced_line != null or row.replaced_block_height_64 != null or row.replaced_column_height_64 != null or
                row.terminal_block_height_64 != null or row.measured_compound_row != null or row.owned_initial_block_extent != null or
                !std.meta.eql(row.margin, Margins{}) or !std.meta.eql(row.percent_margin, Margins{}) or
                !std.meta.eql(row.auto_margin, AutoMargins{}) or row.percent_padding.any() or
                !std.meta.eql(row.padding orelse Insets{}, Insets{}) or
                row.border_width != 0 or !std.meta.eql(row.border_edges orelse Insets{}, Insets{}))
                return error.UnsupportedPassiveClipInline;
        }
        if (blocks.len == 3 and (blocks[0].content_width != null or blocks[0].content_height != null))
            return error.UnsupportedPassiveClipInline;
    }
};

/// Preserve ordinary measurement for all earlier clip inputs that do not
/// need this specific widening, or do not meet the new constraint.
pub fn needsPassiveClipInline(blocks: []const Block, opt: Options, owner: PassiveClipInlineOwner) bool {
    owner.check(blocks, opt) catch return false;
    return blocks[owner.leaf_slot].content_width.? > blocks[owner.host_slot].content_width.?;
}

/// The normal compatibility measurement and emit path, restricted to the
/// original two blocks (plus their optional ordinary auto-sized wrapper).
/// Intake remains responsible for final document-space aperture and paint.
pub fn layoutPassiveClipInline(blocks: []const Block, opt: Options, boxes: []Box, lines: []Line, owner: PassiveClipInlineOwner) LayoutError!Result {
    try owner.check(blocks, opt);
    var prepared: [3]Prepared = undefined;
    const used = prepared[0..blocks.len];
    const preflight = try measureIntoPhases(blocks, opt, used, false, null, &.{}, .{ .compatibility = owner });
    if (preflight.boxes_written != blocks.len or preflight.lines_written != 0)
        return error.UnsupportedPassiveClipInline;
    return emitPreparedLayout(blocks, opt, boxes, lines, 0, null, used, preflight);
}

/// Separate document layout prerequisite for proven flat ordinary owners.
/// A larger graph/geometry lease cannot extend normal intake or Frame paint
/// authority. Grid/flex/positioned/local clipped routes enter no new scope.
pub const FlatDocumentBudget = struct {
    owners: usize,
    prepared_bytes: usize,
    work: usize,
};

pub fn layoutFlatDocument(a: std.mem.Allocator, blocks: []const Block, opt: Options, boxes: []Box, lines: []Line, budget: FlatDocumentBudget) (std.mem.Allocator.Error || LayoutError || error{UnsupportedDocumentOwner})!Result {
    const count = blocks.len;
    const prepared_bytes = std.math.mul(usize, count, @sizeOf(Prepared)) catch return error.InputLimit;
    const identity_pairs = (std.math.mul(usize, count, count -| 1) catch return error.InputLimit) / 2;
    const scan_bytes = std.math.mul(usize, count, @sizeOf(Block)) catch return error.InputLimit;
    var work = std.math.add(usize, scan_bytes, identity_pairs) catch return error.InputLimit;
    if (count > budget.owners or prepared_bytes > budget.prepared_bytes or work > budget.work)
        return error.InputLimit;
    for (blocks) |*block| {
        work = std.math.add(usize, work, block.text.len) catch return error.InputLimit;
        if (work > budget.work) return error.InputLimit;
    }
    // Compare a descriptor to its neutral defaults after removing only
    // the audited data fields. A newly added special owner field is refused
    // here until explicitly reviewed. Never copy this projected descriptor
    // back into the input or use it to calculate used geometry.
    const plain: Block = .{ .id = 0, .text = "" };
    for (blocks) |*block| {
        var neutral = block.*;
        inline for (.{
            "id",             "text",        "kind",          "disabled",           "content_width", "relative_width",
            "content_height", "padding",     "border_width",  "border_edges",       "margin",        "box_sizing",
            "font",           "white_space", "overflow_wrap", "ordinary_fit_child",
        }) |field| @field(neutral, field) = @field(plain, field);
        if (!std.meta.eql(neutral, plain)) return error.UnsupportedDocumentOwner;
    }
    const prepared = try a.alloc(Prepared, count);
    defer a.free(prepared);
    // With no nested/column/grid/float/clear owners, those solver phases
    // have no observations. Ordinary text and the full margin/flow cursor
    // remain the existing engine's work, including owners above the aperture.
    const result = try measureIntoPhases(blocks, opt, prepared, false, null, &.{}, .flat_document);
    return emitPreparedLayout(blocks, opt, boxes, lines, 0, null, prepared, result);
}

const counted_outer_flow = @import("counted_outer_flow.zig");
pub const CountedOuterGrid = counted_outer_flow.Scope;
pub const CountedOuterBudget = counted_outer_flow.Budget;
pub const CountedOuterCost = counted_outer_flow.Cost;

fn measuredScopedGridHeight(s: CountedOuterGrid, block: Block, model: BoxModel, parent: Block, parent_model: BoxModel) LayoutError!u32 {
    if (s.generation == 0 or block.id != s.source or parent.id != s.parent or
        model.exactWidth() == 0 or parent_model.exactWidth() == 0 or
        model.content_inset.horizontal() != 0 or model.content_inset.vertical() != 0 or
        block.content_height != null or block.relative_height != null or block.min_height != null or block.max_height != null or
        block.owned_initial_block_extent != null or block.terminal_block_height_64 != null or block.replaced_block_height_64 != null or
        block.floating != null or block.clear_float != .none or block.columns != null or block.aspect_ratio != null or
        block.flow_root or block.kind != .text or block.text.len != 0 or block.font != null or
        block.flex_item or block.flex_row != null or block.grid_item != null or block.gap_rule_stage != null)
        return error.UnsupportedGridScope;
    const h = s.reflow(s.ctx, .{
        .generation = s.generation,
        .parent = parent.id,
        .source = block.id,
        .parent_inline_64 = parent_model.exactWidth(),
        .content_inline_64 = model.exactWidth(),
    }) orelse return error.UnsupportedGridScope;
    if (h == 0 or h > max_document_height * subpixels_per_px) return error.UnsupportedGridScope;
    return h;
}

/// Compatibility callers never invoke this cost or new allocator. Charge
/// the complete overlapping heap lifetime before requesting any memory.
/// Local Flex/Grid track/item caps are separate and are never increased.
pub fn countedOuterCost(blocks: []const Block) LayoutError!CountedOuterCost {
    var text_bytes: usize = 0;
    for (blocks) |p| text_bytes = std.math.add(usize, text_bytes, p.text.len) catch return error.InputLimit;
    return countedOuterRosterCost(blocks.len, text_bytes);
}

pub fn countedOuterRosterCost(n: usize, text_bytes: usize) LayoutError!CountedOuterCost {
    const stride = 3 * @sizeOf(?usize) + @sizeOf(Block) + 2 * @sizeOf(Prepared) +
        2 * @sizeOf(u32) + 3 * @sizeOf(bool) + 2 * @sizeOf(usize) + @sizeOf(grid.Placed);
    return counted_outer_flow.cost(n, stride, @sizeOf(Block), text_bytes);
}

pub const CountedOuterLayout = struct {
    allocator: std.mem.Allocator,
    blocks: []const Block,
    options: Options,
    native: []Prepared,
    result: Result,
    root_slot: usize,
    root: CountedOuterGrid,
    used: bool = false,

    pub fn counts(self: *const CountedOuterLayout) Result {
        return self.result;
    }

    pub const UsedRoot = struct {
        offer: CountedOuterGrid.Offer,
        x_64: u32,
        y_64: u32,
        height_64: u32,
    };

    pub fn measuredRoot(self: *const CountedOuterLayout) LayoutError!UsedRoot {
        const p = &self.native[self.root_slot];
        const block = self.blocks[self.root_slot];
        const parent = block.flow_parent orelse return error.UnsupportedGridScope;
        const holder = &self.native[parent];
        // Re-run at finalized actual physical width and parent, after all
        // outer Flex widths / parent-content models have settled.
        const exact = try measuredScopedGridHeight(self.root, block, p.model, self.blocks[parent], holder.model);
        if (p.height_64 != exact) return error.UnsupportedGridScope;
        const x = std.math.mul(u32, p.x, subpixels_per_px) catch return error.InputLimit;
        return .{
            .offer = .{
                .generation = self.root.generation,
                .parent = self.root.parent,
                .source = self.root.source,
                .parent_inline_64 = holder.model.exactWidth(),
                .content_inline_64 = p.model.exactWidth(),
            },
            .x_64 = std.math.add(u32, x, p.inline_offset_px64) catch return error.InputLimit,
            .y_64 = p.y_64,
            .height_64 = p.height_64,
        };
    }

    pub fn emit(self: *CountedOuterLayout, boxes: []Box, lines: []Line) LayoutError!Result {
        if (self.used or boxes.len != self.result.boxes_written or lines.len != self.result.lines_written)
            return error.BufferCapacity;
        _ = try self.measuredRoot();
        const used = try emitPreparedLayout(self.blocks, self.options, boxes, lines, 0, null, self.native, self.result);
        self.used = true;
        return used;
    }

    pub fn deinit(self: *CountedOuterLayout) void {
        self.allocator.free(self.native);
        self.* = undefined;
    }
};

/// There is no fallback from a refused source/offer to an empty Grid. The
/// caller owns parser-qualified source membership and must provide its
/// original outer sequence, with complete original-slot mapping retained.
pub noinline fn prepareCountedOuter(a: std.mem.Allocator, blocks: []const Block, opt: Options, scope: CountedOuterGrid, budget: CountedOuterBudget) (std.mem.Allocator.Error || LayoutError)!CountedOuterLayout {
    if (blocks.len > budget.owners or blocks.len == 0 or opt.margin_collapse == null or opt.scroll_y != 0)
        return error.InputLimit;
    const cost = try countedOuterCost(blocks);
    if (cost.bytes > budget.bytes or cost.work > budget.work) return error.InputLimit;
    var found: ?usize = null;
    for (blocks, 0..) |p, i| {
        for ([_]?usize{ p.flow_parent, p.admitted_flex_owner, p.grid_owner }) |owner| {
            if (owner != null and owner.? >= i) return error.InvalidNode;
        }
        // These contexts are not just ordinary Grid or Flex scratch.
        // Owner-scoped subgrid, persistent Grid-flow replay, multicol,
        // and borrowed rule stages have their own unmounted producers.
        if (p.columns != null or p.gap_rule_stage != null or p.owned_grid_flow_root or p.owned_grid_flow_leaf or
            p.grid_flow_contents.len != 0 or (if (p.grid_template) |template| template.subgrid_columns else false))
            return error.UnsupportedGridScope;
        if (p.id != scope.source) continue;
        if (found != null or p.flow_parent == null or p.grid_template == null or blocks[p.flow_parent.?].id != scope.parent)
            return error.UnsupportedGridScope;
        found = i;
    }
    const slot = found orelse return error.UnsupportedGridScope;
    for (blocks[slot + 1 ..], slot + 1..) |p, i| {
        if (p.flow_parent == slot or p.admitted_flex_owner == slot or p.grid_owner == slot or (i == slot + 1 and p.flex_item))
            return error.UnsupportedGridScope;
    }
    const n = blocks.len;
    const retained = try a.alloc(Prepared, n);
    errdefer a.free(retained);
    const projected = try a.alloc(Block, n);
    defer a.free(projected);
    const measured = try a.alloc(Prepared, n);
    defer a.free(measured);
    const maps = try a.alloc(?usize, try countProduct(n, 3));
    defer a.free(maps);
    const widths = try a.alloc(u32, try countProduct(n, 2));
    defer a.free(widths);
    const bits = try a.alloc(bool, try countProduct(n, 3));
    defer a.free(bits);
    const floats_mem = try a.alloc(usize, try countProduct(n, 2));
    defer a.free(floats_mem);
    const areas = try a.alloc(grid.Placed, n);
    defer a.free(areas);
    const phase: CountedPhases = .{
        .areas = areas,
        .parent_bits = bits[n..][0..n],
        .ratio_bits = bits[2 * n ..],
        .child_count = floats_mem[0..n],
        .only_child = floats_mem[n..],
        .scope = scope,
    };
    const result = try prepareOrdinaryFlexSubtreesOnScratch(blocks, opt, retained, false, .{
        .outer_slot = maps[0..n],
        .owners = maps[n..][0..n],
        .local_index = maps[2 * n ..],
        .outer = projected,
        .scratch = measured,
        .widths = widths[0..n],
        .heights = widths[n..],
        .bits = bits[0..n],
        .counted = phase,
    });
    if (result.boxes_written != n) return error.UnsupportedGridScope;
    const layout_result: CountedOuterLayout = .{
        .allocator = a,
        .blocks = blocks,
        .options = opt,
        .native = retained,
        .result = result,
        .root_slot = slot,
        .root = scope,
    };
    _ = try layout_result.measuredRoot();
    return layout_result;
}

fn countProduct(n: usize, factor: usize) LayoutError!usize {
    return std.math.mul(usize, n, factor) catch error.InputLimit;
}

noinline fn layoutMeasuredOnScratch(blocks: []const Block, opt: Options, boxes: []Box, lines: []Line, generation: u64, measurements: ?[]InlineMeasurement, prepared: []Prepared, scratch: ?std.mem.Allocator) (std.mem.Allocator.Error || LayoutError)!Result {
    var owned_grid_flow = false;
    for (blocks) |block| {
        if (block.grid_flow_contents.len != 0 or
            (if (block.owned_grid_nested_content) |owner| owner.role == .nested_in_grid and !block.owned_grid_flow_leaf else false) or
            (block.owned_grid_column and !block.owned_grid_flow_root) or
            (block.owned_grid_column_order != null and !block.owned_grid_flow_leaf) or
            ((block.ordered_grid_picture != null or block.ordered_grid_summary) and
                block.owned_grid_column_order == null)) return error.UnsupportedGridScope;
        owned_grid_flow = owned_grid_flow or block.owned_grid_flow_root or block.owned_grid_flow_leaf;
    }
    const preflight = if (owned_grid_flow) grid_result: {
        if (scratch) |a| break :grid_result try prepareOwnedGridFlowCounted(a, blocks, opt, prepared);
        break :grid_result try prepareOwnedGridFlowStack(blocks, opt, prepared, measurements != null);
    } else try prepareOrdinaryFlexSubtrees(blocks, opt, prepared, measurements != null);
    return emitPreparedLayout(blocks, opt, boxes, lines, generation, measurements, prepared, preflight);
}

noinline fn emitPreparedLayout(blocks: []const Block, opt: Options, boxes: []Box, lines: []Line, generation: u64, measurements: ?[]InlineMeasurement, prepared: []const Prepared, preflight: Result) LayoutError!Result {
    if (boxes.len < preflight.boxes_written or lines.len < preflight.lines_written) return error.BufferCapacity;
    var next_line: usize = 0;
    for (blocks, 0..) |block, index| {
        const placed = prepared[index];
        const model = placed.model;
        if (measurements) |typed| typed[index] = inlineMeasurement(generation, block.id, index, model);
        const box_x = placed.x;
        const box_height_64 = placed.height_64;
        const y_64 = placed.y_64;
        const first = next_line;
        const text_model = placed.lineModel();
        var spans = spansFor(block, text_model, opt);
        var accumulated_y_64: u32 = 0;
        while (block.clipped_initial_indent == null) {
            const span = (spans.next() catch unreachable) orelse break;
            const extent = spanExtent(block, span, opt);
            const line_height_64 = extent.height();
            const offset = @as(u32, @intCast(next_line - first));
            const fragment = if (placed.column_lines) |column_lines| column_lines.placement(offset) else multicol.Placement{ .column = 0, .y_64 = accumulated_y_64 };
            const column_x = if (placed.columns) |columns| columns.x(fragment.column) catch unreachable else 0;
            const line_y_64 = y_64 + model.content_inset.top * subpixels_per_px + placed.grid_content_offset_64 + fragment.y_64;
            const origin_x = box_x + model.content_inset.left + column_x;
            const line_width = if (usesExactTextInline(block)) text_model.exactWidth() else text_model.content_width * subpixels_per_px;
            const free_64 = if (block.font != null) line_width - span.advance_64 else 0;
            const chosen_align: Align = if (block.font) |font| alignment: {
                const last = span.end == block.text.len or
                    (block.text[span.end] == '\n' and (block.forced_break or block.white_space.segmentBreaks()));
                break :alignment if (last)
                    font.alignment_last orelse (if (font.alignment == .justify) .left else font.alignment)
                else
                    font.alignment;
            } else .left;
            const slots: u32 = if (chosen_align == .justify) @intCast(std.mem.count(u8, block.text[span.start..span.end], " ")) else 0;
            const distributed = if (slots != 0) free_64 else 0;
            const line_x_64 = origin_x * subpixels_per_px + @as(u32, if (usesExactTextInline(block)) placed.inline_offset_px64 else 0) + switch (chosen_align) {
                .left, .justify => @as(u32, 0),
                .center => free_64 / 2,
                .right => free_64,
            };
            const vertical: VerticalGeometry = .{ .y_64 = line_y_64, .height_64 = line_height_64 };
            lines[next_line] = .{
                .node_id = block.id,
                .byte_start = span.start,
                .byte_end = span.end,
                .rect = vertical.toRect(line_x_64 / subpixels_per_px, if (block.font != null)
                    ceilPx(line_x_64 % subpixels_per_px + span.advance_64 + distributed)
                else
                    @as(u32, @intCast(span.end - span.start)) * opt.cell_width),
                .font = if (block.font) |font| .{
                    .face_id = font.face.face_id,
                    .font_px = font.font_px,
                    .baseline_64 = @as(i64, line_y_64) + extent.above,
                    .x_64 = line_x_64,
                    .advance_64 = span.advance_64 + distributed,
                    .justification_64 = distributed,
                    .justification_slots = slots,
                    .top_64 = line_y_64,
                    .line_height_64 = line_height_64,
                } else null,
            };
            next_line += 1;
            accumulated_y_64 += line_height_64;
        }
        const vertical: VerticalGeometry = .{ .y_64 = y_64, .height_64 = box_height_64 };
        const horizontal: ?HorizontalGeometry = if (model.inline_px64 != null or placed.inline_offset_px64 != 0) .{
            .x_px64 = box_x * subpixels_per_px + placed.inline_offset_px64,
            .width_px64 = model.exactWidth() + model.content_inset.horizontal() * subpixels_per_px,
            .content_px64 = model.exactWidth(),
        } else null;
        const rect = if (horizontal) |h| h.project(vertical) else vertical.toRect(box_x, model.content_width + model.content_inset.horizontal());
        const visible = clipVertical(rect, vertical.optional(), opt.height, opt.scroll_y);
        boxes[index] = .{
            .id = block.id,
            .rect = rect,
            .visible = if (visible) |clipped| clipped.rect else null,
            .first_line = first,
            .line_count = next_line - first,
            .actionable = block.kind != .text and !block.disabled and visible != null and placed.continuations == null,
            .visible_text_overflow = placed.text_overflow_edge_64 != null,
            .resolved_percent_padding = placed.resolved_percent_padding,
            .continuations = placed.continuations,
            .column_decoration = placed.column_decoration,
            .column_bands = placed.column_bands,
            .precise = vertical.optional(),
            .horizontal = horizontal,
            .visible_precise = if (visible) |clipped| clipped.precise else null,
        };
    }
    std.debug.assert(next_line == preflight.lines_written);
    return preflight;
}

const subgrid_default_row = [_]grid.Track{.auto};

fn subgridEmptyMeasure(ctx: *const anyopaque, _: u32) ?u32 {
    const block: *const Block = @ptrCast(@alignCast(ctx));
    const height = block.content_height orelse return 0;
    return std.math.mul(u32, height, subpixels_per_px) catch null;
}

const SubgridFlowProbe = struct {
    block: *const Block,
    opt: Options,
    scratch: []Prepared,

    fn measure(ctx: *const anyopaque, area_64: u32) ?u32 {
        const self: *const SubgridFlowProbe = @ptrCast(@alignCast(ctx));
        const pad = self.block.padding orelse Insets{};
        const edge = pad.horizontal() * subpixels_per_px;
        if (area_64 <= edge) return null;
        const measured = ownedGridFlowLayout(self.block.grid_flow_contents, area_64 - edge, self.opt, self.scratch) catch return null;
        if (measured.visible_child_overflow_end_64 != null) return null;
        const height = measured.document_height_64 orelse measured.document_height * subpixels_per_px;
        return std.math.add(u32, height, pad.vertical() * subpixels_per_px) catch null;
    }
};

fn prepareColumnSubgridScene(blocks: []const Block, opt: Options, prepared: []Prepared) LayoutError!Result {
    // Until general nested flow is wired into this scheduler, this is one
    // lexical body-root grid forest. Every descendant is an actual grid item.
    if (blocks.len == 0 or blocks.len > 64 or opt.width == 0 or opt.width > max_viewport_axis or
        opt.height == 0 or opt.height > max_viewport_axis or opt.outer != 0 or opt.padding != 0 or
        opt.gap != 0 or opt.scroll_y > max_document_height)
        return error.UnsupportedGridScope;
    const authored_root = blocks[0].grid_template orelse return error.UnsupportedGridScope;
    if (authored_root.subgrid_columns or blocks[0].grid_owner != null or blocks[0].flex_item)
        return error.UnsupportedGridScope;
    const root_geom = try modelFor(opt, blocks[0]);
    const root_width = root_geom.content_width;
    if (root_width == 0 or root_width > opt.width or root_geom.content_inset.horizontal() != 0 or
        root_geom.height_bounds.max != null)
        return error.UnsupportedGridScope;
    var nodes: [64]subgrid_scene.Node = undefined;
    var flow_probes: [64]SubgridFlowProbe = undefined;
    for (blocks, 0..) |*block, i| {
        const centered = block.centered_independent_subgrid_child;
        const block_flow = block.grid_flow_contents.len != 0;
        if (block_flow and (i == 0 or block.grid_template != null or block.owned_grid_column or block.content_height != null or
            (if (block.grid_owner) |owner| owner >= i or !blocks[owner].centered_independent_subgrid_child else true) or
            (block.padding != null and !block.padding.?.bounded())))
            return error.UnsupportedGridScope;
        if (centered and (i == 0 or block.relative_width != 100 or block.box_sizing != .border_box or
            !block.auto_margin.left or !block.auto_margin.right or block.grid_template == null or block.grid_template.?.subgrid_columns or
            (block.min_width != null and (block.min_width.? != .px or block.min_width.?.px > max_viewport_axis)) or
            (block.max_width != null and (block.max_width.? != .px or block.max_width.?.px > max_viewport_axis)) or
            (block.padding != null and !block.padding.?.bounded())))
            return error.UnsupportedGridScope;
        if (block.kind != .text or block.text.len != 0 or block.font != null or
            block.flow_parent != null or block.floating != null or block.clear_float != .none or
            block.flex_row != null or block.columns != null or block.flow_root or (!centered and block.relative_width != null) or
            block.relative_height != null or block.max_height != null or
            (i != 0 and block.min_height != null) or (!centered and (block.min_width != null or block.max_width != null)) or
            block.fractional_width != null or block.intrinsic_width != null or block.aspect_ratio != null or block.stretch.any() or
            (i != 0 and !centered and !block_flow and block.padding != null and (block.padding.?.horizontal() != 0 or block.padding.?.vertical() != 0)) or
            block.percent_padding.any() or block.border_width != 0 or block.border_edges != null or
            block.margin.left != 0 or block.margin.right != 0 or block.margin.top != 0 or block.margin.bottom != 0 or
            (!centered and (block.auto_margin.left or block.auto_margin.right)) or block.percent_margin.left != 0 or
            block.percent_margin.right != 0 or (i != 0 and block.content_width != null) or block.rtl_containing or
            block.inline_grid_line != null or block.fit_auto_scroll or block.flex_overflow != .visible or
            block.grid_inline_self != null or block.grid_block_self != null)
            return error.UnsupportedGridScope;
        if (block.id == 0 or block.disabled or
            (block.content_height orelse 0) > max_document_height) return error.InvalidNode;
        for (blocks[0..i]) |old| if (old.id == block.id) return error.DuplicateNode;
        var placement: grid.Item = .{};
        if (i != 0) {
            const owner = block.grid_owner orelse return error.UnsupportedGridScope;
            if (owner >= i or !block.flex_item) return error.UnsupportedGridScope;
            const template = blocks[owner].grid_template orelse return error.UnsupportedGridScope;
            const input = block.grid_item orelse return error.UnsupportedGridScope;
            if (input.authored) |lines| {
                // Positive lines and forward spans are all this first path
                // can resolve before obtaining the inherited line count.
                const axes = [_]grid.Line{ lines.row_start, lines.row_end, lines.column_start, lines.column_end };
                for (axes) |line| if (line == .from_end) return error.UnsupportedGridScope;
                const rows = resolveGridAxis(lines.row_start, lines.row_end, template.rows.len);
                const cols = resolveGridAxis(lines.column_start, lines.column_end, template.columns.len);
                if ((rows.start orelse 0) < 0 or (cols.start orelse 0) < 0) return error.UnsupportedGridScope;
                placement = .{
                    .row_start = if (rows.start) |n| @intCast(n) else null,
                    .column_start = if (cols.start) |n| @intCast(n) else null,
                    .row_span = rows.span,
                    .column_span = cols.span,
                };
            } else placement = input;
        }
        const pad = block.padding orelse Insets{};
        const center: ?subgrid_scene.CenteredInline = if (centered) .{
            .minimum = if (block.min_width) |min| min.px * subpixels_per_px else 0,
            .maximum = if (block.max_width) |max| max.px * subpixels_per_px else null,
            .start_padding = pad.left * subpixels_per_px,
            .end_padding = pad.right * subpixels_per_px,
        } else null;
        nodes[i] = .{
            .parent = block.grid_owner,
            .placement = placement,
            .centered_inline = center,
            .content = if (block.grid_template) |template| upper: {
                if (block.content_height != null or template.column_repeat != null or template.row_repeat != null or
                    template.column_gap > max_viewport_axis or template.row_gap > max_viewport_axis or
                    (template.subgrid_column_gap orelse 0) > max_viewport_axis or template.auto_columns.len != 0 or template.auto_rows.len != 0 or template.mode != .row_sparse or
                    template.align_columns != .start or template.align_rows != .start or
                    (template.justify_items_inline != .stretch or template.align_items_at_center))
                    return error.UnsupportedGridScope;
                break :upper .{ .container = .{
                    .columns = if (template.subgrid_columns) .subgrid else .{ .independent = template.columns },
                    .rows = if (template.rows.len != 0) template.rows else &subgrid_default_row,
                    .column_gap = if (template.subgrid_columns) (if (template.subgrid_column_gap) |gap| gap * subpixels_per_px else null) else template.column_gap * subpixels_per_px,
                    .row_gap = template.row_gap * subpixels_per_px,
                    .min_content_block = if (i == 0) root_geom.height_bounds.min * subpixels_per_px else 0,
                    .block_start_padding = if (i == 0) root_geom.content_inset.top * subpixels_per_px else if (centered) pad.top * subpixels_per_px else 0,
                    .block_end_padding = if (i == 0) root_geom.content_inset.bottom * subpixels_per_px else if (centered) pad.bottom * subpixels_per_px else 0,
                } };
            } else if (block_flow) leaf: {
                // The scene keeps all rectangle outputs private until every row
                // passes. Reuse the caller's idle preparation buffer for this
                // first, non-publishing ordinary flow measurement.
                flow_probes[i] = .{ .block = block, .opt = opt, .scratch = prepared };
                break :leaf .{ .leaf = .{ .ctx = &flow_probes[i], .measure = SubgridFlowProbe.measure } };
            } else .{ .leaf = .{ .ctx = block, .measure = subgridEmptyMeasure } },
        };
    }
    var rects: [64]grid.Rect = undefined;
    const measured = subgrid_scene.format(nodes[0..blocks.len], root_width * subpixels_per_px, rects[0..blocks.len]) catch return error.UnsupportedGridScope;
    if (measured.height > max_document_height * subpixels_per_px) return error.InputLimit;
    for (rects[0..blocks.len], blocks, 0..) |rect, block, i| {
        // Explicit heights occupy their block-start edge rather than being
        // silently stretched. Sibling area overlap is outside this proof.
        for (rects[0..i], blocks[0..i]) |previous, old| {
            if (old.grid_owner == block.grid_owner and @as(u64, rect.x) < @as(u64, previous.x) + previous.width and
                @as(u64, previous.x) < @as(u64, rect.x) + rect.width and
                @as(u64, rect.y) < @as(u64, previous.y) + previous.height and
                @as(u64, previous.y) < @as(u64, rect.y) + rect.height)
                return error.UnsupportedGridScope;
        }
    }
    for (rects[0..blocks.len], blocks, prepared[0..blocks.len]) |rect, block, *out| {
        const delta: u6 = @intCast(rect.x % subpixels_per_px);
        // The line compositor is not invoked on this empty leaf path, but
        // retain the geometry lattice for raster coverage and hit bounds.
        const inset = if (block.centered_independent_subgrid_child or block.grid_flow_contents.len != 0) block.padding orelse Insets{} else Insets{};
        const content_width = rect.width - inset.horizontal() * subpixels_per_px;
        out.* = .{
            .model = .{
                .content_inset = inset,
                .content_width = content_width / subpixels_per_px,
                .inline_px64 = if (content_width % subpixels_per_px != 0) content_width else null,
                .content_height = block.content_height,
            },
            .parent = block.grid_owner,
            .x = rect.x / subpixels_per_px,
            .inline_offset_px64 = delta,
            .y_64 = rect.y,
            .height_64 = if (block.content_height) |height| height * subpixels_per_px else rect.height,
        };
    }
    return .{
        .boxes_written = blocks.len,
        .lines_written = 0,
        .document_height = ceilPx(measured.height),
        .document_height_64 = if (measured.height % subpixels_per_px != 0) measured.height else null,
    };
}

/// The linear flex solver expects immediate row items to be contiguous.
/// Keep that projection for the outer pass, while separately measuring each
/// item's ordinary formatting context at its *used* inline width. Rebind
/// those measured fragments only after the final outer pass retains the
/// width. Output slots remain in DOM preorder throughout publication.
const FlexWorkspace = struct {
    outer_slot: []?usize,
    owners: []?usize,
    local_index: []?usize,
    outer: []Block,
    scratch: []Prepared,
    widths: []u32,
    heights: []u32,
    bits: []bool,
    counted: ?CountedPhases = null,

    fn measure(w: FlexWorkspace, blocks: []const Block, opt: Options, prepared: []Prepared, exact: bool) LayoutError!Result {
        if (w.counted) |scope| {
            const n = blocks.len;
            return measureIntoPhases(blocks, opt, prepared, exact, null, scope.areas[0..n], .{ .counted_outer = scope });
        }
        return measureInto(blocks, opt, prepared, exact);
    }
};

/// Legacy callers retain the same fixed admission and local phase guards.
noinline fn prepareOrdinaryFlexSubtrees(blocks: []const Block, opt: Options, prepared: []Prepared, witnesses: bool) LayoutError!Result {
    var outer_slot: [max_blocks]?usize = undefined;
    var owners: [max_blocks]?usize = undefined;
    var local_index: [max_blocks]?usize = undefined;
    var outer: [max_blocks]Block = undefined;
    var scratch: [max_blocks]Prepared = undefined;
    var widths: [max_blocks]u32 = undefined;
    var heights: [max_blocks]u32 = undefined;
    var bits: [max_blocks]bool = undefined;
    return prepareOrdinaryFlexSubtreesOnScratch(blocks, opt, prepared, witnesses, .{
        .outer_slot = &outer_slot,
        .owners = &owners,
        .local_index = &local_index,
        .outer = &outer,
        .scratch = &scratch,
        .widths = &widths,
        .heights = &heights,
        .bits = &bits,
    });
}

noinline fn prepareOrdinaryFlexSubtreesOnScratch(blocks: []const Block, opt: Options, prepared: []Prepared, witnesses: bool, w: FlexWorkspace) LayoutError!Result {
    for (blocks, 0..) |block, i| {
        const centered = block.sticky_centered_control orelse continue;
        const owner = block.admitted_flex_owner orelse return error.UnsupportedFlexDescendantFlow;
        if (!block.flex_item or owner >= i or !blocks[owner].sticky_fill_row or !blocks[owner].flex_item)
            return error.UnsupportedFlexDescendantFlow;
        // This passive carrier never impersonates a source box already
        // owned by an independently formatted sibling/descendant.
        for (blocks) |part| if (part.id == centered.child) return error.UnsupportedFlexDescendantFlow;
    }

    var adjacent_seen = false;
    for (blocks, 0..) |block, i| {
        const basis = block.sticky_adjacent_nav orelse continue;
        const owner = block.admitted_flex_owner orelse return error.UnsupportedFlexDescendantFlow;
        if (adjacent_seen or basis.owner != block.id or block.sticky_centered_control != null or
            !block.flex_item or owner >= i or !blocks[owner].sticky_fill_row or !blocks[owner].flex_item or basis.parent != blocks[owner].id)
            return error.UnsupportedFlexDescendantFlow;
        for (blocks) |part|
            if (part.id == basis.links.source or part.id == basis.icons.source)
                return error.UnsupportedFlexDescendantFlow;
        _ = try basis.dimensions();
        adjacent_seen = true;
    }

    if (blocks.len > w.outer_slot.len or (w.counted == null and blocks.len > max_blocks)) return error.InputLimit;
    const n = blocks.len;
    for (blocks) |block| if (block.grid_template != null and block.grid_template.?.subgrid_columns)
        return prepareColumnSubgridScene(blocks, opt, prepared);
    const outer_slot = w.outer_slot[0..n];
    const owners = w.owners[0..n];
    @memset(outer_slot, null);
    @memset(owners, null);
    var has_descendants = false;
    for (blocks, 0..) |block, i| {
        if (block.flex_flow_height_64 != null or block.measured_owned_min_64 != null or
            (block.owned_intrinsic_row and (block.measured_nested_row_inline_64 != null or !block.flex_item)))
            return error.UnsupportedFlexDescendantFlow;
        if (block.flow_parent) |parent| {
            if (parent >= i) return error.UnsupportedNestedFlow;
            owners[i] = owners[parent] orelse (if (blocks[parent].flex_item) @as(?usize, parent) else null);
        }
        if (block.admitted_flex_owner) |parent| {
            if (parent >= i or !block.flex_item or block.flow_parent != null or blocks[parent].flex_row == null)
                return error.UnsupportedFlexDescendantFlow;
            owners[i] = owners[parent];
        }
        if (block.owned_relative_title and
            (owners[i] == null or !blocks[owners[i].?].owned_intrinsic_row))
            return error.UnsupportedFlexDescendantFlow;
        has_descendants = has_descendants or owners[i] != null;
    }
    var has_parent_assigned_block = false;
    for (blocks, 0..) |block, original| if (block.parent_assigned_block) |proof| {
        try BlockReflow.validateRoster(blocks, owners, original, proof);
        has_parent_assigned_block = true;
    };
    const has_detached_flex_items = for (blocks) |block| {
        if ((block.fixed_intrinsic_flex or block.sticky_fill_row or block.parent_assigned_row) and block.flex_item) break true;
    } else false;
    if (has_detached_flex_items) {
        if (has_descendants or witnesses or opt.margin_collapse == null) return error.UnsupportedFlexDescendantFlow;
        if (w.counted != null) return measureNestedFlexItemsOnScratch(blocks, opt, prepared, w);
        return measureNestedFlexItems(blocks, opt, prepared);
    }
    if (!has_descendants) {
        for (blocks) |block| if (block.owned_intrinsic_row) return error.UnsupportedFlexDescendantFlow;
        return w.measure(blocks, opt, prepared, witnesses);
    }
    if (witnesses or opt.margin_collapse == null) return error.UnsupportedFlexDescendantFlow;
    const outer = w.outer[0..n];
    var outer_count: usize = 0;
    var owned_rows: usize = 0;
    for (blocks, 0..) |block, original| {
        for (blocks[0..original]) |prior| if (prior.id == block.id) return error.DuplicateNode;
        if (owners[original] != null) continue;
        outer_slot[original] = outer_count;
        outer[outer_count] = block;
        if (block.owned_intrinsic_row) {
            if (owned_rows == 8) return error.UnsupportedFlexDescendantFlow;
            owned_rows += 1;
            const proof = try measureOwnedIntrinsicRow(blocks, owners, original, opt);
            outer[outer_count].measured_nested_row_inline_64 = proof.hints.max_64;
            outer[outer_count].measured_owned_min_64 = proof.hints.min_64;
        }
        if (block.flow_parent) |parent| outer[outer_count].flow_parent = outer_slot[parent] orelse return error.UnsupportedFlexDescendantFlow;
        if (block.admitted_flex_owner) |parent| outer[outer_count].admitted_flex_owner = outer_slot[parent] orelse return error.UnsupportedFlexDescendantFlow;
        if (w.counted != null or has_parent_assigned_block) if (block.grid_owner) |parent| {
            if (parent >= original) return error.UnsupportedGridScope;
            outer[outer_count].grid_owner = outer_slot[parent] orelse return error.UnsupportedGridScope;
        };
        outer_count += 1;
    }
    const scratch = w.scratch;
    _ = try w.measure(outer[0..outer_count], opt, scratch, false);
    const used_width = w.widths[0..n];
    @memset(used_width, 0);
    for (blocks, 0..) |host, original| if (outer_slot[original]) |packed_slot| {
        // Reuse the existing slot-indexed width ledger for the outer row
        // too; a final remeasure must retain this exact containing basis.
        if (host.flex_item or host.flex_row != null) used_width[original] = scratch[packed_slot].model.exactWidth();
    };
    var host_count: usize = 0;
    var inner_lines: usize = 0;
    const precise_rows = w.bits[0..n];
    @memset(precise_rows, false);
    for (blocks, 0..) |host, original| {
        if (!host.flex_item) continue;
        // Existing local ceiling is 64; no document-sized local slab.
        var inner: [64]Block = undefined;
        var internal_to_original: [64]usize = undefined;
        const original_to_internal = w.local_index[0..n];
        @memset(original_to_internal, null);
        var count: usize = 0;
        const owned = if (host.owned_intrinsic_row) try measureOwnedIntrinsicRow(blocks, owners, original, opt) else null;
        for (blocks, 0..) |direct, i| {
            if (owners[i] != original) continue;
            const child = if (owned) |proof| projected: {
                if (proof.skip(i)) continue;
                if (proof.titleForItem(i)) |title| break :projected titleTextProjection(direct, blocks[title.text]);
                break :projected direct;
            } else direct;
            if (count == (if (host.fractional_track_leaf) @as(usize, 64) else 24) or child.kind != .text or (child.flex_item and child.admitted_flex_owner == null) or
                child.grid_template != null or child.grid_item != null or child.columns != null or
                child.floating != null or child.clear_float != .none or child.flow_root or (child.flex_overflow != .visible and !child.fit_auto_scroll) or
                child.relative_height != null or isPercentage(child.min_height) or isPercentage(child.max_height) or
                child.allow_visible_child_overflow or child.allow_visible_text_overflow or child.fractional_width != null or
                child.margin.top < 0 or child.margin.bottom < 0 or child.percent_margin.top < 0 or child.percent_margin.bottom < 0)
                return error.UnsupportedFlexDescendantFlow;
            if ((child.flex_item or child.precise_ordinary_row) and child.flex_row != null and child.flex_row.?.direction == .row)
                precise_rows[original] = true;
            inner[count] = child;
            // This remeasured ordinary context is isolated from the outer
            // row; positive adjoining struts may propagate *within* it.
            inner[count].allow_nested_leading_margin = true;
            if (child.admitted_flex_owner) |parent| {
                inner[count].admitted_flex_owner = original_to_internal[parent] orelse return error.UnsupportedFlexDescendantFlow;
            } else {
                const parent = child.flow_parent orelse return error.UnsupportedFlexDescendantFlow;
                inner[count].flow_parent = if (parent == original) null else (original_to_internal[parent] orelse return error.UnsupportedFlexDescendantFlow);
            }
            internal_to_original[count] = i;
            original_to_internal[i] = count;
            count += 1;
        }
        if (count == 0) continue;
        const intrinsic_owned = host.owned_intrinsic_row;
        if (intrinsic_owned) {
            // Initial integration certifies unchanged max-content replay only.
            // The outer solver uses the true min to detect any real shrink;
            // do not publish geometry from a stale max-content subtree.
            const slot = outer_slot[original].?;
            if (used_width[original] != outer[slot].measured_nested_row_inline_64.? or
                used_width[original] % subpixels_per_px != 0)
                return error.UnsupportedFlexDescendantFlow;
            for (inner[0..count], 0..) |*child, j| {
                child.fixed_nested_row = child.flex_row != null and j >= 2;
            }
            precise_rows[original] = true;
        }
        const measured_fractional_body = (host.fractional_track_leaf and host.fractional_track_body) or host.exact_sidebar_nav_item;
        if (measured_fractional_body) {
            if (count > (if (host.fractional_track_leaf) @as(usize, 64) else 4) or host.content_height != null or host.relative_height != null or used_width[original] == 0)
                return error.UnsupportedFlexDescendantFlow;
            precise_rows[original] = true;
            var row_root: ?usize = null;
            var toolbar: ?usize = null;
            var scroll_column: ?usize = null;
            var scroll_shell: ?usize = null;
            var nested_sidebar: [64]bool = @splat(false);
            var sidebar_nav_items: [64]bool = @splat(false);
            var sidebar_nav_rows: [64]bool = @splat(false);
            for (inner[0..count], 0..) |*child, j| {
                if (child.admitted_flex_owner) |owner| {
                    if (owner >= j or (owner != row_root and owner != toolbar and owner != scroll_column and !nested_sidebar[owner] and !sidebar_nav_rows[owner]) or child.flow_parent != null or
                        child.fractional_width != null or child.relative_width != null or
                        child.min_width != null or child.max_width != null or child.aspect_ratio != null or child.stretch.any() or
                        child.percent_padding.any() or child.percent_margin.left != 0 or child.percent_margin.right != 0 or
                        child.auto_margin.left or child.auto_margin.right or child.margin.left < 0 or child.margin.right < 0 or
                        child.rtl_containing or child.flex_overflow != .visible or
                        (child.text.len != 0 and (child.font == null or !child.flex_precise_text)))
                        return error.UnsupportedFlexDescendantFlow;
                    if (owner == scroll_column and (child.text.len != 0 or (child.flex_row == null and child.content_height == null))) {
                        const edges = child.border_edges orelse return error.UnsupportedFlexDescendantFlow;
                        if (!child.border_only_flex_rule or child.text.len != 0 or child.content_width != null or
                            child.content_height != null or child.relative_height != null or child.flex_row != null or
                            edges.top == 0 or edges.right != 0 or edges.bottom != 0 or edges.left != 0 or
                            !std.meta.eql(child.padding orelse Insets{}, Insets{}))
                            return error.UnsupportedFlexDescendantFlow;
                        // An empty auto-height block contributes its actual
                        // border inset, not an invented content height.
                    }
                    if (nested_sidebar[owner]) {
                        if (child.flex_row != null) return error.UnsupportedFlexDescendantFlow;
                        if (child.marker_free_nav_item) {
                            sidebar_nav_items[j] = true;
                            child.exact_sidebar_nav_item = true;
                        }
                    }
                    if (child.flex_row) |row| {
                        if (owner == scroll_column) {
                            if (row.direction != .column and (row.direction != .row or row.wrap or
                                row.justify != .space_between or row.alignment != .center))
                                return error.UnsupportedFlexDescendantFlow;
                            nested_sidebar[j] = true;
                            child.fractional_sidebar_member = true;
                        } else {
                            if (owner != row_root or toolbar != null or !child.nested_max_row or row.direction != .row or
                                row.justify != .start or row.wrap_reverse or child.content_width != null or child.content_height != null)
                                return error.UnsupportedFlexDescendantFlow;
                            toolbar = j;
                        }
                    }
                    continue;
                }
                if (child.flow_parent) |holder| {
                    const row = child.flex_row orelse return error.UnsupportedFlexDescendantFlow;
                    if (holder < j and sidebar_nav_items[holder] and child.proven_nav_row) {
                        if (row.direction != .row or row.wrap or row.wrap_reverse or row.justify != .start or row.alignment != .center or
                            child.flex_item or child.text.len != 0 or child.content_width != null or child.content_height != null or
                            child.relative_width != null or child.fractional_width != null or child.intrinsic_width != null or
                            child.min_width != null or child.max_width != null or child.min_height != null or child.max_height != null or
                            child.percent_padding.any() or child.stretch.any() or child.aspect_ratio != null or
                            child.auto_margin.left or child.auto_margin.right or child.margin.left < 0 or child.margin.right < 0)
                            return error.UnsupportedFlexDescendantFlow;
                        sidebar_nav_rows[j] = true;
                        continue;
                    }
                    if (holder >= j or holder != scroll_shell or scroll_column != null or !child.fit_auto_scroll or
                        row.direction != .column or row.wrap or row.wrap_reverse or row.alignment != .stretch or
                        child.flex_item or child.text.len != 0 or child.content_width != null or child.content_height != null or
                        child.relative_width != null or child.fractional_width != null or child.intrinsic_width != null or
                        child.min_width != null or child.max_width != null or child.min_height != null or child.max_height != null or
                        child.percent_padding.any() or child.stretch.any() or child.aspect_ratio != null or
                        child.auto_margin.left or child.auto_margin.right or child.margin.left < 0 or child.margin.right < 0)
                        return error.UnsupportedFlexDescendantFlow;
                    scroll_column = j;
                    continue;
                }
                const direct_text = child.text.len != 0 and child.precise_ordinary_text and child.font != null and
                    child.flex_row == null and child.flex_sizing == null and child.inline_metric_runs.len == 0 and !child.forced_break;
                if ((child.text.len != 0 and !direct_text) or child.flex_item or child.flow_parent != null or
                    child.content_width != null or child.relative_width != null or child.fractional_width != null or
                    child.intrinsic_width != null or child.min_width != null or child.max_width != null or
                    child.min_height != null or child.max_height != null or child.aspect_ratio != null or child.percent_padding.any() or
                    child.percent_margin.left != 0 or child.percent_margin.right != 0 or child.auto_margin.left or child.auto_margin.right or
                    child.margin.left < 0 or child.margin.right < 0 or child.rtl_containing or child.stretch.any() or
                    child.flex_overflow != .visible)
                    return error.UnsupportedFlexDescendantFlow;
                if (child.flex_row) |row| {
                    if ((!child.precise_ordinary_row and !(host.exact_sidebar_nav_item and child.proven_nav_row)) or
                        row_root != null or child.content_height != null or
                        row.direction != .row or row.wrap or row.wrap_reverse or
                        row.justify != (if (host.exact_sidebar_nav_item) @as(flex_rows.Justify, .start) else .space_between) or row.alignment != .center)
                        return error.UnsupportedFlexDescendantFlow;
                    row_root = j;
                } else if (child.content_height == null and !direct_text) {
                    var nested_columns: usize = 0;
                    for (inner[j + 1 .. count]) |nested| if (nested.flow_parent == j and nested.fit_auto_scroll) {
                        nested_columns += 1;
                    };
                    if (scroll_shell != null or nested_columns != 1) return error.UnsupportedFlexDescendantFlow;
                    scroll_shell = j;
                }
                child.resolved_inline_basis_64 = used_width[original];
            }
        }
        host_count += 1;
        const flex = host.flex_sizing orelse FlexSizing{};
        const measured_column_member = owner: {
            const parent = host.admitted_flex_owner orelse break :owner false;
            const flow = blocks[parent];
            break :owner flow.flex_row != null and flow.flex_row.?.direction == .column and
                flow.content_height == null and flow.relative_height == null and flow.min_height == null and flow.max_height == null;
        };
        if (host_count > 8 or used_width[original] == 0 or
            (!measured_fractional_body and used_width[original] % subpixels_per_px != 0))
            return error.UnsupportedFlexDescendantFlow;
        if (host.parent_assigned_block) |proof| {
            const parent = host.admitted_flex_owner orelse return error.UnsupportedFlexDescendantFlow;
            const inset = (host.padding orelse Insets.uniform(opt.padding)).horizontal();
            try BlockReflow.settleChildren(proof, .{ .parent_64 = used_width[parent], .member_64 = used_width[original] }, inset, inner[0..count]);
            precise_rows[original] = true;
        } else if (host.kind != .text or host.text.len != 0 or host.grid_item != null or host.flex_row != null or
            host.flow_parent != null or (host.content_width == null and host.relative_width == null and host.fractional_width == null and !measured_column_member and !intrinsic_owned and definiteFlexInline(&host) == null) or
            host.content_height != null or host.relative_height != null or host.aspect_ratio != null or host.stretch.any() or
            host.flex_overflow != .visible or flex.basis != .auto or flex.grow != 0 or (flex.shrink != 0 and !measured_column_member and !intrinsic_owned and definiteFlexInline(&host) == null) or flex.order != 0)
            return error.UnsupportedFlexDescendantFlow;
        var local = opt;
        local.width = if (measured_fractional_body) ceilPx(used_width[original]) else used_width[original] / subpixels_per_px;
        local.outer = 0;
        local.padding = 0;
        local.gap = 0;
        local.scroll_y = 0;
        local.containing_height = null;
        // A flex item establishes its own formatting context: internal
        // siblings still collapse, but neither edge escapes the flex item.
        local.margin_collapse = .{ .before = false, .after = false };
        const used = try measureNestedFlexItems(inner[0..count], local, scratch);
        if (used.visible_child_overflow_end_64 != null) return error.UnsupportedFlexDescendantFlow;
        outer[outer_slot[original].?].flex_flow_height_64 = used.document_height_64 orelse used.document_height * subpixels_per_px;
        inner_lines = std.math.add(usize, inner_lines, used.lines_written) catch return error.InputLimit;
        for (internal_to_original[0..count], 0..) |i, j| {
            if (host.parent_assigned_block != null)
                try BlockReflow.requireChildWidth(blocks[i], used_width[original], scratch[j].model.exactWidth());
            prepared[i] = scratch[j];
            if (owned) |proof| if (proof.titleForItem(i)) |title| {
                try attachOwnedTitle(blocks[title.text], scratch[j], opt, &prepared[title.wrapper], &prepared[title.text]);
                prepared[i].line_count = 0;
            };
        }
    }
    var result = try w.measure(outer[0..outer_count], opt, scratch, false);
    for (blocks, 0..) |_, original| {
        if (outer_slot[original]) |slot| {
            if (outer[slot].flex_flow_height_64) |height| {
                const host = scratch[slot];
                if (blocks[original].parent_assigned_block) |proof| {
                    const parent = blocks[original].admitted_flex_owner orelse return error.UnsupportedFlexDescendantFlow;
                    const parent_slot = outer_slot[parent] orelse return error.UnsupportedFlexDescendantFlow;
                    try BlockReflow.requireFinal(proof, .{ .parent_64 = used_width[parent], .member_64 = used_width[original] }, height, .{
                        .width = .{ .parent_64 = scratch[parent_slot].model.exactWidth(), .member_64 = host.model.exactWidth() },
                        .horizontal_inset_px = host.model.content_inset.horizontal(),
                        .vertical_inset_px = host.model.content_inset.vertical(),
                        .height_64 = host.height_64,
                    });
                }
                if (definiteFlexInline(&blocks[original])) |recipe| {
                    const source_owner = blocks[original].admitted_flex_owner orelse return error.UnsupportedFractionalWidthScope;
                    const owner_slot = outer_slot[source_owner] orelse return error.UnsupportedFractionalWidthScope;
                    const source: DefiniteFlexInline.Source = .{ .parent = blocks[source_owner].id, .member = blocks[original].id };
                    const ink = try bindDefiniteFlexInline(&blocks[original], &blocks[source_owner], &scratch[owner_slot].model, host.model.content_inset.horizontal());
                    const same = ink.ownRemeasure(source, used_width[original]) catch return error.UnsupportedFractionalWidthScope;
                    if (!std.meta.eql(source, recipe.source) or used_width[source_owner] != same.parent_content_inline_64)
                        return error.UnsupportedFractionalWidthScope;
                    same.verify(source, scratch[owner_slot].model.exactWidth(), host.model.exactWidth()) catch return error.UnsupportedFractionalWidthScope;
                }
                if (host.model.exactWidth() != used_width[original] or (host.inline_offset_px64 != 0 and !blocks[original].fractional_track_body and !blocks[original].exact_sidebar_nav_item and !blocks[original].owned_intrinsic_row) or
                    host.y_64 % subpixels_per_px != 0 or (!precise_rows[original] and host.height_64 % subpixels_per_px != 0) or
                    host.height_64 < @as(u64, height) + host.model.content_inset.vertical() * subpixels_per_px)
                    return error.UnsupportedFlexDescendantFlow;
            }
            prepared[original] = scratch[slot];
            continue;
        }
        const owner_id = owners[original].?;
        const owner = prepared[owner_id];
        const item = &prepared[original];
        const residue = @as(u32, item.inline_offset_px64) + owner.inline_offset_px64;
        const x = @as(u64, item.x) + owner.x + owner.model.content_inset.left + residue / subpixels_per_px;
        item.inline_offset_px64 = @intCast(residue % subpixels_per_px);
        const y_64 = @as(u64, item.y_64) + owner.y_64 + owner.model.content_inset.top * subpixels_per_px;
        if ((!precise_rows[owner_id] and (y_64 % subpixels_per_px != 0 or item.height_64 % subpixels_per_px != 0 or item.inline_offset_px64 != 0)) or
            x * subpixels_per_px + item.inline_offset_px64 + item.model.exactWidth() +
                item.model.content_inset.horizontal() * subpixels_per_px > @as(u64, opt.width) * subpixels_per_px or
            y_64 + item.height_64 > @as(u64, max_document_height) * subpixels_per_px)
            return error.UnsupportedFlexDescendantFlow;
        item.x = @intCast(x);
        item.y_64 = @intCast(y_64);
    }
    result.boxes_written = blocks.len;
    result.lines_written = std.math.add(usize, result.lines_written, inner_lines) catch return error.InputLimit;
    return result;
}

const OwnedTitle = struct { item: usize, wrapper: usize, text: usize };
const OwnedRowProof = struct {
    hints: InlineIntrinsic,
    titles: [8]OwnedTitle = undefined,
    title_count: usize = 0,

    fn titleForItem(proof: OwnedRowProof, item: usize) ?OwnedTitle {
        for (proof.titles[0..proof.title_count]) |title| if (title.item == item) return title;
        return null;
    }

    fn skip(proof: OwnedRowProof, slot: usize) bool {
        for (proof.titles[0..proof.title_count]) |title| if (title.wrapper == slot or title.text == slot) return true;
        return false;
    }
};

fn titleTextProjection(item: Block, text: Block) Block {
    var projected = item;
    projected.font = text.font;
    projected.text = text.text;
    projected.inline_advances_64 = text.inline_advances_64;
    projected.flex_precise_text = text.flex_precise_text;
    return projected;
}

// Transfer prepared geometry back to two independently-owned original boxes.
// The temporary line is never emitted on the row item. Publication still
// reads text from the original anonymous plan, and all three IDs are retained.
fn attachOwnedTitle(text: Block, item: Prepared, opt: Options, wrapper: *Prepared, leaf: *Prepared) LayoutError!void {
    if (item.line_count != 1 or item.model.content_height != null or item.model.exactWidth() == 0)
        return error.UnsupportedFlexDescendantFlow;
    var plain = item.model;
    plain.content_inset = .{};
    const y = item.y_64 + item.model.content_inset.top * subpixels_per_px;
    const x = item.x + item.model.content_inset.left;
    var spans = spansFor(text, plain, opt);
    const span = (try spans.next()) orelse return error.UnsupportedFlexDescendantFlow;
    if (span.advance_64 != plain.exactWidth() or try spans.next() != null)
        return error.UnsupportedFlexDescendantFlow;
    const height = spanExtent(text, span, opt).height();
    if (height == 0 or height + item.model.content_inset.vertical() * subpixels_per_px > item.height_64)
        return error.UnsupportedFlexDescendantFlow;
    wrapper.* = .{ .x = x, .y_64 = y, .model = plain, .height_64 = height, .inline_offset_px64 = item.inline_offset_px64 };
    leaf.* = wrapper.*;
    leaf.line_count = 1;
}

// Validate the topology before allowing either hint into the outer solver.
// All wrapper boxes remain real in the subsequent ordinary layout.
fn measureOwnedIntrinsicRow(blocks: []const Block, owners: []const ?usize, host: usize, opt: Options) LayoutError!OwnedRowProof {
    const top = blocks[host];
    const outer = top.admitted_flex_owner orelse return error.UnsupportedFlexDescendantFlow;
    const outer_row = blocks[outer].flex_row orelse return error.UnsupportedFlexDescendantFlow;
    const top_sizing = top.flex_sizing orelse FlexSizing{};
    if (outer_row.direction != .row or outer_row.wrap or outer_row.wrap_reverse or
        !ownedRowOrdinary(top) or top.flex_row != null or top.flow_parent != null or
        top_sizing.basis != .auto or top_sizing.grow != 0 or top_sizing.order != 0)
        return error.UnsupportedFlexDescendantFlow;
    var inner_owner = host;
    var row_slot: ?usize = null;
    var padding_64: u64 = 0;
    var wrapper_count: usize = 0;
    var item_count: usize = 0;
    var low_64: u64 = 0;
    var high_64: u64 = 0;
    var proof: OwnedRowProof = .{ .hints = undefined };
    for (blocks[host + 1 ..], host + 1..) |direct, slot| {
        if (owners[slot] != host or proof.skip(slot)) continue;
        if (row_slot) |row_idx| {
            var block = direct;
            if (block.text.len == 0) {
                if (slot + 2 >= blocks.len) return error.UnsupportedFlexDescendantFlow;
                const title = blocks[slot + 1];
                const leaf = blocks[slot + 2];
                var title_box = title;
                title_box.relative_width = null;
                const title_row = title.flex_row orelse return error.UnsupportedFlexDescendantFlow;
                if (title.flow_parent != slot or title.flex_item or title.admitted_flex_owner != null or
                    title.relative_width != 100 or !title.owned_relative_title or !ownedRowOrdinary(title_box) or
                    title.text.len != 0 or title.font != null or
                    !std.meta.eql(title.padding orelse Insets{}, Insets{}) or title.border_width != 0 or
                    !std.meta.eql(title.border_edges orelse Insets{}, Insets{}) or
                    title_row.direction != .row or title_row.wrap or title_row.wrap_reverse or title_row.justify != .start or
                    title_row.alignment != .center or title_row.row_gap != 0 or title_row.column_gap != 0 or
                    title_row.align_content != null or
                    leaf.admitted_flex_owner != slot + 1 or !leaf.flex_item or leaf.flow_parent != null or
                    leaf.flex_row != null or !ownedRowOrdinary(leaf) or leaf.white_space != .normal or
                    leaf.forced_break or leaf.inline_metric_runs.len != 0 or leaf.flex_sizing != null or
                    !std.meta.eql(leaf.padding orelse Insets{}, Insets{}) or leaf.border_width != 0 or
                    !std.meta.eql(leaf.border_edges orelse Insets{}, Insets{}) or proof.title_count == proof.titles.len)
                    return error.UnsupportedFlexDescendantFlow;
                proof.titles[proof.title_count] = .{ .item = slot, .wrapper = slot + 1, .text = slot + 2 };
                proof.title_count += 1;
                block = titleTextProjection(block, leaf);
            }
            if (block.admitted_flex_owner != row_idx or !block.flex_item or block.flow_parent != null or
                block.flex_row != null or block.text.len == 0 or block.font == null or !block.flex_precise_text or
                !ownedRowOrdinary(block) or block.forced_break or block.white_space != .normal or
                block.inline_metric_runs.len != 0 or item_count == 8)
                return error.UnsupportedFlexDescendantFlow;
            const sizing = block.flex_sizing orelse FlexSizing{};
            if (sizing.basis != .auto or sizing.grow != 0 or sizing.order != 0 or sizing.alignment_override != null)
                return error.UnsupportedFlexDescendantFlow;
            const sizes = try intrinsicInlineSize(block);
            const edges = (block.padding orelse Insets{}).horizontal() +
                (block.border_edges orelse Insets.uniform(block.border_width)).horizontal();
            const row = blocks[row_idx].flex_row.?;
            const gap = if (item_count == 0) @as(u32, 0) else row.column_gap;
            low_64 += sizes.min_64 + (@as(u64, edges) + gap) * subpixels_per_px;
            high_64 += sizes.max_64 + (@as(u64, edges) + gap) * subpixels_per_px;
            item_count += 1;
            continue;
        }
        const block = direct;
        if (block.flow_parent != inner_owner or block.flex_item or block.admitted_flex_owner != null or
            block.text.len != 0 or block.font != null or !ownedRowOrdinary(block))
            return error.UnsupportedFlexDescendantFlow;
        const edges = (block.padding orelse Insets{}).horizontal() +
            (block.border_edges orelse Insets.uniform(block.border_width)).horizontal();
        padding_64 += @as(u64, edges) * subpixels_per_px;
        if (block.flex_row) |row| {
            if (wrapper_count == 0 or row.direction != .row or row.wrap or row.wrap_reverse or row.align_content != null or
                (row.justify != .start and row.justify != .space_between) or
                (row.alignment != .start and row.alignment != .center and row.alignment != .stretch))
                return error.UnsupportedFlexDescendantFlow;
            row_slot = slot;
        } else {
            wrapper_count += 1;
            if (wrapper_count > 4) return error.UnsupportedFlexDescendantFlow;
            inner_owner = slot;
        }
    }
    if (item_count == 0 or high_64 == 0 or high_64 + padding_64 > @as(u64, opt.width) * subpixels_per_px)
        return error.UnsupportedFlexDescendantFlow;
    proof.hints = .{ .min_64 = @intCast(low_64 + padding_64), .max_64 = @intCast(high_64 + padding_64) };
    return proof;
}

fn ownedRowOrdinary(block: Block) bool {
    return block.kind == .text and block.content_width == null and block.relative_width == null and
        block.fractional_width == null and block.intrinsic_width == null and block.min_width == null and
        block.max_width == null and block.content_height == null and block.relative_height == null and
        block.min_height == null and block.max_height == null and block.aspect_ratio == null and
        block.grid_template == null and block.grid_item == null and block.columns == null and
        block.replaced_line == null and block.measured_compound_row == null and block.floating == null and
        block.clear_float == .none and !block.flow_root and !block.rtl_containing and !block.stretch.any() and
        !block.percent_padding.any() and !block.fit_auto_scroll and block.flex_overflow == .visible and
        (block.padding orelse Insets{}).bounded() and
        (block.border_edges orelse Insets.uniform(block.border_width)).bounded() and
        !block.clip_contained_child_overflow and block.clipped_initial_indent == null and
        block.terminal_block_height_64 == null and block.owned_initial_block_extent == null and block.replaced_block_height_64 == null and
        std.meta.eql(block.margin, Margins{}) and std.meta.eql(block.percent_margin, Margins{}) and
        std.meta.eql(block.auto_margin, AutoMargins{}) and !block.allow_visible_child_overflow and
        !block.allow_visible_text_overflow;
}

/// A column item that itself establishes a flex container gets its own complete flex
/// formatting context at an outer-probed width. Its real auto height then
/// participates in the second outer pass. A second height/width binding
/// checks that no shrink, max constraint, or iterative width/height cycle
/// invalidated the separately measured subtree.
fn measuredNestedMaxContentRow(blocks: []const Block, parent: usize, opt: Options) LayoutError!u32 {
    const row = blocks[parent].flex_row orelse return error.UnsupportedFlexDescendantFlow;
    const intrinsic = @import("intrinsic_flex_scope.zig");
    const typed = blocks[parent].fixed_intrinsic_flex or blocks[parent].sticky_intrinsic_member;
    if (typed and (row.direction != .row or row.wrap or row.wrap_reverse))
        return error.UnsupportedFlexDescendantFlow;
    var owners: [9]intrinsic.Node = undefined;
    owners[0] = .{ .owner = null, .kind = .{ .row = @as(u32, row.column_gap) * subpixels_per_px }, .certified = true };
    var size: u64 = 0;
    var children: usize = 0;
    for (blocks[parent + 1 ..]) |item| {
        if (item.admitted_flex_owner != parent) continue;
        if (children == 8 or item.kind != .text or item.flex_row != null or item.columns != null or
            item.grid_item != null or item.flow_parent != null or item.fractional_width != null or item.relative_width != null or
            item.intrinsic_width != null or item.min_width != null or item.max_width != null or item.aspect_ratio != null or
            item.percent_padding.any() or item.percent_margin.left != 0 or item.percent_margin.right != 0 or
            item.auto_margin.left or item.auto_margin.right or item.margin.left < 0 or item.margin.right < 0 or
            item.flex_overflow != .visible or item.flex_auto_block != null or item.stretch.any())
            return error.UnsupportedFlexDescendantFlow;
        const sizing = item.flex_sizing orelse FlexSizing{};
        if (sizing.basis != .auto or sizing.grow != 0 or sizing.order != 0) return error.UnsupportedFlexDescendantFlow;
        const padding = item.padding orelse Insets.uniform(opt.padding);
        const borders = item.border_edges orelse Insets.uniform(item.border_width);
        if (typed and (!padding.bounded() or !borders.bounded() or !item.margin.bounded() or
            (item.content_width orelse 0) > max_viewport_axis)) return error.UnsupportedFlexDescendantFlow;
        const inset = padding.horizontal() + borders.horizontal();
        if (typed) {
            // A source-index edge above selected this real direct member.
            // Intake's preexisting fixed-layout badge and the structural checks
            // here are required before leaf metrics can enter the owner graph.
            if (!item.flex_item) return error.UnsupportedFlexDescendantFlow;
            var raw: intrinsic.Pair = .{};
            const specified: ?u32 = if (item.content_width) |w|
                @as(u32, if (item.box_sizing == .border_box) w -| inset else w) * subpixels_per_px
            else
                null;
            if (specified == null) {
                if (item.measured_nested_row_inline_64) |width| {
                    if (!item.sticky_single_text_row) return error.UnsupportedFlexDescendantFlow;
                    raw = .{ .min = width, .max = width };
                } else if (item.replaced_line) |line| {
                    raw = .{ .min = line.width_64, .max = line.width_64 };
                } else if (item.measured_compound_row) |compound| {
                    raw = .{ .min = compound.width_64, .max = compound.width_64 };
                } else if (item.text.len != 0) {
                    if (!item.flex_precise_text or item.font == null) return error.UnsupportedFlexDescendantFlow;
                    const measured = try intrinsicInlineSize(item);
                    raw = .{ .min = measured.min_64, .max = measured.max_64 };
                }
            }
            owners[children + 1] = .{
                .owner = 0,
                .kind = .{ .leaf = raw },
                .specified_content = specified,
                .inset = inset * subpixels_per_px,
                .before = @intCast(item.margin.left * subpixels_per_px),
                .after = @intCast(item.margin.right * subpixels_per_px),
                .shrink = sizing.shrink,
                .certified = true,
            };
            children += 1;
            continue;
        }
        const edge_margin = @as(u32, @intCast(item.margin.left + item.margin.right));
        const outer_64: u32 = if (item.content_width) |width|
            @as(u32, if (item.box_sizing == .border_box) @max(width, inset) else width + inset) * subpixels_per_px
        else if (item.replaced_line) |line|
            line.width_64 + inset * subpixels_per_px
        else if (item.measured_compound_row) |compound|
            compound.width_64 + inset * subpixels_per_px
        else if (item.text.len == 0)
            inset * subpixels_per_px
        else content: {
            if (!item.flex_precise_text or item.font == null) return error.UnsupportedFlexDescendantFlow;
            const sizes = try intrinsicInlineSize(item);
            break :content sizes.max_64 + inset * subpixels_per_px;
        };
        size += outer_64 + @as(u64, edge_margin + if (children == 0) @as(u32, 0) else row.column_gap) * subpixels_per_px;
        children += 1;
    }
    if (typed) {
        var contributions: [owners.len]intrinsic.Contribution = undefined;
        (intrinsic.Scope{ .nodes = owners[0 .. children + 1] }).measure(contributions[0 .. children + 1]) catch
            return error.UnsupportedFlexDescendantFlow;
        size = contributions[0].raw.max;
    }
    if (children == 0 or size == 0 or size > @as(u64, opt.width) * subpixels_per_px)
        return error.UnsupportedFlexDescendantFlow;
    return @intCast(size);
}

/// A neutral row with one actual active child accepts exactly that
/// child's used extents. Preserve source slots and geometry for every
/// wrapper; no painted or independently sized wrapper is removed.
noinline fn measureStickyOwnerGraph(source: []const Block, opt: Options, scratch: []Prepared) LayoutError!Result {
    if (source.len > 17) return error.UnsupportedFlexDescendantFlow;
    var aliases: [17]?usize = @splat(null);
    var real_anchor: [17]?usize = @splat(null);
    var actual_svg: [17]?usize = @splat(null);
    var action_leaf: [17]?usize = @splat(null);
    var action_width: [17]u32 = @splat(0);
    var slots: [17]?usize = @splat(null);
    var normalized: [17]Block = undefined;
    var count: usize = 0;
    for (source, 0..) |item, i| {
        if (item.admitted_flex_owner) |parent| {
            if (parent >= i) return error.UnsupportedFlexDescendantFlow;
            if (aliases[parent]) |root| {
                aliases[i] = root;
                continue;
            }
        }
        const pad = item.padding orelse Insets.uniform(opt.padding);
        if (item.sticky_single_text_row) {
            const owner = item.admitted_flex_owner orelse return error.UnsupportedFlexDescendantFlow;
            const row = item.flex_row orelse return error.UnsupportedFlexDescendantFlow;
            if (!source[owner].sticky_intrinsic_member or row.direction != .row or row.wrap or row.wrap_reverse or
                row.justify != .center or row.alignment != .center or row.column_gap != 0 or item.text.len != 0 or
                item.content_width != null or item.content_height != null or !std.meta.eql(pad, Insets{}) or
                !std.meta.eql(item.margin, Margins{}) or item.border_width != 0 or
                !std.meta.eql(item.border_edges orelse Insets{}, Insets{})) return error.UnsupportedFlexDescendantFlow;
            var only: ?usize = null;
            for (source[i + 1 ..], i + 1..) |leaf, j| {
                if (leaf.admitted_flex_owner != i) continue;
                if (only != null) return error.UnsupportedFlexDescendantFlow;
                only = j;
            }
            const leaf_index = only orelse return error.UnsupportedFlexDescendantFlow;
            const leaf = source[leaf_index];
            const lp = leaf.padding orelse Insets{};
            if (!leaf.sticky_row_action_text or !leaf.flex_item or leaf.flex_row != null or (leaf.kind != .text and leaf.kind != .link) or
                leaf.font == null or leaf.text.len == 0 or leaf.white_space != .nowrap or
                leaf.margin.left < 0 or leaf.margin.top != 0 or leaf.margin.bottom != 0 or leaf.margin.right != 0 or
                leaf.content_width != null or leaf.content_height != null or leaf.relative_width != null or leaf.relative_height != null or
                leaf.min_width != null or leaf.max_width != null or leaf.min_height != null or leaf.max_height != null or
                leaf.border_width != 0 or !std.meta.eql(leaf.border_edges orelse Insets{}, Insets{}) or lp.horizontal() != 0)
                return error.UnsupportedFlexDescendantFlow;
            const hint = try intrinsicInlineSize(leaf);
            const lh = leaf.font.?.advanceY();
            if (hint.max_64 == 0 or hint.max_64 != hint.min_64 or lh % subpixels_per_px != 0)
                return error.UnsupportedFlexDescendantFlow;
            action_leaf[i] = leaf_index;
            action_width[i] = hint.max_64;
            normalized[count] = item;
            normalized[count].flex_row = null;
            normalized[count].measured_nested_row_inline_64 = hint.max_64 + @as(u32, @intCast(leaf.margin.left)) * subpixels_per_px;
            normalized[count].measured_owned_min_64 = normalized[count].measured_nested_row_inline_64;
            normalized[count].flex_flow_height_64 = lh + lp.vertical() * subpixels_per_px;
            aliases[i] = i;
        } else if (item.sticky_transparent_member) {
            const owner = item.admitted_flex_owner orelse return error.UnsupportedFlexDescendantFlow;
            if (!source[owner].sticky_intrinsic_member) return error.UnsupportedFlexDescendantFlow;
            var at = i;
            var depth: usize = 0;
            while (source[at].sticky_transparent_member) {
                const w = source[at];
                const row = w.flex_row orelse return error.UnsupportedFlexDescendantFlow;
                const sizing = w.flex_sizing orelse FlexSizing{};
                if (depth == 3 or row.direction != .row or row.wrap or row.wrap_reverse or
                    row.justify != .start or (row.alignment != .center and row.alignment != .stretch) or
                    row.column_gap != 0 or w.content_width != null or w.relative_width != null or w.intrinsic_width != null or
                    w.content_height != null or w.relative_height != null or w.min_width != null or w.max_width != null or
                    w.min_height != null or w.max_height != null or w.text.len != 0 or
                    sizing.basis != .auto or sizing.grow != 0 or sizing.order != 0 or
                    !std.meta.eql(w.padding orelse Insets.uniform(opt.padding), Insets{}) or
                    !std.meta.eql(w.border_edges orelse Insets.uniform(w.border_width), Insets{}) or
                    !std.meta.eql(w.margin, Margins{}) or !std.meta.eql(w.auto_margin, AutoMargins{}))
                    return error.UnsupportedFlexDescendantFlow;
                var child: ?usize = null;
                for (source[at + 1 ..], at + 1..) |wanted, k| {
                    if (wanted.admitted_flex_owner != at) continue;
                    if (child != null) return error.UnsupportedFlexDescendantFlow;
                    child = k;
                }
                at = child orelse return error.UnsupportedFlexDescendantFlow;
                depth += 1;
            }
            var leaf = source[at];
            var anchor_padding: Insets = .{};
            if (leaf.sticky_svg_anchor) {
                const anchor_index = at;
                const ar = leaf.flex_row orelse return error.UnsupportedFlexDescendantFlow;
                if (ar.direction != .row or ar.wrap or ar.wrap_reverse or ar.justify != .start or ar.alignment != .center or
                    leaf.content_width != null or leaf.content_height != null or leaf.relative_width != null or leaf.relative_height != null or
                    !std.meta.eql(leaf.border_edges orelse Insets.uniform(leaf.border_width), Insets{}) or
                    !std.meta.eql(leaf.margin, Margins{}) or !std.meta.eql(leaf.auto_margin, AutoMargins{}))
                    return error.UnsupportedFlexDescendantFlow;
                anchor_padding = leaf.padding orelse Insets.uniform(opt.padding);
                var one: ?usize = null;
                for (source[anchor_index + 1 ..], anchor_index + 1..) |sub, k| {
                    if (sub.admitted_flex_owner != anchor_index) continue;
                    if (one != null) return error.UnsupportedFlexDescendantFlow;
                    one = k;
                }
                at = one orelse return error.UnsupportedFlexDescendantFlow;
                real_anchor[i] = anchor_index;
                actual_svg[i] = at;
                leaf = source[at];
            }
            if (leaf.flex_row != null or leaf.kind != .text or leaf.text.len != 0 or leaf.replaced_line != null or
                leaf.relative_width != null or leaf.relative_height != null or leaf.min_width != null or leaf.max_width != null or
                leaf.min_height != null or leaf.max_height != null or !std.meta.eql(leaf.padding orelse Insets.uniform(opt.padding), Insets{}) or
                !std.meta.eql(leaf.border_edges orelse Insets.uniform(leaf.border_width), Insets{}) or
                !std.meta.eql(leaf.margin, Margins{}) or !std.meta.eql(leaf.auto_margin, AutoMargins{}))
                return error.UnsupportedFlexDescendantFlow;
            const width = leaf.content_width orelse return error.UnsupportedFlexDescendantFlow;
            const height = leaf.content_height orelse return error.UnsupportedFlexDescendantFlow;
            if (width == 0 or height == 0 or (real_anchor[i] != null and width != height) or
                !std.meta.eql(pad, Insets{})) return error.UnsupportedFlexDescendantFlow;
            normalized[count] = item;
            normalized[count].flex_row = null;
            normalized[count].content_width = width + anchor_padding.horizontal();
            normalized[count].content_height = height + anchor_padding.vertical();
            aliases[i] = i;
        } else normalized[count] = item;
        if (item.admitted_flex_owner) |parent| normalized[count].admitted_flex_owner = slots[parent] orelse return error.UnsupportedFlexDescendantFlow;
        slots[i] = count;
        count += 1;
    }
    var result = try measureStickyIntrinsicMembers(normalized[0..count], opt, scratch);
    if (count == source.len) return result;
    var staged: [17]Prepared = undefined;
    for (source, 0..) |_, i| {
        const remap = slots[i] orelse slots[aliases[i] orelse return error.UnsupportedFlexDescendantFlow] orelse
            return error.UnsupportedFlexDescendantFlow;
        staged[i] = scratch[remap];
    }
    for (real_anchor[0..source.len], actual_svg[0..source.len]) |maybe_anchor, maybe_svg| {
        const anchor_index = maybe_anchor orelse continue;
        const svg_index = maybe_svg orelse return error.UnsupportedFlexDescendantFlow;
        const used_anchor = staged[anchor_index];
        if (used_anchor.inline_offset_px64 != 0 or used_anchor.y_64 % subpixels_per_px != 0)
            return error.UnsupportedFlexDescendantFlow;
        var pair = [_]Block{ source[anchor_index], source[svg_index] };
        pair[0].flex_item = false;
        pair[0].admitted_flex_owner = null;
        pair[0].flex_sizing = null;
        pair[0].flex_main_scrollable = null;
        pair[0].content_width = pair[1].content_width;
        pair[0].content_height = pair[1].content_height;
        pair[0].box_sizing = .content_box;
        pair[1].admitted_flex_owner = 0;
        var local = opt;
        local.width = used_anchor.model.exactWidth() / subpixels_per_px;
        local.outer = 0;
        local.padding = 0;
        local.gap = 0;
        local.scroll_y = 0;
        local.containing_height = null;
        const measured = try measureInto(&pair, local, scratch, false);
        if (measured.boxes_written != 2 or measured.lines_written != 0 or
            scratch[0].model.exactWidth() + scratch[0].model.content_inset.horizontal() * subpixels_per_px != used_anchor.model.exactWidth() or
            scratch[0].height_64 != used_anchor.height_64)
            return error.UnsupportedFlexDescendantFlow;
        staged[anchor_index] = scratch[0];
        staged[anchor_index].x += used_anchor.x;
        staged[anchor_index].y_64 += used_anchor.y_64;
        staged[svg_index] = scratch[1];
        staged[svg_index].x += used_anchor.x;
        staged[svg_index].y_64 += used_anchor.y_64;
    }
    for (action_leaf[0..source.len], action_width[0..source.len], 0..) |maybe_leaf, width, i| {
        const leaf = maybe_leaf orelse continue;
        const anchor = source[leaf];
        const owner = staged[i];
        const height = anchor.font.?.advanceY() + (anchor.padding orelse Insets{}).vertical() * subpixels_per_px;
        const margin: u32 = @intCast(anchor.margin.left);
        if (owner.model.exactWidth() != width + margin * subpixels_per_px or owner.height_64 < height)
            return error.UnsupportedFlexDescendantFlow;
        var local_anchor = anchor;
        local_anchor.flex_item = false;
        local_anchor.admitted_flex_owner = null;
        local_anchor.flex_sizing = null;
        local_anchor.flex_main_scrollable = null;
        local_anchor.margin = .{};
        local_anchor.resolved_inline_basis_64 = width;
        local_anchor.precise_ordinary_text = true;
        var local = opt;
        local.width = ceilPx(width);
        local.outer = 0;
        local.padding = 0;
        local.gap = 0;
        local.scroll_y = 0;
        local.containing_height = null;
        const used = try measureInto((&local_anchor)[0..1], local, scratch, false);
        if (used.lines_written != 1 or scratch[0].height_64 != height or scratch[0].model.exactWidth() != width)
            return error.UnsupportedFlexDescendantFlow;
        staged[leaf] = scratch[0];
        staged[leaf].x = owner.x + margin;
        staged[leaf].inline_offset_px64 = owner.inline_offset_px64;
        staged[leaf].y_64 = owner.y_64 + (owner.height_64 - height) / 2;
        result.lines_written += 1;
    }
    @memcpy(scratch[0..source.len], staged[0..source.len]);
    result.boxes_written = source.len;
    return result;
}

/// A fill row may own at most two independently measured auto-row
/// members. Compact local buffers and the caller's scratch avoid another
/// full prepareOrdinaryFlexSubtrees allocation on the CLI's stack.
fn measureStickyIntrinsicMembers(source: []const Block, opt: Options, scratch: []Prepared) LayoutError!Result {
    if (source.len > 17 or source.len < 3 or !source[0].sticky_fill_row or source[0].flex_item or
        source[0].flex_row == null or source[0].flow_parent != null)
        return error.UnsupportedFlexDescendantFlow;
    var compact: [5]Block = undefined;
    var slots: [17]?usize = @splat(null);
    var origins: [5]usize = undefined;
    var count: usize = 1;
    var holders: usize = 0;
    compact[0] = source[0];
    origins[0] = 0;
    slots[0] = 0;
    for (source[1..], 1..) |item, i| {
        const owner = item.admitted_flex_owner orelse return error.UnsupportedFlexDescendantFlow;
        if (owner >= i or item.flow_parent != null or !item.flex_item) return error.UnsupportedFlexDescendantFlow;
        if (owner != 0) continue;
        if (count >= compact.len) return error.UnsupportedFlexDescendantFlow;
        slots[i] = count;
        origins[count] = i;
        compact[count] = item;
        if (item.sticky_intrinsic_member) {
            const rule = item.flex_row orelse return error.UnsupportedFlexDescendantFlow;
            const sizing = item.flex_sizing orelse FlexSizing{};
            if (holders == 2 or !item.nested_max_row or rule.direction != .row or rule.wrap or rule.wrap_reverse or
                rule.justify != .start or (rule.alignment != .center and rule.alignment != .stretch) or
                item.content_width != null or item.content_height != null or item.intrinsic_width != null or
                item.relative_height != null or item.min_width != null or item.max_width != null or
                item.min_height != null or item.max_height != null or item.text.len != 0 or
                sizing.basis != .auto or sizing.grow != 0 or sizing.order != 0)
                return error.UnsupportedFlexDescendantFlow;
            compact[count].flex_row = null;
            compact[count].measured_nested_row_inline_64 = try measuredNestedMaxContentRow(source, i, opt);
            for (source[i + 1 ..]) |member| if (member.admitted_flex_owner == i and member.sticky_single_text_row) {
                compact[count].measured_owned_min_64 = compact[count].measured_nested_row_inline_64;
                break;
            };
            holders += 1;
        } else if (item.sticky_centered_control) |control| {
            const sizing = item.flex_sizing orelse return error.UnsupportedFlexDescendantFlow;
            // Width membership was proved independently of final placement.
            // The existing solver owns the zero basis, auto minimum and free
            // space distribution alongside the actual other source slots.
            if (control.child <= item.id or item.flex_row != null or item.kind != .text or item.text.len != 0 or
                item.content_width != null or item.content_height != null or item.relative_width != null or item.relative_height != null or
                item.min_width != null or item.max_width != null or item.min_height != null or item.max_height != null or
                item.fractional_width != null or item.intrinsic_width != null or item.aspect_ratio != null or
                item.percent_padding.any() or item.flex_overflow != .visible or (item.flex_main_scrollable orelse false) or
                !std.meta.eql(item.padding orelse Insets.uniform(opt.padding), Insets{}) or
                !std.meta.eql(item.border_edges orelse Insets.uniform(item.border_width), Insets{}) or
                !std.meta.eql(item.margin, Margins{}) or !std.meta.eql(item.auto_margin, AutoMargins{}) or !std.meta.eql(item.percent_margin, @TypeOf(item.percent_margin){}) or
                sizing.basis != .percent or sizing.basis.percent != 0 or sizing.grow != 1 or sizing.order != 0 or sizing.alignment_override != null or
                sizing.shrink != (if (control.child_inline == .fill) @as(f64, 1) else 0))
                return error.UnsupportedFlexDescendantFlow;
            for (source[i + 1 ..]) |descendant| if (descendant.admitted_flex_owner == i)
                return error.UnsupportedFlexDescendantFlow;
            const minimum = try control.minimum();
            compact[count].measured_nested_row_inline_64 = minimum;
            compact[count].measured_owned_min_64 = minimum;
            compact[count].flex_flow_height_64 = control.block_height_64;
        } else if (item.sticky_adjacent_nav) |basis| {
            const sizing = item.flex_sizing orelse FlexSizing{};
            if (basis.owner != item.id or basis.parent != source[0].id or item.flex_row != null or item.kind != .text or
                item.text.len != 0 or item.content_width != null or item.content_height != null or item.relative_width != null or
                item.relative_height != null or item.min_width != null or item.max_width != null or item.min_height != null or item.max_height != null or
                item.fractional_width != null or item.intrinsic_width != null or item.aspect_ratio != null or
                item.percent_padding.any() or item.flex_overflow != .visible or (item.flex_main_scrollable orelse false) or
                !std.meta.eql(item.padding orelse Insets.uniform(opt.padding), Insets{}) or
                !std.meta.eql(item.border_edges orelse Insets.uniform(item.border_width), Insets{}) or
                !std.meta.eql(item.margin, Margins{}) or !std.meta.eql(item.auto_margin, AutoMargins{}) or
                !std.meta.eql(item.percent_margin, @TypeOf(item.percent_margin){}) or sizing.basis != .auto or
                sizing.grow != 0 or sizing.shrink != 1 or sizing.order != 0 or sizing.alignment_override != null)
                return error.UnsupportedFlexDescendantFlow;
            for (source[i + 1 ..]) |descendant| if (descendant.admitted_flex_owner == i)
                return error.UnsupportedFlexDescendantFlow;
            const used = try basis.dimensions();
            compact[count].measured_nested_row_inline_64 = used.inline_64;
            compact[count].measured_owned_min_64 = used.inline_64;
            compact[count].flex_flow_height_64 = used.block_64;
        } else if (item.flex_row != null) return error.UnsupportedFlexDescendantFlow;
        count += 1;
    }
    if (holders == 0) return error.UnsupportedFlexDescendantFlow;
    _ = try measureInto(compact[0..count], opt, scratch, false);
    var widths: [5]u32 = @splat(0);
    var heights: [5]u32 = @splat(0);
    for (scratch[0..count], 0..) |used, j| widths[j] = used.model.exactWidth();
    var staged: [17]Prepared = undefined;
    for (origins[1..count], 1..) |source_slot, j| {
        const host = source[source_slot];
        if (!host.sticky_intrinsic_member) continue;
        if (widths[j] == 0 or widths[j] != compact[j].measured_nested_row_inline_64.?)
            return error.UnsupportedFlexDescendantFlow;
        var children: [9]Block = undefined;
        var child_indices: [9]usize = undefined;
        children[0] = host;
        children[0].flex_item = false;
        children[0].admitted_flex_owner = null;
        children[0].flex_sizing = null;
        children[0].flex_main_scrollable = null;
        children[0].margin = .{};
        children[0].percent_margin = .{};
        children[0].box_sizing = .content_box;
        children[0].measured_nested_row_inline_64 = widths[j];
        const padding = host.padding orelse Insets.uniform(opt.padding);
        const border = host.border_edges orelse Insets.uniform(host.border_width);
        var inner = opt;
        inner.width = ceilPx(widths[j]) + padding.horizontal() + border.horizontal();
        inner.outer = 0;
        inner.padding = 0;
        inner.gap = 0;
        inner.scroll_y = 0;
        inner.containing_height = null;
        var n: usize = 1;
        for (source[source_slot + 1 ..], source_slot + 1..) |leaf, k| {
            if (leaf.admitted_flex_owner != source_slot) continue;
            if (n == children.len or leaf.flex_row != null or leaf.kind != .text or leaf.text.len != 0)
                return error.UnsupportedFlexDescendantFlow;
            children[n] = leaf;
            children[n].admitted_flex_owner = 0;
            child_indices[n] = k;
            n += 1;
        }
        if (n < 2) return error.UnsupportedFlexDescendantFlow;
        const used = try measureInto(children[0..n], inner, scratch, false);
        if (used.lines_written != 0) return error.UnsupportedFlexDescendantFlow;
        heights[j] = scratch[0].height_64;
        compact[j].flex_flow_height_64 = heights[j] - scratch[0].model.content_inset.vertical() * subpixels_per_px;
        const end = (padding.horizontal() + border.left) * subpixels_per_px + widths[j];
        for (child_indices[1..n], scratch[1..n]) |index, child| {
            if (child.x < border.left or child.x * subpixels_per_px + child.inline_offset_px64 + child.model.exactWidth() +
                (child.model.content_inset.horizontal() + @as(u32, @intCast(@max(0, child.used_margin.right)))) * subpixels_per_px > end or
                child.y_64 < border.top * subpixels_per_px or child.y_64 + child.height_64 > heights[j] - border.bottom * subpixels_per_px)
                return error.UnsupportedFlexDescendantFlow;
            staged[index] = child;
        }
    }
    var result = try measureInto(compact[0..count], opt, scratch, false);
    if (result.lines_written != 0) return error.UnsupportedFlexDescendantFlow;
    for (source, 0..) |item, i| {
        if (slots[i]) |j| {
            if (item.sticky_intrinsic_member and (scratch[j].height_64 != heights[j] or scratch[j].model.exactWidth() != widths[j]))
                return error.UnsupportedFlexDescendantFlow;
            if (item.sticky_centered_control) |control|
                _ = try control.localButton(scratch[j].model.exactWidth(), scratch[j].height_64);
            if (item.sticky_adjacent_nav) |basis| {
                const used = try basis.dimensions();
                if (scratch[j].model.exactWidth() != used.inline_64 or scratch[j].height_64 != used.block_64)
                    return error.UnsupportedFlexDescendantFlow;
                // Real ordinary space-between placement must retain the
                // full measured outer width, not distribute clipped slots.
                if (count != 4 or j != 3 or !source[origins[1]].sticky_intrinsic_member or
                    source[origins[2]].sticky_centered_control == null)
                    return error.UnsupportedFlexDescendantFlow;
            }
            staged[i] = scratch[j];
        } else {
            const owner = item.admitted_flex_owner.?;
            if (slots[owner] == null or !source[owner].sticky_intrinsic_member)
                return error.UnsupportedFlexDescendantFlow;
            const parent = staged[owner];
            const residue = @as(u32, staged[i].inline_offset_px64) + parent.inline_offset_px64;
            staged[i].x += parent.x + residue / subpixels_per_px;
            staged[i].inline_offset_px64 = @intCast(residue % subpixels_per_px);
            staged[i].y_64 += parent.y_64;
        }
    }
    @memcpy(scratch[0..source.len], staged[0..source.len]);
    result.boxes_written = source.len;
    return result;
}

fn measureNestedFlexItems(blocks: []const Block, opt: Options, prepared: []Prepared) LayoutError!Result {
    if (blocks.len > max_blocks) return error.InputLimit;
    var outer_slot: [max_blocks]?usize = undefined;
    var owners: [max_blocks]?usize = undefined;
    var local_index: [max_blocks]?usize = undefined;
    var outer: [max_blocks]Block = undefined;
    var scratch: [max_blocks]Prepared = undefined;
    var widths: [max_blocks]u32 = undefined;
    var heights: [max_blocks]u32 = undefined;
    var bits: [max_blocks]bool = undefined;
    return measureNestedFlexItemsOnScratch(blocks, opt, prepared, .{
        .outer_slot = &outer_slot,
        .owners = &owners,
        .local_index = &local_index,
        .outer = &outer,
        .scratch = &scratch,
        .widths = &widths,
        .heights = &heights,
        .bits = &bits,
    });
}

/// Independently validate the one ordinary row nested in this outer parent.
fn checkParentAssignedRow(blocks: []const Block, parent: usize, current: usize) LayoutError!void {
    const held = error.UnsupportedFlexDescendantFlow;
    const root = &blocks[parent];
    const item = &blocks[current];
    const outer = root.flex_row orelse return held;
    const inner = item.flex_row orelse return held;
    const width_min = item.min_width orelse return held;
    const sizing = item.flex_sizing orelse return held;
    if (!item.parent_assigned_row or root.parent_assigned_row or root.flex_item or root.grid_item != null or
        root.kind != .text or root.text.len != 0 or root.content_height != null or root.relative_height != null or
        root.max_height != null or root.min_height != null or root.fractional_width != null or root.intrinsic_width != null or
        root.fit_auto_scroll or root.flex_overflow != .visible or root.gap_rule_stage != null or
        outer.direction != .row or outer.wrap or outer.wrap_reverse or outer.alignment != .start or outer.justify != .start or
        inner.direction != .row or inner.wrap_reverse or inner.alignment != .start or inner.justify != .start or
        inner.align_content != null or item.kind != .text or item.text.len != 0 or item.grid_item != null or
        item.flow_parent != null or item.content_width != null or item.relative_width != null or item.fractional_width != null or
        item.intrinsic_width != null or item.content_height != null or item.relative_height != null or
        item.min_height != null or item.max_height != null or item.max_width != null or width_min != .px or width_min.px != 0 or
        item.aspect_ratio != null or item.stretch.any() or item.fit_auto_scroll or item.rtl_containing or
        item.flex_overflow != .visible or item.gap_rule_stage != null or item.percent_padding.any() or
        !std.meta.eql(item.margin, Margins{}) or !std.meta.eql(item.auto_margin, AutoMargins{}) or
        !std.meta.eql(item.percent_margin, Margins{}) or item.box_sizing != .content_box or
        sizing.basis != .px or sizing.order != 0 or sizing.alignment_override != null)
        return held;
    _ = ParentOwnedFlex.Source.init(root.id, item.id) catch return held;
    var saw_leaf = false;
    for (blocks[current + 1 ..]) |candidate| if (candidate.admitted_flex_owner == current) {
        if (!directAssignedFlexLeaf(candidate, true)) return held;
        saw_leaf = true;
    };
    if (!saw_leaf) return held;
    for (blocks[parent + 1 ..], parent + 1 ..) |candidate, at| {
        if (at == current or candidate.admitted_flex_owner != parent) continue;
        // An unresolved sibling intrinsic size cannot influence this
        // first source-owned width proof. Its principal is real, not cloned.
        if (!directAssignedFlexLeaf(candidate, false)) return held;
    }
}

fn directAssignedFlexLeaf(leaf: Block, local: bool) bool {
    const sizing = leaf.flex_sizing orelse return false;
    const fixed_main = switch (sizing.basis) {
        .px => |value| value != 0,
        .percent => |value| local and value != 0 and value <= 100,
        else => false,
    };
    return fixed_main and leaf.flex_item and !leaf.parent_assigned_row and leaf.kind == .text and leaf.text.len == 0 and
        leaf.font == null and leaf.flex_row == null and leaf.grid_item == null and leaf.grid_template == null and
        leaf.flow_parent == null and leaf.content_width == null and leaf.relative_width == null and leaf.fractional_width == null and
        leaf.min_width == null and leaf.max_width == null and leaf.intrinsic_width == null and leaf.aspect_ratio == null and
        (leaf.content_height orelse 0) > 0 and leaf.relative_height == null and leaf.min_height == null and leaf.max_height == null and
        leaf.flex_overflow == .visible and !leaf.stretch.any() and !leaf.percent_padding.any() and !leaf.rtl_containing and
        leaf.gap_rule_stage == null and leaf.replaced_line == null and leaf.replaced_block_height_64 == null and
        leaf.replaced_column_height_64 == null and leaf.columns == null and leaf.floating == null and leaf.clear_float == .none and
        std.meta.eql(leaf.padding orelse Insets{}, Insets{}) and std.meta.eql(leaf.margin, Margins{}) and
        std.meta.eql(leaf.auto_margin, AutoMargins{}) and std.meta.eql(leaf.percent_margin, Margins{}) and
        leaf.border_width == 0 and (leaf.border_edges == null or std.meta.eql(leaf.border_edges.?, Insets{})) and
        sizing.grow == 0 and sizing.shrink == 0 and sizing.order == 0 and sizing.alignment_override == null;
}

noinline fn measureNestedFlexItemsOnScratch(blocks: []const Block, opt: Options, prepared: []Prepared, w: FlexWorkspace) LayoutError!Result {
    const total = blocks.len;
    const holders = w.bits[0..total];
    @memset(holders, false);
    var host_count: usize = 0;
    for (blocks, 0..) |item, i| {
        if (!item.flex_item or item.flex_row == null) continue;
        const parent = item.admitted_flex_owner orelse return error.UnsupportedFlexDescendantFlow;
        if (parent >= i) return error.UnsupportedFlexDescendantFlow;
        if (item.parent_assigned_row) {
            if (holders[parent] or host_count == 7) return error.UnsupportedFlexDescendantFlow;
            try checkParentAssignedRow(blocks, parent, i);
            holders[i] = true;
            host_count += 1;
            continue;
        }
        // The full fill group is detached first. Its intrinsic child must
        // then be solved against the independently resolved local fill axis.
        if (item.sticky_intrinsic_member and holders[parent] and blocks[parent].sticky_fill_row) continue;
        if ((item.sticky_single_text_row and blocks[parent].sticky_intrinsic_member) or
            (item.sticky_transparent_member and (blocks[parent].sticky_intrinsic_member or blocks[parent].sticky_transparent_member)) or
            (item.sticky_svg_anchor and blocks[parent].sticky_transparent_member)) continue;
        if (holders[parent] or
            (if (item.sticky_intrinsic_member)
                parent != 0 or !blocks[parent].sticky_fill_row or blocks[parent].flex_item or !item.nested_max_row
            else if (item.sticky_fill_row) !blocks[parent].sticky_backdrop_row else if (item.nested_max_row) (if (item.fixed_intrinsic_flex) !blocks[parent].fixed_nested_row else !blocks[parent].precise_ordinary_row) else !blocks[parent].fit_auto_scroll))
            return error.UnsupportedFlexDescendantFlow;
        const row = item.flex_row.?;
        const sizing = item.flex_sizing orelse FlexSizing{};
        if (item.sticky_fill_row) {
            if (item.relative_width != 100 or item.box_sizing != .border_box or item.content_height == null or
                item.content_width != null or item.intrinsic_width != null or item.nested_max_row or
                (item.padding orelse Insets.uniform(opt.padding)).horizontal() != 0 or
                (item.padding orelse Insets.uniform(opt.padding)).vertical() != 0 or
                (item.border_edges orelse Insets.uniform(item.border_width)).horizontal() != 0 or
                (item.border_edges orelse Insets.uniform(item.border_width)).vertical() != 0 or
                !std.meta.eql(item.margin, Margins{}) or !std.meta.eql(item.auto_margin, AutoMargins{}))
                return error.UnsupportedFlexDescendantFlow;
            var direct: usize = 0;
            for (blocks[parent + 1 ..]) |candidate| {
                if (candidate.admitted_flex_owner == parent) direct += 1;
            }
            if (direct != 1) return error.UnsupportedFlexDescendantFlow;
        }
        if (host_count == 7 or (if (item.nested_max_row)
            row.direction != .row or row.justify != .start or (row.alignment != .stretch and row.alignment != .center) or
                item.content_width != null or item.relative_width != null or item.intrinsic_width != null
        else
            row.direction != .column and (row.direction != .row or row.wrap or row.justify != .space_between or row.alignment != .center)) or row.wrap_reverse or item.kind != .text or
            item.text.len != 0 or item.fit_auto_scroll or (item.content_height != null and !item.sticky_fill_row) or item.relative_height != null or
            item.max_height != null or item.min_height != null or item.aspect_ratio != null or item.fractional_width != null or
            item.min_width != null or item.max_width != null or item.flow_parent != null or
            item.flex_overflow != .visible or item.auto_margin.left or item.auto_margin.right or item.stretch.any() or
            sizing.basis != .auto or sizing.grow != 0 or sizing.order != 0)
            return error.UnsupportedFlexDescendantFlow;
        holders[i] = true;
        host_count += 1;
    }
    if (host_count == 0) return w.measure(blocks, opt, prepared, false);
    const assigned_rows = for (blocks) |b| {
        if (b.parent_assigned_row and b.flex_item) break true;
    } else false;
    const detached = w.owners[0..total];
    @memset(detached, null);
    for (blocks, 0..) |item, i| {
        if (item.admitted_flex_owner) |parent| {
            detached[i] = if (holders[parent]) parent else detached[parent];
        } else if (item.flow_parent) |parent| detached[i] = detached[parent];
    }
    const slots = w.outer_slot[0..total];
    @memset(slots, null);
    const outer = w.outer[0..total];
    var count: usize = 0;
    for (blocks, 0..) |item, i| {
        if (detached[i] != null) continue;
        slots[i] = count;
        outer[count] = item;
        if (holders[i]) {
            outer[count].flex_row = null;
            if (item.nested_max_row) outer[count].measured_nested_row_inline_64 = try measuredNestedMaxContentRow(blocks, i, opt);
        }
        if (item.flow_parent) |parent| outer[count].flow_parent = slots[parent] orelse return error.UnsupportedFlexDescendantFlow;
        if (item.admitted_flex_owner) |parent| outer[count].admitted_flex_owner = slots[parent] orelse return error.UnsupportedFlexDescendantFlow;
        if (w.counted != null or assigned_rows) if (item.grid_owner) |parent| {
            if (parent >= i) return error.UnsupportedGridScope;
            outer[count].grid_owner = slots[parent] orelse return error.UnsupportedGridScope;
        };
        count += 1;
    }
    const scratch = w.scratch;
    _ = try w.measure(outer[0..count], opt, scratch, false);
    const widths = w.widths[0..total];
    const heights = w.heights[0..total];
    @memset(widths, 0);
    @memset(heights, 0);
    var inner_lines: usize = 0;
    for (holders[0..blocks.len], 0..) |ok, i| if (ok) {
        widths[i] = scratch[slots[i].?].model.exactWidth();
        if (blocks[i].parent_assigned_row) {
            const parent = blocks[i].admitted_flex_owner orelse return error.UnsupportedFlexDescendantFlow;
            widths[parent] = scratch[slots[parent] orelse return error.UnsupportedFlexDescendantFlow].model.exactWidth();
            const inset = scratch[slots[i].?].model.content_inset.horizontal() * subpixels_per_px;
            const source = ParentOwnedFlex.Source.init(blocks[parent].id, blocks[i].id) catch return error.UnsupportedFlexDescendantFlow;
            _ = ParentOwnedFlex.Basis.bind(source, widths[parent], widths[i], inset, max_viewport_axis * subpixels_per_px)
                catch return error.UnsupportedFlexDescendantFlow;
        }
    };
    for (holders[0..blocks.len], 0..) |ok, i| {
        if (!ok) continue;
        const host = blocks[i];
        if (widths[i] == 0 or (if (host.nested_max_row)
            widths[i] != outer[slots[i].?].measured_nested_row_inline_64.?
        else
            false)) return error.UnsupportedFlexDescendantFlow;
        var local = opt;
        var sub: [25]Block = undefined;
        var ids: [25]usize = undefined;
        var n: usize = 1;
        sub[0] = host;
        sub[0].flex_item = false;
        sub[0].admitted_flex_owner = null;
        sub[0].flex_sizing = null;
        sub[0].flex_auto_block = null;
        sub[0].flex_main_scrollable = null;
        sub[0].margin = .{};
        sub[0].percent_margin = .{};
        sub[0].relative_width = null;
        const exact_detached = host.parent_assigned_row or (host.fractional_sidebar_member and !host.nested_max_row);
        if (widths[i] % subpixels_per_px != 0 and !exact_detached and !host.nested_max_row)
            return error.UnsupportedFlexDescendantFlow;
        sub[0].content_width = if (host.nested_max_row or exact_detached) null else widths[i] / subpixels_per_px;
        if (host.nested_max_row) sub[0].measured_nested_row_inline_64 = widths[i];
        if (exact_detached) {
            const parent = blocks[host.admitted_flex_owner.?];
            if (!host.parent_assigned_row and (!parent.fit_auto_scroll or parent.flow_parent == null))
                return error.UnsupportedFlexDescendantFlow;
            sub[0].measured_detached_flex_inline_64 = widths[i];
        }
        sub[0].box_sizing = .content_box;
        const padding = host.padding orelse Insets.uniform(opt.padding);
        const border = host.border_edges orelse Insets.uniform(host.border_width);
        local.width = ceilPx(widths[i]) + padding.horizontal() + border.horizontal();
        local.outer = 0;
        local.gap = 0;
        local.scroll_y = 0;
        local.containing_height = null;
        local.margin_collapse = .{ .before = false, .after = false };
        const own_slots = w.local_index[0..total];
        @memset(own_slots, null);
        own_slots[i] = 0;
        for (blocks[i + 1 ..], i + 1..) |item, j| {
            if (detached[j] != i) continue;
            if (n == sub.len or (item.kind != .text and !(item.kind == .link and item.sticky_row_action_text)) or item.flex_overflow != .visible or item.fit_auto_scroll or item.grid_item != null)
                return error.UnsupportedFlexDescendantFlow;
            sub[n] = item;
            if (item.admitted_flex_owner) |owner| sub[n].admitted_flex_owner = own_slots[owner] orelse return error.UnsupportedFlexDescendantFlow;
            if (item.flow_parent) |owner| sub[n].flow_parent = own_slots[owner] orelse return error.UnsupportedFlexDescendantFlow;
            own_slots[j] = n;
            ids[n] = j;
            n += 1;
        }
        if (host.flex_row.?.direction == .row) {
            if ((!host.parent_assigned_row and !host.nested_max_row and !host.sticky_fill_row and n != 3) or n < 2 or (host.sticky_fill_row and n > 17))
                return error.UnsupportedFlexDescendantFlow;
            var direct_items: usize = 0;
            var owned_rows: usize = 0;
            for (sub[1..n], 1..) |item, slot| {
                if (item.flow_parent != null or item.relative_width != null or item.percent_padding.any() or item.stretch.any())
                    return error.UnsupportedFlexDescendantFlow;
                const owner = item.admitted_flex_owner orelse return error.UnsupportedFlexDescendantFlow;
                if (owner >= slot) return error.UnsupportedFlexDescendantFlow;
                if (owner == 0) {
                    direct_items += 1;
                    if (item.flex_row != null) {
                        if (!host.sticky_fill_row or !item.sticky_intrinsic_member)
                            return error.UnsupportedFlexDescendantFlow;
                        owned_rows += 1;
                    }
                } else if (!host.sticky_fill_row or
                    (if (sub[owner].sticky_single_text_row)
                        !item.sticky_row_action_text or item.flex_row != null
                    else if (sub[owner].sticky_transparent_member)
                        item.flex_row != null and !item.sticky_transparent_member and !item.sticky_svg_anchor
                    else if (sub[owner].sticky_svg_anchor)
                        item.flex_row != null or item.sticky_transparent_member
                    else
                        !sub[owner].sticky_intrinsic_member or sub[owner].admitted_flex_owner != 0 or
                            (item.flex_row != null and !item.sticky_transparent_member and !item.sticky_single_text_row)))
                    return error.UnsupportedFlexDescendantFlow;
            }
            if (host.sticky_fill_row and (direct_items > 4 or owned_rows > 2))
                return error.UnsupportedFlexDescendantFlow;
        }
        const has_sticky_intrinsic = host.sticky_fill_row and for (sub[1..n]) |item| {
            if (item.sticky_intrinsic_member) break true;
        } else false;
        const consumed = if (has_sticky_intrinsic)
            try measureStickyOwnerGraph(sub[0..n], local, scratch)
        else
            try prepareOrdinaryFlexSubtrees(sub[0..n], local, scratch, false);
        inner_lines = std.math.add(usize, inner_lines, consumed.lines_written) catch return error.InputLimit;
        const placed = scratch[0];
        heights[i] = placed.height_64;
        const height = placed.height_64 - placed.model.content_inset.vertical() * subpixels_per_px;
        outer[slots[i].?].flex_flow_height_64 = height;
        const used_end_64 = widths[i] + (padding.horizontal() + border.left) * subpixels_per_px;
        for (ids[1..n], scratch[1..n]) |j, box| {
            if ((host.flex_row.?.direction == .column and !host.fractional_sidebar_member and
                (box.inline_offset_px64 != 0 or box.y_64 % subpixels_per_px != 0 or box.height_64 % subpixels_per_px != 0)) or
                box.x < border.left or box.x * subpixels_per_px + box.inline_offset_px64 + box.model.exactWidth() +
                (box.model.content_inset.horizontal() + @as(u32, @intCast(@max(0, box.used_margin.right)))) * subpixels_per_px > used_end_64 or
                box.y_64 < border.top * subpixels_per_px or box.y_64 + box.height_64 +
                @as(u32, @intCast(@max(0, box.used_margin.bottom))) * subpixels_per_px > placed.height_64 - border.bottom * subpixels_per_px)
                return error.UnsupportedFlexDescendantFlow;
            prepared[j] = box;
        }
    }
    var result = try w.measure(outer[0..count], opt, scratch, false);
    for (blocks, 0..) |_, i| {
        if (slots[i]) |slot| {
            const box = scratch[slot];
            if (holders[i] and (box.model.exactWidth() != widths[i] or box.height_64 != heights[i] or
                (!blocks[i].parent_assigned_row and !blocks[i].nested_max_row and !blocks[i].fractional_sidebar_member and
                    (box.inline_offset_px64 != 0 or box.y_64 % subpixels_per_px != 0))))
                return error.UnsupportedFlexDescendantFlow;
            if (holders[i] and blocks[i].parent_assigned_row) {
                const parent = blocks[i].admitted_flex_owner orelse return error.UnsupportedFlexDescendantFlow;
                const parent_slot = slots[parent] orelse return error.UnsupportedFlexDescendantFlow;
                const source = ParentOwnedFlex.Source.init(blocks[parent].id, blocks[i].id) catch return error.UnsupportedFlexDescendantFlow;
                const basis = ParentOwnedFlex.Basis.bind(source, widths[parent], widths[i],
                    box.model.content_inset.horizontal() * subpixels_per_px, max_viewport_axis * subpixels_per_px)
                    catch return error.UnsupportedFlexDescendantFlow;
                basis.retain(source, scratch[parent_slot].model.exactWidth(), box.model.exactWidth())
                    catch return error.UnsupportedFlexDescendantFlow;
            }
            prepared[i] = box;
        } else {
            const owner = prepared[detached[i].?];
            const residue = @as(u32, prepared[i].inline_offset_px64) + owner.inline_offset_px64;
            prepared[i].x += owner.x + residue / subpixels_per_px;
            prepared[i].inline_offset_px64 = @intCast(residue % subpixels_per_px);
            prepared[i].y_64 += owner.y_64;
        }
    }
    result.boxes_written = blocks.len;
    result.lines_written = std.math.add(usize, result.lines_written, inner_lines) catch return error.InputLimit;
    return result;
}

pub fn hitAction(boxes: []const Box, x: u32, y: u32) ?u32 {
    for (boxes) |box| {
        if (box.actionable and box.containsVisible(x, y)) return box.id;
    }
    return null;
}

/// Runs the same zero-input measurement checks without holding a full
/// compatibility scratch slab above a separately measured body.
pub fn validateEmptyFlow(opt: Options) LayoutError!void {
    var empty: [0]Prepared = .{};
    _ = try prepareOrdinaryFlexSubtrees(&.{}, opt, &empty, false);
}

pub fn measure(blocks: []const Block, opt: Options) LayoutError!Result {
    var prepared: [max_blocks]Prepared = undefined;
    return prepareOrdinaryFlexSubtrees(blocks, opt, &prepared, false);
}

const DeferredClear = struct { clearer: usize, floating_child: usize };

const Prepared = struct {
    inline_line: ?inline_grid_text.Used = null,
    owned_word_inline_overhang: bool = false,
    fit_content_children: bool = false,
    grid_content_offset_64: u32 = 0,
    deferred_root: ?DeferredClear = null,
    deferred_member: bool = false,
    inline_offset_px64: u6 = 0,
    model: BoxModel,
    x: u32 = 0,
    y_64: u32 = 0,
    height_64: u32,
    line_count: usize = 0,
    owns_children: bool = false,
    flex_inline: ?InlineIntrinsic = null,
    columns: ?multicol.Geometry = null,
    column_lines: ?multicol.Lines = null,
    continuations: ?FragmentSequence = null,
    column_decoration: ?ColumnDecoration = null,
    column_bands: ?ColumnBands = null,
    used_margin: Margins = .{},
    used_before: MarginStrut = .{},
    used_after: MarginStrut = .{},
    propagated_before: bool = false,
    extends_parent: bool = false,
    text_overflow_edge_64: ?u32 = null,
    resolved_percent_padding: ?Insets = null,
    parent: ?usize = null,

    fn lineModel(self: Prepared) BoxModel {
        var model = self.model;
        if (self.columns) |columns| model.content_width = columns.width;
        return model;
    }
};

fn preciseTrackGroup(row: FlexRow, children: []const Block) bool {
    if (children.len != 2 or row.direction != .row or row.wrap_reverse or row.justify != .start or row.alignment == .baseline)
        return false;
    for (children) |child| {
        if (!child.fractional_track_leaf or child.fractional_width == null or child.fractional_width.?.unit != .percent or
            child.kind != .text or child.text.len != 0 or child.flex_row != null or child.grid_item != null or
            child.flex_overflow != .visible or (child.content_height == null and !child.fractional_track_body) or child.relative_height != null or
            child.min_height != null or child.max_height != null or child.min_width != null or
            (child.max_width != null and (child.max_width.? != .percent or child.max_width.?.percent != 100)) or
            child.aspect_ratio != null or child.percent_padding.any() or child.stretch.any() or
            child.intrinsic_width != null or child.box_sizing != .border_box)
            return false;
        const sizing = child.flex_sizing orelse FlexSizing{};
        if (sizing.basis != .auto or sizing.grow != 0 or sizing.shrink != 0 or sizing.order != 0)
            return false;
    }
    return true;
}

fn sourcedFooterOverlap(block: Block) bool {
    const extent = block.owned_initial_block_extent orelse return false;
    return extent.role == .ordinary_footer and extent.preceding_source != null and
        block.margin.top == -1 and block.margin.bottom == 0;
}

fn nestedFlexExactHold(gate: u8, source: u32, parent: u32) error{UnsupportedNestedFlex} {
    if (comptime builtin.os.tag != .freestanding) std.debug.print("Native nested-flex refusal gate={d} source={d} parent={d}\n", .{ gate, source, parent });
    return error.UnsupportedNestedFlex;
}

fn gapRuleOffset(model: BoxModel) GapRuleGeometry.Offset {
    return .{ .inline_64 = model.content_inset.left * subpixels_per_px, .block_64 = model.content_inset.top * subpixels_per_px };
}

fn admitFlexRuleSlots(host: Block, children: []const Block, row: FlexRow, exact: bool) LayoutError!void {
    if (!exact or row.wrap_reverse or (row.direction != .row and row.direction != .column) or
        host.flow_parent != null or host.flex_item or host.replaced_line != null or host.rtl_containing or
        host.fractional_width != null or host.flex_overflow != .visible or children.len > GapRuleGeometry.max_slots)
        return error.UnsupportedGapDecorationGeometry;
    for (children) |child| {
        const sizing = child.flex_sizing orelse FlexSizing{};
        if (child.kind != .text or child.flex_row != null or child.grid_item != null or child.replaced_line != null or
            child.flow_parent != null or child.rtl_containing or child.fractional_width != null or
            !std.meta.eql(child.margin, Margins{}) or !std.meta.eql(child.auto_margin, AutoMargins{}) or
            child.flex_auto_block != null or sizing.order != 0)
            return error.UnsupportedGapDecorationGeometry;
    }
}

fn installFlexRules(stage: *GapRuleGeometry.Stage, model: BoxModel, vertical: bool, lines: GapRuleGeometry.FlexLines, slots: []const GapRuleGeometry.Track, block_height_64: u32) LayoutError!void {
    const size: GapRuleGeometry.Size = .{ .inline_64 = model.exactWidth(), .block_64 = block_height_64 };
    try stage.installFlex(vertical, lines, slots, size, gapRuleOffset(model));
}

fn definiteFlexInline(block: *const Block) ?*const DefiniteFlexInline.Recipe {
    const recipe = block.ordinary_inline_math orelse return null;
    if (recipe.definite_flex) |*flex| return flex;
    return null;
}

noinline fn bindDefiniteFlexInline(block: *const Block, parent: *const Block, model: *const BoxModel, inset: u32) LayoutError!DefiniteFlexInline.Resolved {
    const recipe = definiteFlexInline(block) orelse return error.UnsupportedFractionalWidthScope;
    const outer = parent.flex_row orelse return error.UnsupportedFractionalWidthScope;
    const ordinary = block.ordinary_inline_math.?;
    if (ordinary.width != null or ordinary.minimum != null or ordinary.maximum != null or
        !std.meta.eql(ordinary.margin, @as([4]?OrdinaryInlineMath.Term, @splat(null))) or !std.meta.eql(ordinary.padding, @as([4]?OrdinaryInlineMath.Term, @splat(null))) or
        outer.direction != .row or outer.wrap or outer.wrap_reverse or
        parent.flex_item or parent.intrinsic_width != null or parent.aspect_ratio != null or parent.grid_template != null or parent.columns != null or
        !block.flex_item or block.grid_item != null or block.flow_parent != null or block.flex_row != null or
        block.kind != .text or block.replaced_line != null or block.replaced_block_height_64 != null or block.replaced_column_height_64 != null or
        block.aspect_ratio != null or block.intrinsic_width != null or block.stretch.any() or block.percent_padding.any() or
        block.fractional_width != null or block.relative_width != null or block.content_width != null or block.min_width != null or block.max_width != null or
        block.rtl_containing or block.auto_margin.left or block.auto_margin.right or
        block.margin.left < 0 or block.margin.right < 0 or block.flex_overflow != .visible)
        return error.UnsupportedFractionalWidthScope;
    const sizing = block.flex_sizing orelse FlexSizing{};
    if (sizing.basis != .auto or sizing.order != 0 or
        recipe.sizing != (if (block.box_sizing == .border_box) DefiniteFlexInline.Sizing.border_box else .content_box))
        return error.UnsupportedFractionalWidthScope;
    return recipe.materialize(.{
        .source = .{ .parent = parent.id, .member = block.id },
        .content_inline_64 = model.exactWidth(),
    }, inset * subpixels_per_px) catch return error.UnsupportedFractionalWidthScope;
}

noinline fn writeDefiniteFlexPreferred(block: *const Block, parent: *const Block, parent_model: *const BoxModel, model: *BoxModel) LayoutError!void {
    const owned = try bindDefiniteFlexInline(block, parent, parent_model, model.content_inset.horizontal());
    model.content_width = owned.preferred / subpixels_per_px;
    model.inline_px64 = owned.preferred;
}

fn finishFlex(container: usize, end: usize, blocks: []const Block, prepared: []Prepared, opt: Options) LayoutError!void {
    const start = container + 1;
    if (end - start > max_blocks) return error.InvalidFlex;
    const row = blocks[container].flex_row.?;
    for (blocks[start..end]) |*member| if (definiteFlexInline(member) != null) {
        return finishAdvancedFlex(container, end, blocks, prepared, opt, false);
    };
    if (blocks[container].capped_nested_row) {
        if (row.direction != .row or row.wrap or row.wrap_reverse or row.justify != .space_between or
            row.alignment != .start or end <= start or end - start > 16)
            return nestedFlexExactHold(1, blocks[container].id, 0);
        return finishAdvancedFlex(container, end, blocks, prepared, opt, true);
    }
    if ((blocks[container].nested_max_row and blocks[container].measured_nested_row_inline_64 != null) or
        ((blocks[container].precise_ordinary_row or blocks[container].proven_nav_row) and blocks[container].resolved_inline_basis_64 != null) or
        (blocks[container].measured_detached_flex_inline_64 != null and row.direction == .row))
        return finishAdvancedFlex(container, end, blocks, prepared, opt, true);
    const fractional = blocks[container].fractional_width != null or for (blocks[start..end]) |block| {
        if (block.fractional_width != null) break true;
    } else false;
    if (fractional) {
        if (preciseTrackGroup(row, blocks[start..end]) and prepared[container].model.exactWidth() % subpixels_per_px == 0)
            return finishAdvancedFlex(container, end, blocks, prepared, opt, true);
        // Flexbox's single-item space-between fallback is safe flex-start.
        // Preserve the actual declaration and solve the actual used width.
        const measured_single_text = end == start + 1 and blocks[container].fractional_width == null and
            blocks[start].fractional_width != null and blocks[start].flex_precise_text and !row.wrap;
        if (row.direction != .row or row.wrap_reverse or
            (row.justify != .start and !(measured_single_text and row.justify == .space_between)) or row.alignment == .baseline)
            return error.UnsupportedFractionalWidthScope;
        for (blocks[start..end]) |block| {
            const sizing = block.flex_sizing orelse FlexSizing{};
            if ((block.text.len != 0 and !measured_single_text) or sizing.basis != .auto or sizing.grow != 0 or sizing.shrink != 0 or
                block.min_width != null or block.max_width != null or block.aspect_ratio != null or block.intrinsic_width != null or
                block.percent_padding.any() or block.flex_overflow != .visible)
                return error.UnsupportedFractionalWidthScope;
        }
        return finishAdvancedFlex(container, end, blocks, prepared, opt, true);
    }
    const extended = for (blocks[start..end], prepared[start..end]) |block, item| {
        if (item.flex_inline != null or block.aspect_ratio != null or block.flex_sizing != null or
            block.auto_margin.left or block.auto_margin.right or (block.content_width == null and block.relative_width == null)) break true;
    } else row.direction != .row or row.wrap_reverse or row.align_content != null or row.alignment == .baseline;
    if (extended) return finishAdvancedFlex(container, end, blocks, prepared, opt, false);
    var items: [max_blocks]flex_rows.Item = undefined;
    var slots: [max_blocks]flex_rows.Slot = undefined;
    for (blocks[start..end], prepared[start..end], items[0 .. end - start]) |block, item, *input| {
        input.* = .{
            .width = item.model.content_width + item.model.content_inset.horizontal(),
            .height_64 = item.height_64,
            .auto_height = block.content_height == null,
            .margin_left = @intCast(block.margin.left),
            .margin_right = @intCast(block.margin.right),
            .margin_top = @intCast(block.margin.top),
            .margin_bottom = @intCast(block.margin.bottom),
        };
    }
    const model = prepared[container].model;
    const cross_size_64 = if (model.content_height) |height| height * subpixels_per_px else null;
    var rule_lines: GapRuleGeometry.FlexLines = .{};
    const content_height_64 = flex_rows.placeObserved(items[0 .. end - start], model.content_width, cross_size_64, row, slots[0 .. end - start], if (blocks[container].gap_rule_stage != null) &rule_lines else null) catch |err| {
        if (err == error.UnsupportedFractionalFlexGap and blocks[container].stock_passive_flex_distribution)
            return finishAdvancedFlex(container, end, blocks, prepared, opt, false);
        return err;
    };
    if (blocks[container].gap_rule_stage) |stage| {
        try admitFlexRuleSlots(blocks[container], blocks[start..end], row, true);
        var tracks: [GapRuleGeometry.max_slots]GapRuleGeometry.Track = undefined;
        for (tracks[0 .. end - start], slots[0 .. end - start], items[0 .. end - start]) |*track, slot, item| {
            track.* = .{ .start_64 = slot.x * subpixels_per_px, .size_64 = item.width * subpixels_per_px };
        }
        try installFlexRules(stage, model, false, rule_lines, tracks[0 .. end - start], content_height_64);
    }
    const height_64 = @as(u64, content_height_64) + model.content_inset.vertical() * subpixels_per_px;
    if (height_64 > max_document_height * subpixels_per_px) return error.InputLimit;
    prepared[container].height_64 = @intCast(height_64);
    for (prepared[start..end], slots[0 .. end - start]) |*item, slot| {
        item.x = model.content_inset.left + slot.x;
        item.y_64 = model.content_inset.top * subpixels_per_px + slot.y_64;
        item.height_64 = slot.height_64;
        item.parent = container;
    }
}

fn normalWidth(block: Block, containing: u32, inset: u32) LayoutError!?u32 {
    const width = if (block.relative_width) |percent| try percentageWidth(percent, containing) else block.content_width;
    return try innerSize(width, block.box_sizing, inset);
}

/// Max-content for an intrinsic row containing only inflexible, empty
/// items with definite bases. No child contributes a percentage or an
/// automatic minimum dependent on a yet-unknown container width.
fn fixedFlexMaxContent(container: Block, following: []const Block, opt: Options) LayoutError!u32 {
    const row = container.flex_row orelse return error.UnsupportedIntrinsicInlineSize;
    if (container.intrinsic_width != .max_content or
        (row.direction != .row and row.direction != .row_reverse) or
        container.content_width != null or container.relative_width != null)
        return error.UnsupportedIntrinsicInlineSize;
    var width: u64 = 0;
    var count: usize = 0;
    for (following) |block| {
        if (!block.flex_item) break;
        const item = block.flex_sizing orelse return error.UnsupportedIntrinsicInlineSize;
        if (block.grid_item != null or block.flex_row != null or block.text.len != 0 or block.kind != .text or
            block.relative_width != null or block.intrinsic_width != null or !block.margin.bounded() or
            block.margin.left < 0 or block.margin.right < 0 or
            block.percent_margin.left != 0 or block.percent_margin.right != 0 or
            block.auto_margin.left or block.auto_margin.right or
            item.grow != 0 or item.shrink != 0 or item.basis != .px or
            (block.min_width != null and block.min_width.? != .px) or
            (block.max_width != null and block.max_width.? != .px))
            return error.UnsupportedIntrinsicInlineSize;
        const padding = block.padding orelse Insets.uniform(0);
        const border = block.border_edges orelse Insets.uniform(block.border_width);
        if (!padding.bounded() or !border.bounded()) return error.InvalidMetrics;
        const inset = padding.horizontal() + border.horizontal();
        const is_border_box = block.box_sizing == .border_box;
        const base = if (is_border_box) item.basis.px -| inset else item.basis.px;
        const min = if (block.min_width) |specified| try widthBound(specified, block.box_sizing, 0, inset) else 0;
        const max = if (block.max_width) |specified| try widthBound(specified, block.box_sizing, 0, inset) else max_viewport_axis;
        width += @max(min, @min(max, base)) + @as(u64, inset) +
            @as(u64, @intCast(block.margin.left)) + @as(u64, @intCast(block.margin.right));
        if (count != 0) width += row.column_gap;
        count += 1;
        if (width > max_viewport_axis) return error.UnsupportedIntrinsicInlineSize;
    }
    if (container.box_sizing == .border_box) {
        const padding = container.padding orelse Insets.uniform(opt.padding);
        const border = container.border_edges orelse Insets.uniform(container.border_width);
        if (!padding.bounded() or !border.bounded()) return error.InvalidMetrics;
        width += @as(u64, padding.horizontal()) + border.horizontal();
    }
    if (width > max_viewport_axis) return error.UnsupportedIntrinsicInlineSize;
    return @intCast(width);
}

const FlexCrossMeasurement = struct {
    blocks: []const Block,
    items: []Prepared,
    opt: Options,
    vertical: bool,
    definite_stretch_cross: ?u32,
    alignment: flex_rows.Align,

    fn used(context: @This(), index: usize, main_64: u32, previous: u32) LayoutError!u32 {
        const item = &context.items[index];
        const block = context.blocks[index];
        if (block.aspect_ratio) |ratio| {
            const definite_cross = if (context.vertical)
                block.content_width != null or block.relative_width != null
            else
                item.model.content_height != null;
            if (definite_cross) return previous;
            const edges = item.model.content_inset;
            const main_inset = if (context.vertical) edges.vertical() else edges.horizontal();
            const cross_inset = if (context.vertical) edges.horizontal() else edges.vertical();
            if (main_64 % subpixels_per_px != 0 or main_64 / subpixels_per_px < main_inset)
                return error.UnsupportedAspectRatio;
            const override = (block.flex_sizing orelse FlexSizing{}).alignment_override orelse context.alignment;
            if (override == .stretch and context.definite_stretch_cross != null) {
                const margins = if (context.vertical) block.margin.left + block.margin.right else block.margin.top + block.margin.bottom;
                const cross = context.definite_stretch_cross.? -| (cross_inset + @as(u32, @intCast(margins)));
                const bounded_cross = if (context.vertical) cross else item.model.height_bounds.definite(cross).?;
                return (bounded_cross + cross_inset) * subpixels_per_px;
            }
            const from = main_64 / subpixels_per_px - main_inset;
            const used_cross = if (context.vertical)
                try ratioTransfer(ratio, from, main_inset, cross_inset, block.box_sizing, true, .{})
            else
                try ratioHeight(ratio, from, edges, block.box_sizing, item.model.height_bounds);
            return (used_cross + cross_inset) * subpixels_per_px;
        }
        if (item.flex_inline == null) return previous;
        const inset_64 = item.model.content_inset.horizontal() * subpixels_per_px;
        if (main_64 <= inset_64 or (!block.flex_precise_text and main_64 % subpixels_per_px != 0))
            return error.UnsupportedFractionalFlexGap;
        const width = main_64 - inset_64;
        item.model.content_width = width / subpixels_per_px;
        if (block.owned_flex_word) |word| {
            if (!word.fitsInline(width)) return error.InvalidFlex;
            item.model.inline_px64 = if (width % subpixels_per_px != 0) width else null;
        } else if (block.flex_precise_text and width % subpixels_per_px != 0) {
            item.model.inline_px64 = width;
        }
        var spans = spansFor(block, item.model, context.opt);
        var count: usize = 0;
        while (try spans.next()) |_| count += 1;
        if (block.owned_flex_word != null and count != 1) return error.InvalidFlex;
        item.line_count = count;
        const content_64 = @as(u32, @intCast(count)) * lineHeight64(block, context.opt);
        item.height_64 = try item.model.boxHeight64(content_64);
        return item.height_64;
    }
};

/// Without a measured auto minimum, use the specified suggestion only if
/// every participating hypothetical size fits before distribution. For these
/// non-replaced items auto min cannot exceed authored preferred size, and a
/// grow-side solve cannot observe a lower auto minimum. A true shrink/opaque
/// neighboring member remains on the actual measured-minimum path.
noinline fn ownDefiniteRowNoShrink(container: *const Block, model: *const BoxModel, members: []const Block, prepared: []const Prepared, row: flex_rows.Row) LayoutError!bool {
    if (members.len == 0 or members.len != prepared.len or row.direction != .row or row.wrap)
        return false;
    var total: u64 = @as(u64, @intCast(members.len - 1)) * row.column_gap * subpixels_per_px;
    for (members, prepared) |*member, item| {
        if (definiteFlexInline(member) == null) return false;
        const scaling = member.flex_sizing orelse FlexSizing{};
        if (scaling.grow != 0 or member.text.len != 0) return false;
        const resolved = try bindDefiniteFlexInline(member, container, model, item.model.content_inset.horizontal());
        const trial = try definiteHypothetical(resolved);
        total += @as(u64, trial) + resolved.decoration +
            @as(u64, @intCast(member.margin.left + member.margin.right)) * subpixels_per_px;
    }
    return total <= model.exactWidth();
}

fn definiteHypothetical(resolved: DefiniteFlexInline.Resolved) LayoutError!u32 {
    const limits = resolved.nonReplacedLimits(resolved.preferred) catch return error.UnsupportedFractionalWidthScope;
    return @max(limits.min, @min(limits.max, resolved.preferred));
}

fn finishAdvancedFlex(container: usize, end: usize, blocks: []const Block, prepared: []Prepared, opt: Options, fractional: bool) LayoutError!void {
    const start = container + 1;
    const row = blocks[container].flex_row.?;
    const container_model = prepared[container].model;
    const mixed_inline = for (blocks[start..end]) |*member| {
        if (definiteFlexInline(member) != null) break true;
    } else false;
    const stock_distribution = blocks[container].stock_passive_flex_distribution and !fractional and !mixed_inline;
    const vertical = row.direction == .column or row.direction == .column_reverse;
    const reverse = row.direction == .row_reverse or row.direction == .column_reverse;
    const main_size = if (vertical) container_model.content_height else container_model.content_width;
    const cross_size = if (vertical) container_model.content_width else container_model.content_height;
    const exact_column_cross = vertical and (blocks[container].fit_auto_scroll or blocks[container].measured_detached_flex_inline_64 != null) and
        container_model.inline_px64 != null;
    if (exact_column_cross and (row.wrap_reverse or row.alignment != .stretch))
        return error.UnsupportedFractionalWidthScope;
    const actual_no_shrink = if (mixed_inline)
        try ownDefiniteRowNoShrink(&blocks[container], &container_model, blocks[start..end], prepared[start..end], row)
    else
        false;
    // This ownership scope never guesses missing auto-minimums for a
    // shrinking/mixed side. It does not bypass the actual Flex solver.
    if (mixed_inline and !actual_no_shrink) return error.UnsupportedFractionalWidthScope;
    var inputs: [max_blocks]advanced_flex.Item = undefined;
    var positions: [max_blocks]advanced_flex.Slot = undefined;
    for (blocks[start..end], prepared[start..end], inputs[0 .. end - start]) |block, item, *input| {
        const sizing = block.flex_sizing orelse FlexSizing{};
        if (block.flex_auto_block != null and (!vertical or !blocks[container].fit_auto_scroll or
            row.wrap or row.wrap_reverse or main_size != null or block.auto_margin.left or block.auto_margin.right))
            return error.InvalidFlex;
        const inset = if (vertical) item.model.content_inset.vertical() else item.model.content_inset.horizontal();
        const authored_affine = if (definiteFlexInline(&block) != null)
            try bindDefiniteFlexInline(&block, &blocks[container], &container_model, inset)
        else
            null;
        if (authored_affine) |owned| if (owned.preferred != item.model.exactWidth()) return error.UnsupportedFractionalWidthScope;
        const specified = if (vertical) item.model.content_height else if (fractional or authored_affine != null) null else try normalWidth(block, container_model.content_width, inset);
        const authored_cross: ?u32 = if (block.aspect_ratio == null)
            null
        else if (vertical)
            try normalWidth(block, container_model.content_width, item.model.content_inset.horizontal())
        else
            item.model.content_height;
        const transferred: ?u32 = if (block.aspect_ratio) |ratio| transfer: {
            if (block.text.len != 0 or block.intrinsic_width != null or block.percent_padding.any() or
                fractional or row.wrap or row.wrap_reverse or block.flow_parent != null or block.stretch.any() or
                (vertical and (block.min_width != null or block.max_width != null or
                    ((block.min_height != null or block.max_height != null) and (block.content_height != null or block.relative_height != null)))) or
                (!vertical and authored_cross == null and block.min_height != null))
                return error.UnsupportedAspectRatio;
            const margin = if (vertical) block.margin.left + block.margin.right else block.margin.top + block.margin.bottom;
            const cross_inset = if (vertical) item.model.content_inset.horizontal() else item.model.content_inset.vertical();
            const cross = authored_cross orelse stretch_size: {
                if ((sizing.alignment_override orelse row.alignment) != .stretch or cross_size == null)
                    break :transfer null;
                const size = cross_size.? -| (cross_inset + @as(u32, @intCast(margin)));
                break :stretch_size if (vertical) size else item.model.height_bounds.definite(size).?;
            };
            break :transfer try ratioTransfer(ratio, cross, cross_inset, inset, block.box_sizing, !vertical, .{});
        } else null;
        const natural_height = item.height_64 - item.model.content_inset.vertical() * subpixels_per_px;
        const auto_main = if (block.text.len == 0) @as(u32, 0) else if (vertical) (natural_height + subpixels_per_px - 1) / subpixels_per_px else item.model.content_width;
        if (block.replaced_column_height_64 != null and (!vertical or row.direction != .column or
            row.wrap or row.wrap_reverse or main_size != null or fractional or cross_size == null or
            block.content_width == null or block.content_width.? > cross_size.? or
            (sizing.alignment_override orelse row.alignment) != .center or sizing.basis != .auto or sizing.grow != 0 or
            sizing.shrink != 1 or sizing.order != 0 or block.flex_overflow != .visible or
            block.margin.left != 0 or block.margin.right != 0 or block.auto_margin.left or block.auto_margin.right))
            return error.InvalidFlex;
        const auto_main_64 = if (block.owned_paired_cta_row) |owned|
            owned.block_64
        else if (block.owned_column_flex_text != null)
            natural_height
        else if (block.replaced_column_height_64) |replaced|
            replaced
        else if (!vertical and block.measured_nested_row_inline_64 != null)
            block.measured_nested_row_inline_64.?
        else if (!vertical and block.replaced_line != null)
            block.replaced_line.?.width_64
        else if (!vertical and block.measured_compound_row != null)
            block.measured_compound_row.?.width_64
        else if (vertical and block.flex_flow_height_64 != null)
            block.flex_flow_height_64.?
        else if (item.flex_inline) |inline_sizes|
            inline_sizes.max_64
        else
            auto_main * subpixels_per_px;
        const inner_64 = switch (sizing.basis) {
            .auto => if (authored_affine) |owned|
                owned.preferred
            else if (fractional and (block.content_width != null or block.relative_width != null or block.fractional_width != null))
                item.model.exactWidth()
            else if (specified orelse transferred) |px| px * subpixels_per_px else auto_main_64,
            .content => if (specified == null and transferred != null) transferred.? * subpixels_per_px else auto_main_64,
            .px => |value| (if (block.box_sizing == .border_box) value -| inset else value) * subpixels_per_px,
            .percent => |ratio| if (blocks[container].parent_assigned_row and
                blocks[container].measured_detached_flex_inline_64 != null and !vertical)
                ParentOwnedFlex.percentBasis(container_model.exactWidth(), ratio,
                    if (block.box_sizing == .border_box) inset * subpixels_per_px else 0,
                    max_viewport_axis * subpixels_per_px) catch return error.UnsupportedFlexDescendantFlow
            else if (main_size) |size| basis: {
                const value = try percentageWidth(ratio, size);
                break :basis (if (block.box_sizing == .border_box) value -| inset else value) * subpixels_per_px;
            } else auto_main_64,
        };
        const affine_limits = if (authored_affine) |owned|
            (owned.nonReplacedLimits(owned.preferred) catch return error.UnsupportedFractionalWidthScope)
        else
            null;
        const max_64 = if (affine_limits) |limits| limits.max else if (!vertical and block.max_width != null)
            (try widthBound(block.max_width.?, block.box_sizing, container_model.content_width, inset)) * subpixels_per_px
        else if (vertical and block.aspect_ratio != null and item.model.height_bounds.max != null)
            item.model.height_bounds.max.? * subpixels_per_px
        else
            max_viewport_axis * subpixels_per_px;
        const main_scrollable = block.flex_main_scrollable orelse (block.flex_overflow == .scrollable);
        const min_64 = if (affine_limits) |limits| limits.min else if (!vertical and block.min_width != null)
            (try widthBound(block.min_width.?, block.box_sizing, container_model.content_width, inset)) * subpixels_per_px
        else if (vertical and block.aspect_ratio != null and block.min_height != null)
            item.model.height_bounds.min * subpixels_per_px
        else if (!vertical and block.measured_nested_row_inline_64 != null and !main_scrollable)
            block.measured_owned_min_64 orelse block.measured_nested_row_inline_64.?
        else if (!vertical and block.replaced_line != null and !main_scrollable)
            block.replaced_line.?.width_64
        else if (!vertical and block.measured_compound_row != null and !main_scrollable)
            block.measured_compound_row.?.width_64
        else if (block.owned_paired_cta_row != null and !main_scrollable)
            block.owned_paired_cta_row.?.block_64
        else if (block.owned_column_flex_text != null and !main_scrollable)
            natural_height
        else if (block.replaced_column_height_64 != null and !main_scrollable)
            block.replaced_column_height_64.?
        else if (vertical and block.flex_flow_height_64 != null and !main_scrollable)
            @min(block.flex_flow_height_64.?, max_64)
        else if (vertical and block.owned_flex_word != null and !main_scrollable)
            block.owned_flex_word.?.automaticBlockMinimum(
                if (specified) |px| px * subpixels_per_px else null,
                max_64,
            )
        else if (transferred != null and !main_scrollable)
            @min(max_64, @min(specified orelse max_viewport_axis, transferred.?) * subpixels_per_px)
        else if (item.flex_inline != null and !main_scrollable) minimum: {
            const inline_sizes = item.flex_inline.?;
            // CSS Flexbox §4.5: for this non-replaced/no-aspect-ratio
            // profile, min-content is capped by definite preferred/max width.
            const suggested = if (fractional and block.fractional_width != null)
                @min(inline_sizes.min_64, item.model.exactWidth())
            else if (specified) |px|
                @min(inline_sizes.min_64, px * subpixels_per_px)
            else
                inline_sizes.min_64;
            break :minimum @min(suggested, max_64);
        } else @as(u32, 0);
        const automatic_cross = if (block.aspect_ratio != null)
            authored_cross == null and (!vertical or block.relative_width == null) and
                (vertical or (block.min_height == null and block.max_height == null))
        else if (vertical) block.content_width == null and block.relative_width == null else block.content_height == null;
        const natural_cross = if (block.owned_paired_cta_row) |owned|
            owned.inline_64
        else if (block.owned_column_flex_text != null)
            item.model.exactWidth()
        else if (vertical) (if (automatic_cross and block.text.len == 0) item.model.content_inset.horizontal() else item.model.content_inset.horizontal() + item.model.content_width) * subpixels_per_px else item.height_64;
        const first_baseline: ?u32 = if ((sizing.alignment_override orelse row.alignment) == .baseline) baseline: {
            if (vertical or row.wrap_reverse) return error.InvalidFlex;
            // With no in-flow line box, synthesize the alphabetic baseline
            // from the block-end border edge. Text uses its first real line.
            if (block.text.len == 0) break :baseline natural_cross;
            const font = block.font orelse return error.InvalidFlex;
            const at = font.baseline(item.model.content_inset.top * subpixels_per_px);
            if (at < 0 or (item.flex_inline == null and at > natural_cross)) return error.InvalidFlex;
            break :baseline @intCast(at);
        } else null;
        const m = block.margin;
        const before: u32 = @intCast(if (vertical) m.top else m.left);
        const after: u32 = @intCast(if (vertical) m.bottom else m.right);
        const cross_before: u32 = @intCast(if (vertical) m.left else m.top);
        const cross_after: u32 = @intCast(if (vertical) m.right else m.bottom);
        input.* = .{
            .base = inner_64 + inset * subpixels_per_px,
            .inner_base = inner_64,
            .min_main = min_64 + inset * subpixels_per_px,
            .max_main = @max(min_64, max_64) + inset * subpixels_per_px,
            .cross = natural_cross,
            .cross_auto = automatic_cross,
            .first_baseline = first_baseline,
            .grow = sizing.grow,
            .shrink = sizing.shrink,
            .order = sizing.order,
            .main_before = (if (reverse) after else before) * subpixels_per_px,
            .main_after = (if (reverse) before else after) * subpixels_per_px,
            .auto_main_before = if (vertical)
                (if (block.flex_auto_block) |edges| if (reverse) edges.bottom else edges.top else false)
            else
                (if (reverse) block.auto_margin.right else block.auto_margin.left),
            .auto_main_after = if (vertical)
                (if (block.flex_auto_block) |edges| if (reverse) edges.top else edges.bottom else false)
            else
                (if (reverse) block.auto_margin.left else block.auto_margin.right),
            .cross_before = (if (row.wrap_reverse) cross_after else cross_before) * subpixels_per_px,
            .cross_after = (if (row.wrap_reverse) cross_before else cross_after) * subpixels_per_px,
            .alignment_override = sizing.alignment_override,
        };
    }
    const justify: advanced_flex.ContentAlign = switch (row.justify) {
        .start => if (reverse and row.justify_physical) .end else .start,
        .end => if (reverse and row.justify_physical) .start else .end,
        .center => .center,
        .space_between => .space_between,
        .space_around => .space_around,
        .space_evenly => .space_evenly,
    };
    // The existing paint path can represent forward overhang for inert
    // visible boxes; never infer scrolling, clipping or negative offsets.
    // Column overhang cannot yet paint across later flow siblings in the
    // correct stacking order. Keep that case atomic until it can.
    // The all-text row has shaped one run per exact source child. Permit
    // the same visible forward overhang a normal nowrap inline line uses;
    // never use this path for clipping, reverse/vertical flow, or an
    // unmeasured sibling. It still owes aperture validation after placement.
    const visible_word_overhang = !vertical and !fractional and !mixed_inline and !reverse and
        !row.wrap and !row.wrap_reverse and justify == .start and main_size != null and cross_size != null and
        opt.margin_collapse != null and opt.scroll_y == 0 and !blocks[container].flex_item and
        blocks[container].flow_parent == null and blocks[container].floating == null and
        blocks[container].flex_overflow == .visible and blocks[container].text.len == 0 and
        for (blocks[start..end]) |block| {
            const word = block.owned_flex_word orelse break false;
            const sizing = block.flex_sizing orelse FlexSizing{};
            if (!word.ordinary_stock_serif or word.parent != blocks[container].id or
                word.source != block.id or block.admitted_flex_owner != container or block.floating != null or
                block.auto_margin.left or block.auto_margin.right or sizing.order != 0)
                break false;
        } else true;
    const visible_ratio_overhang = cross_size != null and (!vertical or end == blocks.len) and
        blocks[container].flex_overflow == .visible and
        (for (blocks[start..end]) |block| {
            if (block.aspect_ratio == null or block.flex_overflow != .visible or block.text.len != 0)
                break false;
        } else true);
    // Plain standards-flow rows can paint safe distributed overflow
    // within the frame. Center/end, clipping, reverse flow and overlapping
    // descendants are outside this ordinary painted leaf scope.
    const visible_distributed_overhang = !vertical and !fractional and opt.margin_collapse != null and
        blocks[container].flow_parent == null and !blocks[container].flex_item and blocks[container].flex_overflow == .visible and
        blocks[container].fractional_width == null and main_size != null and cross_size != null and
        !row.wrap and !row.wrap_reverse and !reverse and (justify == .space_between or justify == .space_around or justify == .space_evenly) and
        for (blocks[start..end]) |block| {
            const sizing = block.flex_sizing orelse FlexSizing{};
            if (block.kind != .text or block.flow_parent != null or block.flex_row != null or block.replaced_line != null or
                block.grid_item != null or block.columns != null or block.content_width == null or block.content_height != null or
                block.aspect_ratio != null or block.flex_overflow != .visible or block.relative_width != null or
                sizing.shrink != 0 or sizing.grow != 0 or sizing.basis != .auto or sizing.order != 0)
                break false;
        } else true;
    const measured_children = (blocks[container].precise_ordinary_row or blocks[container].fixed_nested_row) and for (blocks[start..end]) |item| {
        if (item.nested_max_row and item.measured_nested_row_inline_64 != null) break true;
    } else false;
    // Validate every precise replacement, even when another child
    // independently provides a fractional row witness.
    for (blocks[start..end]) |block| {
        if (block.precise_inline_replaced and
            (vertical or block.replaced_line == null or block.text.len != 0 or block.kind != .text or
                (row.justify == .space_between and end - start > 2 and (reverse or row.wrap or row.wrap_reverse))))
            return error.UnsupportedFractionalFlexGap;
    }
    const precise_items = mixed_inline or measured_children or for (blocks[start..end], prepared[start..end]) |block, item| {
        if (block.owned_paired_cta_row != null or block.owned_column_flex_text != null or block.precise_inline_replaced or block.measured_owned_min_64 != null or block.replaced_column_height_64 != null) break true;
        if (block.flex_precise_text) {
            if (vertical or item.flex_inline == null or block.kind != .text) return error.UnsupportedFractionalFlexGap;
            break true;
        }
    } else false;
    var rule_lines: GapRuleGeometry.FlexLines = .{};
    const planned = try advanced_flex.placeMeasuredObserved(inputs[0 .. end - start], .{
        .main = if (fractional or mixed_inline) container_model.exactWidth() else if (main_size) |size| size * subpixels_per_px else null,
        .cross = if (exact_column_cross) container_model.exactWidth() else if (cross_size) |size| size * subpixels_per_px else null,
        .main_gap = (if (vertical) row.row_gap else row.column_gap) * subpixels_per_px,
        .cross_gap = (if (vertical) row.column_gap else row.row_gap) * subpixels_per_px,
        .wrap = row.wrap,
        .reverse = reverse,
        .cross_reverse = row.wrap_reverse,
        .justify = justify,
        .align_content = if (row.align_content) |value| @fromBackingInt(@intCast(@backingInt(value))) else .stretch,
        .align_items = row.alignment,
        .allow_visible_main_overflow = visible_ratio_overhang or visible_word_overhang,
        .allow_distributed_visible_main_overflow = visible_distributed_overhang,
        .stock_passive_distribution = stock_distribution,
    }, positions[0 .. end - start], FlexCrossMeasurement{ .blocks = blocks[start..end], .items = prepared[start..end], .opt = opt, .vertical = vertical, .alignment = row.alignment, .definite_stretch_cross = if (row.wrap) null else cross_size }, FlexCrossMeasurement.used, if (blocks[container].gap_rule_stage != null) &rule_lines else null);
    if (blocks[container].gap_rule_stage) |stage| {
        try admitFlexRuleSlots(blocks[container], blocks[start..end], row, !fractional and !reverse);
        var tracks: [GapRuleGeometry.max_slots]GapRuleGeometry.Track = undefined;
        for (tracks[0 .. end - start], positions[0 .. end - start]) |*track, slot| {
            track.* = .{ .start_64 = slot.main, .size_64 = slot.main_size };
        }
        try installFlexRules(stage, container_model, vertical, rule_lines, tracks[0 .. end - start], if (vertical) planned.main else planned.cross);
    }
    prepared[container].height_64 = (if (vertical) planned.main else planned.cross) + container_model.content_inset.vertical() * subpixels_per_px;
    for (blocks[start..end], prepared[start..end], positions[0 .. end - start]) |block, *item, slot| {
        const width_64 = if (vertical) slot.cross_size else slot.main_size;
        const x_64 = if (block.owned_column_flex_text != null or block.owned_paired_cta_row != null) heading: {
            if (!vertical or width_64 > container_model.exactWidth())
                return error.UnsupportedFlexDescendantFlow;
            const free = container_model.exactWidth() - width_64;
            // Chromium floors the positive fixed-point half remainder here.
            // Keep the shared solver result and verify only this bounded tie
            // can differ before adjusting this certified centered item.
            const floor = free / 2;
            if (slot.cross < floor or slot.cross > floor + free % 2)
                return error.UnsupportedFlexDescendantFlow;
            break :heading floor;
        } else if (vertical) slot.cross else slot.main;
        if (visible_distributed_overhang and @as(u64, x_64) + width_64 > container_model.exactWidth()) {
            const absolute_end = (@as(u64, container_model.x) + container_model.content_inset.left) * subpixels_per_px + x_64 + width_64;
            if (absolute_end > @as(u64, opt.width) * subpixels_per_px)
                return error.UnsupportedFlexOverflow;
        }
        const fractional_box = x_64 % subpixels_per_px != 0 or width_64 % subpixels_per_px != 0;
        if (stock_distribution) {
            // The paint contract is definite, not a general fractional
            // resizing or overflow owner. Validate the solved sizes and
            // that the opaque child stays inside the flow's real aperture.
            const h_64 = if (vertical) slot.main_size else slot.cross_size;
            const y_64 = if (vertical) slot.main else slot.cross;
            const cross_bound = if (vertical) planned.main else planned.cross;
            if (width_64 != (block.content_width orelse return error.UnsupportedFractionalFlexGap) * subpixels_per_px or
                h_64 != (block.content_height orelse return error.UnsupportedFractionalFlexGap) * subpixels_per_px or
                @as(u64, x_64) + width_64 > container_model.exactWidth() or @as(u64, y_64) + h_64 > cross_bound)
                return error.UnsupportedFractionalFlexGap;
        }
        if (block.owned_paired_cta_row == null and block.owned_column_flex_text == null and !fractional and !exact_column_cross and !stock_distribution and fractional_box and (!precise_items or block.kind != .text or
            (block.text.len != 0 and width_64 % subpixels_per_px != 0 and !block.flex_precise_text)))
            return error.UnsupportedFractionalFlexGap;
        const inset = item.model.content_inset.horizontal() * subpixels_per_px;
        if (width_64 < inset) return error.InvalidFlex;
        const used_content_64 = width_64 - inset;
        const used_content_width = used_content_64 / subpixels_per_px;
        if (definiteFlexInline(&block) != null) {
            const owned = try bindDefiniteFlexInline(&block, &blocks[container], &container_model, item.model.content_inset.horizontal());
            if (used_content_64 != try definiteHypothetical(owned)) return error.UnsupportedFractionalWidthScope;
        }
        if (fractional or mixed_inline or block.replaced_column_height_64 != null or ((precise_items or exact_column_cross or stock_distribution) and fractional_box)) {
            item.model.inline_px64 = used_content_64;
            item.inline_offset_px64 = @intCast(x_64 % subpixels_per_px);
        }
        const height = if (vertical) slot.main_size else slot.cross_size;
        if (block.owned_flex_word) |word| {
            if (item.line_count != 1 or !word.fits(used_content_64, height -| item.model.content_inset.vertical() * subpixels_per_px))
                return error.InvalidFlex;
        }
        if (block.owned_paired_cta_row) |paired| {
            if (!vertical or used_content_64 != paired.inline_64 or height != paired.block_64)
                return error.UnsupportedFlexDescendantFlow;
        }
        if (block.owned_column_flex_text != null and (!vertical or
            used_content_64 != (try intrinsicInlineSize(block)).max_64 or item.line_count != 1 or item.height_64 != height))
            return error.UnsupportedFlexDescendantFlow;
        if (block.text.len != 0 and (item.model.content_width != used_content_width or item.height_64 > height))
            return error.InvalidFlex;
        if (block.precise_inline_replaced and
            (used_content_64 != block.replaced_line.?.width_64 or height != block.replaced_line.?.height_64))
            return error.UnsupportedFlexDescendantFlow;
        if (block.measured_compound_row) |compound| {
            if (used_content_64 != compound.width_64 or height != compound.height_64)
                return error.UnsupportedFlexDescendantFlow;
        }
        item.model.content_width = used_content_width;
        item.x = container_model.content_inset.left + x_64 / subpixels_per_px;
        item.y_64 = container_model.content_inset.top * subpixels_per_px + (if (vertical) slot.main else slot.cross);
        item.height_64 = height;
        item.parent = container;
        item.owned_word_inline_overhang = visible_word_overhang and
            @as(u64, x_64) + width_64 > container_model.exactWidth();
    }
}

fn gridHasAutoMinimum(tracks: []const grid.Track) bool {
    for (tracks) |track| if (track == .flex and track.flex.minimum_is_auto) return true;
    return false;
}

/// For a bounded, non-replaced grid item in a single auto-minimum track,
/// contribute its smallest applicable outer size, not its max-content
/// width or the available space in the grid container. A multi-track item
/// crossing a flexible track has a zero automatic minimum (§6.6); reject
/// nonzero explicit/inset contributions until spanning distribution exists.
fn gridAutoMinimumContribution(child: Block, comptime inline_axis: bool, span: usize) LayoutError!u32 {
    const padding = child.padding orelse Insets{};
    const border = child.border_edges orelse Insets.uniform(child.border_width);
    if (!padding.bounded() or !border.bounded()) return error.InvalidMetrics;
    const inset = if (inline_axis) padding.horizontal() + border.horizontal() else padding.vertical() + border.vertical();
    const preferred = if (inline_axis) child.content_width else child.content_height;
    const min_px = if (inline_axis) (if (child.min_width) |bound| switch (bound) {
        .px => |px| px,
        .percent => return error.UnsupportedGridScope,
    } else null) else null;

    if (inline_axis and child.grid_flow_contents.len != 0) {
        // A grid item spanning multiple flexible columns has zero automatic
        // minimum when at least one of those tracks is flexible. The sized
        // column span still must fit its actual min-content to publish.
        if (span != 1) return 0;
        var min_64: u32 = 0;
        var edges: [max_grid_flow_children]u32 = @splat(0);
        for (child.grid_flow_contents, 0..) |member, i| {
            const inherited = if (member.flow_parent) |parent| edges[parent] else 0;
            const pad = member.padding orelse Insets{};
            const border_edge = member.border_edges orelse Insets.uniform(member.border_width);
            const margin = @as(u32, @intCast(member.margin.left + member.margin.right));
            edges[i] = inherited + (pad.horizontal() + border_edge.horizontal() + margin) * subpixels_per_px;
            const need = (try intrinsicInlineSize(member)).min_64 + edges[i];
            min_64 = @max(min_64, need);
        }
        return min_64;
    }
    if (span != 1) {
        if (preferred != null or (min_px orelse 0) != 0 or inset != 0)
            return error.UnsupportedGridScope;
        return 0;
    }

    return gridItemIntrinsicOuter(child, inline_axis, inset, preferred, min_px);
}

/// Shared conversion of a measured/preferred item to the actual outer
/// axis contribution. Track span affects distribution, not box-sizing.
fn gridItemIntrinsicOuter(child: Block, comptime inline_axis: bool, inset: u32, preferred: ?u32, min_px: ?u32) LayoutError!u32 {
    const used_min = if (min_px) |px| try widthBound(.{ .px = px }, child.box_sizing, 0, inset) else null;
    const inner_preferred = try innerSize(preferred, child.box_sizing, inset);
    const inner_64 = if (inner_preferred) |size|
        @max(used_min orelse 0, size) * subpixels_per_px
    else if (used_min) |size|
        size * subpixels_per_px
    else if (inline_axis) blk: {
        // Cyclic % widths behave as auto for the contribution, but cannot
        // be used here until the post-grid minimum clamp is implemented.
        if (child.relative_width != null or child.kind == .control) return error.UnsupportedGridScope;
        break :blk (try intrinsicInlineSize(child)).min_64;
    } else if (child.text.len == 0)
        0
    else
        // The block contribution depends on the already-sized inline axis
        // and its wrapped line count. This branch does not guess a height.
        return error.UnsupportedGridScope;
    return std.math.add(u32, inner_64, inset * subpixels_per_px) catch error.InputLimit;
}

fn resolveGridAutoMinimum(
    tracks: []const grid.Track,
    cells: []const grid.Cell,
    items: []const grid.Item,
    children: []const Block,
    scratch: *[grid.max_tracks]grid.Track,
    comptime inline_axis: bool,
) LayoutError![]const grid.Track {
    if (!gridHasAutoMinimum(tracks)) return tracks;
    for (tracks) |track| if (track == .flex and track.flex.minimum_is_auto and
        (track.flex.minimum != .px_64 or track.flex.minimum.px_64 != 0)) return error.UnsupportedGridScope;
    @memcpy(scratch[0..tracks.len], tracks);
    for (cells, items, children) |cell, item, child| {
        const start = if (inline_axis) cell.column else cell.row;
        const span = if (inline_axis) item.column_span else item.row_span;
        const indices = tracks[start .. start + span];
        if (!gridHasAutoMinimum(indices)) continue;
        const contribution = try gridAutoMinimumContribution(child, inline_axis, span);
        if (span != 1) continue;
        const track = &scratch[start].flex;
        track.minimum = .{ .px_64 = @max(track.minimum.px_64, contribution) };
    }
    for (scratch[0..tracks.len]) |*track| {
        if (track.* == .flex) track.flex.minimum_is_auto = false;
    }
    return scratch[0..tracks.len];
}

fn expandAutoFill(tracks: []const grid.Track, repeat: ?GridTemplate.Repeat, basis: ?u32, gap: u32, out: *[grid.max_tracks]grid.Track) LayoutError!usize {
    return grid.expandAutoRepeat(tracks, repeat, basis, gap, 0, out);
}

const SignedGridAxis = struct { start: ?i32 = null, span: usize = 1 };

fn numericGridLine(line: grid.Line, explicit_count: usize) ?i32 {
    return switch (line) {
        .positive => |n| @as(i32, n) - 1,
        .from_end => |n| @as(i32, @intCast(explicit_count)) + 1 - @as(i32, n),
        else => null,
    };
}

fn resolveGridAxis(start: grid.Line, end: grid.Line, explicit_count: usize) SignedGridAxis {
    const a = numericGridLine(start, explicit_count);
    const b = numericGridLine(end, explicit_count);
    if (a) |pos| {
        if (b) |other| return .{ .start = @min(pos, other), .span = @max(1, @abs(pos - other)) };
        return .{ .start = pos, .span = if (end == .span) end.span else 1 };
    }
    const span = if (start == .span) start.span else if (end == .span) end.span else 1;
    return .{ .start = if (b) |position| position - @as(i32, span) else null, .span = span };
}

const max_grid_flow_children: usize = 16;

fn ownedGridFlowChild(block: Block) bool {
    return block.owned_grid_flow_leaf and plainOwnedFlowChild(block);
}

fn plainOwnedFlowChild(block: Block) bool {
    return block.kind == .text and (block.text.len == 0 or block.font != null) and
        !block.flex_item and block.flex_row == null and block.grid_template == null and block.grid_item == null and
        block.admitted_flex_owner == null and block.grid_flow_contents.len == 0 and !block.owned_grid_flow_root and
        block.fractional_width == null and block.content_width == null and block.relative_width == null and
        block.min_width == null and (block.max_width == null or (block.capped_paragraph_panel and
        block.max_width.? == .px and block.max_width.?.px > 0 and block.allow_nested_leading_margin and
        block.text.len == 0 and block.content_height == null and block.border_edges == null and block.border_width == 0 and
        std.meta.eql(block.padding orelse Insets{}, Insets{}) and block.margin.top == 0 and block.margin.left == 0 and
        block.margin.right == 0)) and block.relative_height == null and
        block.min_height == null and block.max_height == null and block.intrinsic_width == null and block.aspect_ratio == null and
        block.terminal_block_height_64 == null and block.owned_initial_block_extent == null and block.replaced_line == null and block.replaced_block_height_64 == null and
        block.measured_compound_row == null and block.columns == null and block.floating == null and !block.flow_root and
        block.clear_float == .none and !block.stretch.any() and block.resolved_inline_basis_64 == null and
        !block.rtl_containing and !block.percent_padding.any() and std.meta.eql(block.percent_margin, Margins{}) and
        std.meta.eql(block.auto_margin, AutoMargins{}) and block.margin.left >= 0 and block.margin.right >= 0 and
        block.margin.top >= 0 and block.margin.bottom >= 0 and block.margin.bounded() and
        (block.padding orelse Insets{}).bounded() and (block.border_edges orelse Insets.uniform(block.border_width)).bounded() and
        !block.clip_contained_child_overflow and !block.allow_visible_child_overflow and !block.allow_visible_text_overflow;
}

/// Actual continuous formatting inside one already assigned Grid area.
/// The caller supplies owned outer area separately from the child layout.
/// Source input is never changed and this doesn't publish a Grid root.
pub const GridAreaFlow = struct {
    allocator: std.mem.Allocator,
    boxes: []Box,
    lines: []Line,
    result: Result,

    pub fn deinit(f: *GridAreaFlow) void {
        f.allocator.free(f.lines);
        f.allocator.free(f.boxes);
        f.* = undefined;
    }
};

pub const grid_area_flow_child_limit = max_grid_flow_children;

/// Existing exact inline-basis block/MarginFlow/line path, on a bounded
/// clean local child roster. No global capacity changes, root retagging
/// of the page, or reuse of published content/clip geometry.
pub noinline fn settleGridAreaFlow(a: std.mem.Allocator, children: []const Block, width_64: u32, opt: Options) (std.mem.Allocator.Error || LayoutError)!GridAreaFlow {
    if (children.len == 0 or children.len > grid_area_flow_child_limit or width_64 == 0 or ceilPx(width_64) > max_viewport_axis)
        return error.UnsupportedGridScope;
    for (children, 0..) |block, i| {
        if (!ownedGridFlowChild(block) or block.gap_rule_stage != null or block.fit_auto_scroll or
            block.grid_owner != null or block.owned_auto_column_gap != null or block.tab_role != .none or
            block.signed_tabs != null or block.clipped_initial_indent != null or block.inline_grid_line != null or
            block.owned_grid_nested_content != null or block.grid_card_text != null or block.ordered_grid_picture != null or
            block.ordinary_inline_math != null or block.text.len > max_text_bytes)
            return error.UnsupportedGridScope;
        if (block.flow_parent) |p| if (p >= i) return error.UnsupportedGridScope;
    }
    const scratch = try a.alloc(Prepared, children.len);
    defer a.free(scratch);
    const own = try gridAreaOptions(width_64, opt);
    // Real ordinary formatter: width-dependent text and collapsing edges
    // soundly rerun rather than filling rows with measured prior heights.
    const result = try measureIntoAtGridBasis(children, own, scratch, false, width_64);
    if (result.visible_child_overflow_end_64 != null or result.boxes_written != children.len)
        return error.UnsupportedGridScope;
    const boxes = try a.alloc(Box, result.boxes_written);
    errdefer a.free(boxes);
    const lines = try a.alloc(Line, result.lines_written);
    errdefer a.free(lines);
    const emitted = try emitPreparedLayout(children, own, boxes, lines, 0, null, scratch, result);
    return .{ .allocator = a, .boxes = boxes, .lines = lines, .result = emitted };
}

fn ownedGridFlowLayout(children: []const Block, width_64: u32, opt: Options, scratch: []Prepared) LayoutError!Result {
    if (children.len == 0 or children.len > max_grid_flow_children or width_64 == 0 or ceilPx(width_64) > max_viewport_axis)
        return error.UnsupportedGridScope;
    const own = try gridAreaOptions(width_64, opt);
    return measureIntoAtGridBasis(children, own, scratch, false, width_64);
}

fn gridAreaOptions(width_64: u32, opt: Options) LayoutError!Options {
    if (width_64 == 0 or ceilPx(width_64) > max_viewport_axis) return error.UnsupportedGridScope;
    var own = opt;
    own.width = ceilPx(width_64);
    // Every textual member owns trusted glyph metrics; the fallback test
    // cell width must not reject a narrower real measured line.
    own.cell_width = @min(own.cell_width, own.width);
    own.outer = 0;
    own.padding = 0;
    own.gap = 0;
    own.scroll_y = 0;
    own.containing_height = null;
    // Like any Grid item, edges of the in-flow block formatting context
    // cannot collapse through the item into the Grid track.
    own.margin_collapse = .{ .before = false, .after = false };
    return own;
}

/// Measure each direct member as its own ordinary block flow, then place
/// its measured border-box as a true flex item. No flex-item margin ever
/// participates in ordinary sibling collapse. The flex solver retains
/// source slots, including equal-order ties, while placing them visually.
fn orderedGridColumnLayout(children: []const Block, width_64: u32, used_height_64: ?u32, opt: Options, scratch: []Prepared) LayoutError!Result {
    if (children.len == 0 or children.len > max_grid_flow_children) return error.UnsupportedGridScope;
    var clean: [max_grid_flow_children]Block = undefined;
    var direct: [max_grid_flow_children]usize = undefined;
    var direct_count: usize = 0;
    var direct_slot: [max_grid_flow_children]?usize = @splat(null);
    for (children, clean[0..children.len], 0..) |child, *block, i| {
        if (child.margin.left != 0 or child.margin.right != 0 or
            child.owned_grid_margin_after_64 != 0 or child.owned_grid_column)
            return error.UnsupportedGridScope;
        block.* = child;
        if (child.flow_parent) |up| {
            if (up >= i or !children[up].ordered_grid_summary or direct_slot[up] == null or
                child.owned_grid_column_order != null or child.ordered_grid_summary or child.ordered_grid_picture != null)
                return error.UnsupportedGridScope;
        } else {
            if (child.owned_grid_column_order == null) return error.UnsupportedGridScope;
            direct[direct_count] = i;
            direct_slot[i] = direct_count;
            direct_count += 1;
            block.margin.top = 0;
            block.margin.bottom = 0;
            if (child.ordered_grid_summary) {
                if (child.text.len != 0 or child.ordered_grid_picture != null or child.content_height != null)
                    return error.UnsupportedGridScope;
                // A flex item establishes an independent formatting
                // context. Keep paragraph siblings' adjoining struts, but
                // never collapse a paragraph margin through the flex item.
                block.flow_root = true;
            }
        }
    }
    if (direct_count == 0) return error.UnsupportedGridScope;
    var result = try ownedGridFlowLayout(clean[0..children.len], width_64, opt, scratch);
    if (result.visible_child_overflow_end_64 != null) return error.UnsupportedGridScope;
    var inputs: [max_grid_flow_children]advanced_flex.Item = undefined;
    var slots: [max_grid_flow_children]advanced_flex.Slot = undefined;
    var natural_64: u64 = 0;
    for (direct[0..direct_count], inputs[0..direct_count]) |i, *input| {
        const child = children[i];
        const box = scratch[i];
        if (box.x != 0 or box.inline_offset_px64 != 0 or
            box.model.exactWidth() + box.model.content_inset.horizontal() * subpixels_per_px != width_64)
            return error.UnsupportedGridScope;
        const before: u32 = @as(u32, @intCast(child.margin.top)) * subpixels_per_px;
        const after: u32 = @as(u32, @intCast(child.margin.bottom)) * subpixels_per_px;
        natural_64 += @as(u64, box.height_64) + before + after;
        input.* = .{
            .base = box.height_64,
            .inner_base = box.height_64 - box.model.content_inset.vertical() * subpixels_per_px,
            .min_main = box.height_64,
            .max_main = box.height_64,
            .cross = width_64,
            .cross_auto = true,
            .grow = 0,
            .shrink = 1,
            .order = child.owned_grid_column_order.?,
            .main_before = before,
            .main_after = after,
            .cross_before = 0,
            .cross_after = 0,
            .alignment_override = null,
        };
    }
    if (natural_64 > max_document_height * subpixels_per_px or
        (used_height_64 != null and used_height_64.? < natural_64))
        return error.UnsupportedGridScope;
    const used = try advanced_flex.place(inputs[0..direct_count], .{
        .main = used_height_64,
        .cross = width_64,
    }, slots[0..direct_count]);
    if (used.main != (used_height_64 orelse @as(u32, @intCast(natural_64))) or used.cross != width_64)
        return error.UnsupportedGridScope;
    for (children, 0..) |child, i| {
        const up = child.flow_parent orelse continue;
        const box = &scratch[i];
        const old = scratch[up];
        const slot = slots[direct_slot[up].?];
        const offset = std.math.sub(u32, box.y_64, old.y_64) catch return error.UnsupportedGridScope;
        if (offset + box.height_64 > old.height_64 or slot.main + offset + box.height_64 > used.main)
            return error.UnsupportedGridScope;
        box.y_64 = slot.main + offset;
    }
    for (direct[0..direct_count], slots[0..direct_count]) |i, slot| {
        const box = &scratch[i];
        if (slot.main_size != box.height_64 or slot.cross != 0 or slot.cross_size != width_64 or
            slot.main + slot.main_size > used.main)
            return error.UnsupportedGridScope;
        box.y_64 = slot.main;
    }
    result.document_height = ceilPx(used.main);
    result.document_height_64 = if (used.main % subpixels_per_px != 0) used.main else null;
    return result;
}

fn ownedGridFlowContribution(children: []const Block, width_64: u32, opt: Options, column: bool) LayoutError!u32 {
    var scratch: [max_blocks]Prepared = undefined;
    const reflow = if (column)
        try orderedGridColumnLayout(children, width_64, null, opt, &scratch)
    else
        try ownedGridFlowLayout(children, width_64, opt, &scratch);
    if (reflow.visible_child_overflow_end_64 != null) return error.UnsupportedGridScope;
    return reflow.document_height_64 orelse reflow.document_height * subpixels_per_px;
}

// The larger layout solver remains disallowed. This separates the genuine
// global owner maps and partition backing from the per-context descendant
// and track guards. No geometry or grid witnesses are synthesized.
const OwnedGridScratch = struct {
    owners: []?usize,
    outer_for: []?usize,
    inner_for: []?usize,
    outer: []Block,
    inner: []Block,
    prepared: []Prepared,

    fn checkedBytes(count: usize) LayoutError!usize {
        const stride = 3 * @sizeOf(?usize) + 2 * @sizeOf(Block) + @sizeOf(Prepared);
        const bytes = std.math.mul(usize, count, stride) catch return error.InputLimit;
        if (bytes > max_blocks * stride) return error.UnsupportedGridScope;
        return bytes;
    }
};

noinline fn prepareOwnedGridFlowCounted(a: std.mem.Allocator, blocks: []const Block, opt: Options, prepared: []Prepared) (std.mem.Allocator.Error || LayoutError)!Result {
    if (opt.margin_collapse == null) return error.UnsupportedGridScope;
    const count = blocks.len;
    _ = try OwnedGridScratch.checkedBytes(count);
    const maps = try a.alloc(?usize, count * 3);
    defer a.free(maps);
    const projected = try a.alloc(Block, count * 2);
    defer a.free(projected);
    const measured = try a.alloc(Prepared, count);
    defer a.free(measured);
    return prepareOwnedGridFlowOnScratch(blocks, opt, prepared, .{
        .owners = maps[0..count],
        .outer_for = maps[count..][0..count],
        .inner_for = maps[count * 2 ..],
        .outer = projected[0..count],
        .inner = projected[count..],
        .prepared = measured,
    });
}

noinline fn prepareOwnedGridFlowStack(blocks: []const Block, opt: Options, prepared: []Prepared, witnesses: bool) LayoutError!Result {
    if (witnesses or opt.margin_collapse == null or blocks.len > max_blocks)
        return error.UnsupportedGridScope;
    var owners: [max_blocks]?usize = undefined;
    var outer_for: [max_blocks]?usize = undefined;
    var inner_for: [max_blocks]?usize = undefined;
    var outer: [max_blocks]Block = undefined;
    var inner: [max_blocks]Block = undefined;
    var measured: [max_blocks]Prepared = undefined;
    return prepareOwnedGridFlowOnScratch(blocks, opt, prepared, .{
        .owners = &owners,
        .outer_for = &outer_for,
        .inner_for = &inner_for,
        .outer = &outer,
        .inner = &inner,
        .prepared = &measured,
    });
}

noinline fn prepareOwnedGridFlowOnScratch(blocks: []const Block, opt: Options, prepared: []Prepared, workspace: OwnedGridScratch) LayoutError!Result {
    const count = blocks.len;
    const owned_by = workspace.owners[0..count];
    const outer = workspace.outer[0..count];
    const inner = workspace.inner[0..count];
    const outer_for = workspace.outer_for[0..count];
    const inner_for = workspace.inner_for[0..count];
    const scratch = workspace.prepared[0..count];
    @memset(owned_by, null);
    @memset(outer_for, null);
    @memset(inner_for, null);
    for (blocks, 0..) |block, i| {
        if (block.flow_parent) |parent| {
            if (parent >= i) return error.UnsupportedGridScope;
            owned_by[i] = if (blocks[parent].owned_grid_flow_root) parent else owned_by[parent];
        }
        if ((owned_by[i] != null and (!ownedGridFlowChild(block) or
            ((blocks[owned_by[i].?].owned_grid_column and block.flow_parent == owned_by[i]) !=
                (block.owned_grid_column_order != null)))) or
            (owned_by[i] == null and block.owned_grid_flow_leaf))
            return error.UnsupportedGridScope;
    }
    var outer_count: usize = 0;
    var inner_count: usize = 0;
    var roots: usize = 0;
    for (blocks, 0..) |block, i| {
        if (owned_by[i] != null) continue;
        outer_for[i] = outer_count;
        var next = block;
        if (block.flow_parent) |parent| next.flow_parent = outer_for[parent] orelse return error.UnsupportedGridScope;
        if (block.admitted_flex_owner) |parent| {
            if (parent >= i) return error.UnsupportedGridScope;
            next.admitted_flex_owner = outer_for[parent] orelse return error.UnsupportedGridScope;
        }
        if (block.grid_owner) |parent| {
            if (parent >= i) return error.UnsupportedGridScope;
            next.grid_owner = outer_for[parent] orelse return error.UnsupportedGridScope;
        }
        if (block.owned_grid_flow_root) {
            const subgrid_owner = if (block.grid_owner) |parent| blocks[parent].centered_independent_subgrid_child else false;
            if (roots == 8 or block.grid_item == null or !block.flex_item or block.flow_parent != null or
                block.kind != .text or block.text.len != 0 or (block.content_height != null or block.relative_height != null or block.min_height != null or block.max_height != null) or block.content_width != null or
                block.relative_width != null or block.fractional_width != null or block.min_width != null or block.max_width != null or
                block.intrinsic_width != null or block.aspect_ratio != null or block.grid_template != null or block.flex_row != null or
                block.columns != null or block.percent_padding.any() or block.stretch.any() or block.rtl_containing or
                (block.grid_inline_self != null and block.grid_inline_self != .stretch) or
                (block.grid_block_self != null and block.grid_block_self != .stretch) or
                (!subgrid_owner and !std.meta.eql(block.padding orelse Insets{}, Insets{})) or block.border_width != 0 or block.border_edges != null)
                return error.UnsupportedGridScope;
            roots += 1;
            const first = inner_count;
            for (blocks[i + 1 ..], i + 1..) |child, j| {
                if (owned_by[j] != i) continue;
                if (inner_count - first == max_grid_flow_children) return error.UnsupportedGridScope;
                var copy = child;
                const from = child.flow_parent.?;
                copy.flow_parent = if (from == i) null else (inner_for[from] orelse return error.UnsupportedGridScope) - first;
                copy.precise_ordinary_text = true;
                inner_for[j] = inner_count;
                inner[inner_count] = copy;
                inner_count += 1;
            }
            if (inner_count == first) return error.UnsupportedGridScope;
            next.owned_grid_flow_root = false;
            next.grid_flow_contents = inner[first..inner_count];
        }
        outer[outer_count] = next;
        outer_count += 1;
    }
    var result = try prepareOrdinaryFlexSubtrees(outer[0..outer_count], opt, scratch, false);
    for (blocks, 0..) |_, i| if (outer_for[i]) |slot| {
        prepared[i] = scratch[slot];
    };
    for (blocks, 0..) |host, i| {
        if (!host.owned_grid_flow_root) continue;
        const slot = outer_for[i].?;
        const contents = outer[slot].grid_flow_contents;
        const parent = prepared[i];
        const reflow = if (host.owned_grid_column)
            try orderedGridColumnLayout(contents, parent.model.exactWidth(), parent.height_64, opt, scratch)
        else
            try ownedGridFlowLayout(contents, parent.model.exactWidth(), opt, scratch);
        const height = reflow.document_height_64 orelse reflow.document_height * subpixels_per_px;
        if (@as(u64, height) + parent.model.content_inset.vertical() * subpixels_per_px > parent.height_64 or reflow.visible_child_overflow_end_64 != null)
            return error.UnsupportedGridScope;
        result.lines_written = std.math.add(usize, result.lines_written, reflow.lines_written) catch return error.InputLimit;
        var used: usize = 0;
        for (blocks[i + 1 ..], i + 1..) |_, j| {
            if (owned_by[j] != i) continue;
            var item = scratch[used];
            used += 1;
            const res = @as(u32, item.inline_offset_px64) + parent.inline_offset_px64;
            item.x += parent.x + parent.model.content_inset.left + res / subpixels_per_px;
            item.inline_offset_px64 = @intCast(res % subpixels_per_px);
            var source: ?usize = j;
            var start: u32 = 0;
            while (source) |at| : (source = blocks[at].flow_parent) {
                if (at == i) break;
                if (blocks[at].signed_tabs) |signed| start += signed.left;
            }
            item.x = std.math.sub(u32, item.x, start) catch return error.UnsupportedGridScope;
            item.y_64 += parent.y_64 + parent.model.content_inset.top * subpixels_per_px;
            if (@as(u64, item.x) * subpixels_per_px + item.inline_offset_px64 + item.model.exactWidth() +
                item.model.content_inset.horizontal() * subpixels_per_px > @as(u64, opt.width) * subpixels_per_px or
                @as(u64, item.y_64) + item.height_64 > max_document_height * subpixels_per_px)
                return error.UnsupportedGridScope;
            prepared[j] = item;
        }
    }
    result.boxes_written = blocks.len;
    return result;
}

const LeadingGridTracks = struct { rows: usize = 0, columns: usize = 0 };

/// Signed CSS lines read the original, expanded number of explicit
/// tracks, not the eventual compacted visual track count.
fn canonicalGridItems(children: []const Block, row_explicit: usize, col_explicit: usize, items: []grid.Item) LayoutError!LeadingGridTracks {
    if (children.len > grid.max_items or children.len != items.len) return error.Capacity;
    const SignedItem = struct { row: SignedGridAxis, column: SignedGridAxis };
    var signed: [grid.max_items]SignedItem = undefined;
    var leading: LeadingGridTracks = .{};
    for (children, signed[0..children.len]) |child, *pair| {
        const item = child.grid_item orelse return error.UnsupportedGridScope;
        if (item.authored) |authored| {
            pair.* = .{
                .row = resolveGridAxis(authored.row_start, authored.row_end, row_explicit),
                .column = resolveGridAxis(authored.column_start, authored.column_end, col_explicit),
            };
        } else {
            if ((item.row_start orelse 0) >= grid.max_tracks or (item.column_start orelse 0) >= grid.max_tracks)
                return error.ImplicitTrackRequired;
            pair.* = .{
                .row = .{ .start = if (item.row_start) |start| @intCast(start) else null, .span = item.row_span },
                .column = .{ .start = if (item.column_start) |start| @intCast(start) else null, .span = item.column_span },
            };
        }
        if (pair.row.start) |slot| if (slot < 0) {
            leading.rows = @max(leading.rows, @abs(slot));
        };
        if (pair.column.start) |slot| if (slot < 0) {
            leading.columns = @max(leading.columns, @abs(slot));
        };
    }
    if (leading.rows + row_explicit > grid.max_tracks or leading.columns + col_explicit > grid.max_tracks) return error.Capacity;
    for (signed[0..children.len], items) |pair, *item| {
        item.* = .{
            .row_start = if (pair.row.start) |slot| @intCast(slot + @as(i32, @intCast(leading.rows))) else null,
            .column_start = if (pair.column.start) |slot| @intCast(slot + @as(i32, @intCast(leading.columns))) else null,
            .row_span = pair.row.span,
            .column_span = pair.column.span,
        };
    }
    return leading;
}

fn prependGridTracks(out: *[grid.max_tracks]grid.Track, count: usize, leading: usize, pattern: []const grid.Track) void {
    if (leading == 0) return;
    std.mem.copyBackwards(grid.Track, out[leading..][0..count], out[0..count]);
    for (out[0..leading], 0..) |*track, i| {
        // An implicit track immediately before the first explicit line
        // receives the *last* declared pattern value.
        track.* = if (pattern.len == 0) .auto else pattern[pattern.len - 1 - ((leading - 1 - i) % pattern.len)];
    }
}

fn compactAutoFit(tracks: []grid.Track, repeat: ?GridTemplate.Repeat, stored_len: usize, explicit_count: usize, leading: usize, cells: []grid.Cell, items: []const grid.Item, comptime inline_axis: bool) []grid.Track {
    const spec = repeat orelse return tracks;
    if (!spec.collapse) return tracks;
    const first = leading + spec.start;
    const repeated_count = explicit_count - (stored_len - spec.len);
    var collapsed: [grid.max_tracks]bool = @splat(false);
    @memset(collapsed[first..][0..repeated_count], true);
    for (cells, items) |cell, item| {
        const from = if (inline_axis) cell.column else cell.row;
        const span = if (inline_axis) item.column_span else item.row_span;
        @memset(collapsed[from..][0..span], false);
    }
    var offset: [grid.max_tracks]usize = undefined;
    var count: usize = 0;
    for (tracks, 0..) |track, i| {
        offset[i] = count;
        if (collapsed[i]) continue;
        tracks[count] = track;
        count += 1;
    }
    for (cells) |*cell| {
        if (inline_axis) cell.column = offset[cell.column] else cell.row = offset[cell.row];
    }
    return tracks[0..count];
}

fn extendGridTracks(out: *[grid.max_tracks]grid.Track, explicit: usize, count: usize, pattern: []const grid.Track) void {
    for (out[explicit..count], 0..) |*track, i| track.* = if (pattern.len == 0) .auto else pattern[i % pattern.len];
}

/// Solve nonspanning auto-track base sizes and the final equal stretch
/// share for definite free space. Any intrinsic contribution not proved by
/// the ordinary leaf model remains outside this track profile.
fn definiteEndSnapshotLeaf(block: Block) bool {
    return block.grid_inline_self == .end and block.kind == .text and block.text.len == 0 and block.font == null and
        block.content_width != null and block.content_height != null and block.fractional_width == null and
        block.relative_width == null and block.relative_height == null and block.intrinsic_width == null and
        block.grid_template == null and block.flex_row == null and block.replaced_line == null and
        block.aspect_ratio == null and block.min_width == null and block.max_width == null and
        !block.rtl_containing and !block.percent_padding.any() and !block.stretch.any() and
        std.meta.eql(block.margin, Margins{}) and std.meta.eql(block.auto_margin, AutoMargins{});
}

fn fractionalGridPaintLeaf(child: Block) bool {
    return child.grid_fractional_paint_leaf and child.kind == .text and child.text.len == 0 and
        child.font == null and child.grid_template == null and child.flex_row == null and child.columns == null and
        child.inline_grid_line == null and child.replaced_line == null and child.floating == null and
        (child.grid_inline_self == null or child.grid_inline_self == .stretch) and
        child.content_width == null and child.intrinsic_width == null and child.relative_width == null and
        child.fractional_width == null and child.relative_height == null and child.aspect_ratio == null and
        child.min_width == null and child.max_width == null and !child.stretch.any() and
        !child.rtl_containing and std.meta.eql(child.margin, Margins{}) and
        std.meta.eql(child.percent_margin, @TypeOf(child.percent_margin){}) and
        std.meta.eql(child.padding orelse Insets{}, Insets{}) and !child.percent_padding.any() and
        child.border_width == 0 and child.border_edges == null and !child.auto_margin.left and !child.auto_margin.right;
}

fn completeDirectGridBand(block: Block) bool {
    if (!block.grid_direct_inline_band or !block.flex_item or block.grid_item == null or block.flow_parent != null or
        block.grid_card_text != .start or block.inline_metric_runs.len != 1 or block.white_space != .normal)
        return false;
    const run = block.inline_metric_runs[0];
    return run.start == 0 and run.end == block.text.len and run.raise_64 == 0 and run.advances_64.len == block.text.len;
}

fn provedGridCardText(child: Block) bool {
    return child.grid_card_text != null and child.kind == .text and child.text.len != 0 and child.font != null and
        child.flex_item and child.grid_item != null and child.flex_row == null and child.grid_template == null and
        child.grid_flow_contents.len == 0 and child.columns == null and child.flow_parent == null and
        child.content_width == null and child.relative_width == null and child.fractional_width == null and
        child.intrinsic_width == null and child.min_width == null and child.max_width == null and
        child.content_height == null and child.relative_height == null and child.min_height == null and child.max_height == null and
        child.aspect_ratio == null and child.replaced_line == null and child.replaced_block_height_64 == null and
        !child.forced_break and child.floating == null and child.clear_float == .none and !child.flow_root and
        !child.rtl_containing and !child.percent_padding.any() and !child.stretch.any() and
        child.border_width == 0 and child.border_edges == null and std.meta.eql(child.auto_margin, AutoMargins{}) and
        std.meta.eql(child.margin, Margins{}) and std.meta.eql(child.percent_margin, Margins{}) and
        (child.inline_metric_runs.len == 0 or completeDirectGridBand(child)) and !child.allow_visible_text_overflow;
}

/// Plain measured, non-action, no-wrap line. Its intrinsic advances are
/// independent of opacity and must come from the existing text owner.
fn measuredGridEndText(child: Block) bool {
    return child.grid_end_text_paint != null and child.grid_item != null and child.flex_item and
        child.text.len != 0 and child.font != null and child.font.?.valid() and child.white_space == .nowrap and
        child.kind == .text and !child.owned_intrinsic_action and !child.disabled and
        (child.grid_inline_self == null or child.grid_inline_self == .start or child.grid_inline_self == .end) and
        (child.grid_block_self == null or child.grid_block_self == .stretch) and
        !child.rtl_containing and !child.forced_break and child.overflow_wrap == .normal and
        child.grid_template == null and child.flex_row == null and child.columns == null and
        child.flow_parent == null and !child.flow_root and child.grid_flow_contents.len == 0 and
        child.inline_metric_runs.len == 0 and child.grid_card_text == null and
        child.grid_replaced_flex == null and child.replaced_line == null and child.inline_grid_line == null and
        child.clipped_initial_indent == null and child.replaced_block_height_64 == null and
        child.floating == null and child.clear_float == .none and child.content_width == null and
        child.relative_width == null and child.fractional_width == null and child.intrinsic_width == null and
        child.min_width == null and child.max_width == null and child.aspect_ratio == null and !child.stretch.any() and
        child.content_height == null and child.relative_height == null and child.min_height == null and child.max_height == null and
        !child.percent_padding.any() and child.border_width == 0 and child.border_edges == null and
        std.meta.eql(child.margin, Margins{}) and std.meta.eql(child.auto_margin, AutoMargins{}) and
        std.meta.eql(child.percent_margin, Margins{}) and std.meta.eql(child.padding orelse Insets{}, Insets{});
}

fn gridNaturalBlockContribution(child: Block, width_64: u32, opt: Options) LayoutError!u32 {
    const independent_end = measuredGridEndText(child);
    if (width_64 == 0 or (width_64 % subpixels_per_px != 0 and !provedGridCardText(child) and !independent_end) or
        (independent_end and width_64 < subpixels_per_px))
        return error.UnsupportedFractionalTrack;
    var local = opt;
    local.width = width_64 / subpixels_per_px;
    local.containing_height = null;
    local.outer = 0;
    local.padding = 0;
    local.gap = 0;
    var fit = try modelFor(local, child);
    if (child.grid_card_text != null) {
        const edges = fit.content_inset.horizontal() * subpixels_per_px;
        if (!provedGridCardText(child) or width_64 <= edges) return error.UnsupportedOwnedGridCard;
        fit.inline_px64 = width_64 - edges;
        local.cell_width = @min(local.cell_width, @max(@as(u32, 1), fit.content_width));
    } else if (independent_end) {
        const intrinsic = try intrinsicInlineSize(child);
        _ = try grid_end_text.offset(width_64, intrinsic.min_64, intrinsic.max_64);
        fit.inline_px64 = width_64;
        local.cell_width = @min(local.cell_width, local.width);
    }
    var lines = spansFor(child, fit, local);
    var height: u32 = 0;
    while (try lines.next()) |span| {
        height = std.math.add(u32, height, spanExtent(child, span, local).height()) catch return error.InputLimit;
    }
    if (child.grid_heading_margin_after_64 != 0 and !child.grid_direct_heading) return error.UnsupportedOwnedGridCard;
    const natural = try fit.boxHeight64(height);
    return std.math.add(u32, natural, child.grid_heading_margin_after_64) catch error.InputLimit;
}

fn gridAreaInlineWidth(slots: []const grid.Slice, col: usize, span: usize) u32 {
    const last = slots[col + span - 1];
    return last.offset - slots[col].offset + last.size;
}

/// Narrow intrinsic row solver: horizontal, definite measured item
/// contributions and min-content/auto/fixed rows, never flex maxima.
/// Track increases for equally spanning items are collected before any
/// write, so source order cannot change the shared row allocation.
fn solveMeasuredMinContentRows(tracks: []grid.Track, available: ?u32, gap: u32, stretch: bool, cells: []const grid.Cell, items: []const grid.Item, children: []const Block, columns: []const grid.Slice, opt: Options) LayoutError!void {
    if (tracks.len == 0 or tracks.len > grid.max_tracks or children.len > grid.max_items or
        cells.len != children.len or items.len != children.len) return error.UnsupportedGridScope;
    const Kind = enum { fixed, min, auto };
    var kind: [grid.max_tracks]Kind = @splat(.fixed);
    var sizes: [grid.max_tracks]u32 = @splat(0);
    var auto_count: u32 = 0;
    for (tracks, 0..) |track, i| switch (track) {
        .fixed => |v| {
            if (v != .px_64) return error.UnsupportedGridScope;
            sizes[i] = v.px_64;
        },
        .min_content => kind[i] = .min,
        .auto => {
            kind[i] = .auto;
            auto_count += 1;
        },
        else => return error.UnsupportedGridScope,
    };
    var contributions: [grid.max_items]u32 = @splat(0);
    var max_span: usize = 1;
    for (cells, items, children, 0..) |cell, item, child, i| {
        if (item.row_span > 4 or cell.row + item.row_span > tracks.len)
            return error.UnsupportedGridScope;
        const intrinsic = for (kind[cell.row .. cell.row + item.row_span]) |k| {
            if (k != .fixed) break true;
        } else false;
        if (!intrinsic) continue;
        if (child.aspect_ratio != null or child.relative_height != null or child.stretch.any() or
            child.min_height != null or child.max_height != null or child.percent_padding.any() or
            child.fractional_width != null or child.intrinsic_width != null or child.rtl_containing or
            child.grid_template != null or child.flex_row != null or child.columns != null or
            child.inline_grid_line != null or child.replaced_line != null or child.clipped_initial_indent != null or
            child.margin.top != 0 or child.margin.bottom != 0 or
            child.percent_margin.top != 0 or child.percent_margin.bottom != 0 or
            (child.content_height == null and !child.grid_intrinsic_row_leaf and child.grid_flow_contents.len == 0 and child.grid_replaced_flex == null))
            return error.UnsupportedGridScope;
        contributions[i] = if (child.grid_flow_contents.len != 0)
            try ownedGridFlowContribution(child.grid_flow_contents, gridAreaInlineWidth(columns, cell.column, item.column_span), opt, child.owned_grid_column)
        else if (child.grid_replaced_flex) |stage|
            (stage.measure(gridAreaInlineWidth(columns, cell.column, item.column_span)) catch return error.UnsupportedGridScope).natural_block_64
        else if (child.content_height == null and child.text.len != 0)
            try gridNaturalBlockContribution(child, gridAreaInlineWidth(columns, cell.column, item.column_span), opt)
        else
            try gridAutoMinimumContribution(child, false, 1);
        if (item.row_span == 1)
            sizes[cell.row] = @max(sizes[cell.row], contributions[i]);
        max_span = @max(max_span, item.row_span);
    }
    for (2..max_span + 1) |span| {
        var planned: [grid.max_tracks]u32 = @splat(0);
        for (cells, items, contributions[0..children.len]) |cell, item, measured| {
            if (item.row_span != span or measured == 0) continue;
            var settled: u64 = @as(u64, gap) * (span - 1);
            var eligible: u32 = 0;
            for (sizes[cell.row .. cell.row + span], kind[cell.row .. cell.row + span]) |size, k| {
                settled += size;
                if (k != .fixed) eligible += 1;
            }
            if (eligible == 0 or settled >= measured) continue;
            const deficit: u32 = @intCast(measured - settled);
            if (deficit % eligible != 0) return error.UnsupportedFractionalTrack;
            const share = deficit / eligible;
            for (planned[cell.row .. cell.row + span], kind[cell.row .. cell.row + span]) |*inc, k| {
                if (k != .fixed) inc.* = @max(inc.*, share);
            }
        }
        for (sizes[0..tracks.len], planned[0..tracks.len]) |*size, add|
            size.* = std.math.add(u32, size.*, add) catch return error.InputLimit;
    }
    if (stretch and auto_count != 0 and available != null) {
        var used: u64 = @as(u64, gap) * (tracks.len - 1);
        for (sizes[0..tracks.len]) |px| used += px;
        const space: u32 = @intCast(@as(u64, available.?) -| used);
        if (space % auto_count != 0) return error.UnsupportedFractionalTrack;
        for (sizes[0..tracks.len], kind[0..tracks.len]) |*size, k| {
            if (k == .auto) size.* += space / auto_count;
        }
    }
    for (tracks, sizes[0..tracks.len]) |*track, size| track.* = .{ .fixed = .{ .px_64 = size } };
}

/// A passive empty ordinary item's minimum/min-content/max-content
/// outer measures coincide on this axis. CSS box edges count once, even
/// for an item crossing many tracks. No wrapped or replaced content,
/// containing-block percentages, or unrepresented shrink-to-fit input.
fn passiveSpanningGridOuter(child: Block, comptime inline_axis: bool) LayoutError!u32 {
    if (child.kind != .text or child.text.len != 0 or child.font != null or
        child.owned_intrinsic_action or child.disabled or child.flow_parent != null or
        child.grid_template != null or child.flex_row != null or child.columns != null or
        child.aspect_ratio != null or child.stretch.any() or child.flow_root or child.rtl_containing or
        child.min_width != null or child.max_width != null or child.min_height != null or child.max_height != null or
        child.relative_width != null or child.relative_height != null or child.fractional_width != null or child.intrinsic_width != null or
        child.percent_padding.any() or !std.meta.eql(child.percent_margin, Margins{}) or
        !std.meta.eql(child.margin, Margins{}) or !std.meta.eql(child.auto_margin, AutoMargins{}) or
        child.grid_inline_self != null or child.grid_block_self != null or child.flex_overflow != .visible or
        child.floating != null or child.clear_float != .none or child.replaced_line != null or
        child.inline_grid_line != null or child.replaced_block_height_64 != null or child.replaced_column_height_64 != null or
        child.terminal_block_height_64 != null or child.owned_initial_block_extent != null or child.grid_replaced_flex != null or
        child.owned_grid_nested_content != null or child.grid_flow_contents.len != 0 or child.grid_card_text != null or
        child.clipped_initial_indent != null or child.flex_flow_height_64 != null)
        return error.UnsupportedGridScope;
    const padding = child.padding orelse Insets{};
    const border = child.border_edges orelse Insets.uniform(child.border_width);
    if (!padding.bounded() or !border.bounded()) return error.InvalidMetrics;
    const inset = if (inline_axis) padding.horizontal() + border.horizontal() else padding.vertical() + border.vertical();
    return gridItemIntrinsicOuter(child, inline_axis, inset, if (inline_axis) child.content_width else child.content_height, null);
}

/// This is a Grid item contribution, not a used box. A span across one or
/// more flexible tracks suppresses the automatic *inner* minimum. Authored
/// outer sizes, padding and borders still contribute, and text stays on
/// the real item for final line layout. A singleton uses its normal
/// intrinsic measure; an auto-height singleton can measure the completed
/// inline area instead of silently using zero to size the row.
fn ordinaryFlexibleGridMinimum(child: Block, count: usize, width_64: ?u32, opt: Options, comptime inline_axis: bool) LayoutError!u32 {
    if (child.kind != .text or !child.flex_item or child.grid_item == null or child.disabled or
        child.owned_intrinsic_action or child.flow_parent != null or child.grid_template != null or
        child.flex_row != null or child.columns != null or child.floating != null or child.clear_float != .none or
        child.aspect_ratio != null or child.stretch.any() or child.flow_root or child.rtl_containing or
        child.max_width != null or child.min_height != null or child.max_height != null or
        child.relative_width != null or child.relative_height != null or child.fractional_width != null or child.intrinsic_width != null or
        child.percent_padding.any() or !std.meta.eql(child.percent_margin, Margins{}) or
        !std.meta.eql(child.margin, Margins{}) or !std.meta.eql(child.auto_margin, AutoMargins{}) or
        child.grid_inline_self != null or child.grid_block_self != null or child.flex_overflow != .visible or
        child.inline_grid_line != null or child.empty_inline_table_strut != null or child.replaced_line != null or
        child.replaced_block_height_64 != null or child.replaced_column_height_64 != null or child.ordinary_raster_figure != null or
        child.owned_grid_nested_content != null or child.grid_replaced_flex != null or child.grid_flow_contents.len != 0 or
        child.grid_card_text != null or child.owned_ordinary_inline_band or child.grid_heading_margin_after_64 != 0 or
        child.terminal_block_height_64 != null or child.owned_initial_block_extent != null or child.clipped_initial_indent != null or
        child.flex_flow_height_64 != null or child.owned_clipped_scrollport or child.fit_auto_scroll or
        child.blockified_grid_text or child.forced_break)
        return error.UnsupportedGridScope;
    const padding = child.padding orelse Insets{};
    const border = child.border_edges orelse Insets.uniform(child.border_width);
    if (!padding.bounded() or !border.bounded()) return error.InvalidMetrics;
    const inset = if (inline_axis) padding.horizontal() + border.horizontal() else padding.vertical() + border.vertical();
    const preferred = if (inline_axis) child.content_width else child.content_height;
    const min_px = if (inline_axis) (if (child.min_width) |bound| switch (bound) {
        .px => |px| px,
        .percent => return error.UnsupportedGridScope,
    } else null) else null;

    if (preferred != null or min_px != null)
        return gridItemIntrinsicOuter(child, inline_axis, inset, preferred, min_px);
    if (count > 1 or child.text.len == 0)
        return std.math.mul(u32, inset, subpixels_per_px) catch error.InputLimit;
    if (inline_axis) return gridItemIntrinsicOuter(child, inline_axis, inset, null, null);
    return gridNaturalBlockContribution(child, width_64 orelse return error.UnsupportedGridScope, opt);
}

fn resolveDefiniteOrdinaryGridFlexMinimum(
    tracks: []const grid.Track,
    cells: []const grid.Cell,
    items: []const grid.Item,
    children: []const Block,
    scratch: *[grid.max_tracks]grid.Track,
    allowed: bool,
    gap_64: u32,
    inline_tracks: []const grid.Slice,
    opt: Options,
    comptime inline_axis: bool,
) LayoutError![]const grid.Track {
    if (!allowed or !gridHasAutoMinimum(tracks) or !flexible_grid_minimum.acceptsAxis(tracks))
        return resolveGridAutoMinimum(tracks, cells, items, children, scratch, inline_axis);
    if (children.len > grid.max_items or cells.len != items.len or items.len != children.len)
        return error.UnsupportedGridScope;

    // No new layout semantics for any old accepted axis. Enter the
    // expanded owner only where a true positive multi-track contribution
    // is known and the prior singleton-only owner explicitly refused it.
    var active = false;
    for (cells, items, children) |cell, item, child| {
        const first = if (inline_axis) cell.column else cell.row;
        const span = if (inline_axis) item.column_span else item.row_span;
        if (span == 0 or first >= tracks.len or span > tracks.len - first) return error.UnsupportedGridScope;
        if (span == 1 or !gridHasAutoMinimum(tracks[first..][0..span])) continue;
        _ = gridAutoMinimumContribution(child, inline_axis, span) catch |err| switch (err) {
            error.UnsupportedGridScope => scope: {
                const outer = try ordinaryFlexibleGridMinimum(child, span, null, opt, inline_axis);
                if (outer == 0) return error.UnsupportedGridScope;
                active = true;
                break :scope @as(u32, 0);
            },
            else => return err,
        };
    }
    if (!active) return resolveGridAutoMinimum(tracks, cells, items, children, scratch, inline_axis);
    var demands: [grid.max_items]flexible_grid_minimum.Contribution = undefined;
    var count: usize = 0;
    for (cells, items, children) |cell, item, child| {
        const first = if (inline_axis) cell.column else cell.row;
        const span = if (inline_axis) item.column_span else item.row_span;
        if (!gridHasAutoMinimum(tracks[first..][0..span])) continue;
        const width_64: ?u32 = if (inline_axis) null else gridAreaInlineWidth(inline_tracks, cell.column, item.column_span);
        demands[count] = .{ .first = first, .span = span, .outer_64 = try ordinaryFlexibleGridMinimum(child, span, width_64, opt, inline_axis) };
        count += 1;
    }
    try flexible_grid_minimum.resolve(tracks, demands[0..count], gap_64, scratch);
    return scratch[0..tracks.len];
}

fn settlePassiveSpanningGridAxis(tracks: []grid.Track, available: ?u32, gap: u32, stretch: bool, cells: []const grid.Cell, items: []const grid.Item, children: []const Block, comptime inline_axis: bool) LayoutError!void {
    if (tracks.len > grid.max_tracks or items.len > grid.max_items or children.len != items.len or cells.len != items.len)
        return error.UnsupportedGridScope;
    var typing: [grid.max_tracks]intrinsic_grid_tracks.Track = undefined;
    for (tracks, typing[0..tracks.len]) |track, *out| out.* = switch (track) {
        .fixed => |value| if (value == .px_64) .{ .fixed = value.px_64 } else return error.UnsupportedGridScope,
        .auto => .auto,
        .auto_above => |floor| .{ .auto_above = floor },
        else => return error.UnsupportedGridScope,
    };
    var contributions: [grid.max_items]intrinsic_grid_tracks.Contribution = undefined;
    var count: usize = 0;
    for (cells, items, children) |cell, item, child| {
        const first = if (inline_axis) cell.column else cell.row;
        const span = if (inline_axis) item.column_span else item.row_span;
        if (span == 0 or first >= tracks.len or span > tracks.len - first) return error.UnsupportedGridScope;
        const intrinsic = for (typing[first .. first + span]) |kind| {
            if (kind != .fixed) break true;
        } else false;
        if (!intrinsic) continue;
        contributions[count] = .{ .first = first, .span = span, .outer_64 = try passiveSpanningGridOuter(child, inline_axis) };
        count += 1;
    }
    var bases: [grid.max_tracks]u32 = undefined;
    try intrinsic_grid_tracks.settlePassive(typing[0..tracks.len], contributions[0..count], .{
        .gap_64 = gap,
        .available_64 = available,
        .stretch = stretch,
    }, &bases);
    for (tracks, bases[0..tracks.len]) |*track, size| track.* = .{ .fixed = .{ .px_64 = size } };
}

fn solveGridAutoTracks(tracks: []grid.Track, available: ?u32, gap: u32, stretch: bool, cells: []const grid.Cell, items: []const grid.Item, children: []const Block, completed_inline: []const grid.Slice, opt: Options, passive_spans_allowed: bool, comptime inline_axis: bool) LayoutError!void {
    for (tracks) |track| if (track == .min_content) {
        if (inline_axis) return error.UnsupportedGridScope;
        return solveMeasuredMinContentRows(tracks, available, gap, stretch, cells, items, children, completed_inline, opt);
    };
    var autos: [grid.max_tracks]bool = @splat(false);
    var count: u32 = 0;
    for (tracks, 0..) |track, i| if (track == .auto or track == .auto_above) {
        autos[i] = true;
        count += 1;
    };
    if (count == 0) return;
    if (passive_spans_allowed) {
        for (cells, items) |cell, item| {
            const first = if (inline_axis) cell.column else cell.row;
            const span = if (inline_axis) item.column_span else item.row_span;
            if (span == 0 or first >= tracks.len or span > tracks.len - first) return error.UnsupportedGridScope;
            if (span > 1) for (autos[first .. first + span]) |is_auto| {
                if (is_auto) return settlePassiveSpanningGridAxis(tracks, available, gap, stretch, cells, items, children, inline_axis);
            };
        }
    }
    const ItemMinimum = @import("grid_item_minimum.zig");
    var demands: [grid.max_tracks]ItemMinimum.Demand = @splat(.{});
    for (cells, items, children) |cell, item, child| {
        const from = if (inline_axis) cell.column else cell.row;
        const span = if (inline_axis) item.column_span else item.row_span;
        if (span == 0 or from >= tracks.len or span > tracks.len - from) return error.UnsupportedGridScope;
        for (autos[from .. from + span]) |is_auto| {
            if (!is_auto) continue;
            if (span != 1 or child.percent_padding.any() or child.fractional_width != null or child.intrinsic_width != null or
                (if (inline_axis) child.relative_width != null else child.relative_height != null))
                return error.UnsupportedGridScope;
            if (child.aspect_ratio != null or child.stretch.any()) return error.UnsupportedGridScope;
            const measured = if (!inline_axis and child.grid_flow_contents.len != 0)
                try ownedGridFlowContribution(child.grid_flow_contents, gridAreaInlineWidth(completed_inline, cell.column, item.column_span), opt, child.owned_grid_column)
            else if (!inline_axis and child.grid_replaced_flex != null)
                (child.grid_replaced_flex.?.measure(gridAreaInlineWidth(completed_inline, cell.column, item.column_span)) catch return error.UnsupportedGridScope).natural_block_64
            else if (!inline_axis and child.content_height == null and child.text.len != 0)
                try gridNaturalBlockContribution(child, gridAreaInlineWidth(completed_inline, cell.column, item.column_span), opt)
            else
                try gridAutoMinimumContribution(child, inline_axis, 1);
            const preferred = if (inline_axis) child.content_width else child.content_height;
            const demand = if (preferred != null or child.grid_flow_contents.len != 0 or child.grid_replaced_flex != null)
                ItemMinimum.Demand.exact(measured)
            else sizes: {
                const pad = child.padding orelse Insets{};
                const border = child.border_edges orelse Insets.uniform(child.border_width);
                if (!pad.bounded() or !border.bounded()) return error.InvalidMetrics;
                const edges = (if (inline_axis) pad.horizontal() + border.horizontal() else pad.vertical() + border.vertical()) * subpixels_per_px;
                const intrinsic: ?InlineIntrinsic = if (inline_axis) try intrinsicInlineSize(child) else null;
                const min = if (intrinsic) |m| std.math.add(u32, m.min_64, edges) catch return error.InputLimit else measured;
                const max = if (intrinsic) |m| std.math.add(u32, m.max_64, edges) catch return error.InputLimit else measured;
                const explicit: ?u32 = if (inline_axis and child.min_width != null) measured else null;
                break :sizes try ItemMinimum.Demand.automatic(min, max, edges, explicit, child.flex_overflow == .scrollable);
            };
            demands[from].include(demand);
            break;
        }
    }
    try ItemMinimum.settle(tracks, demands[0..tracks.len], .{ .available_64 = available, .gap_64 = gap, .stretch = stretch });
}

/// With only definite pixel column tracks, the min/max-content inline
/// contributions are the same exact explicit + used implicit track sum.
/// Placement still uses the actual block-axis repeat and source order.
fn fixedGridIntrinsicInline(template: GridTemplate, block: Block, children: []const Block) LayoutError!u32 {
    if (block.box_sizing != .content_box or children.len > grid.max_items)
        return error.UnsupportedIntrinsicInlineSize;
    // In the intrinsic pass an explicit pixel max-width supplies the
    // repeat limit for fit; the final layout still measures its own width
    // before resolving its own line identities and collapsing empties.
    const repeat_basis: ?u32 = if (template.column_repeat) |repeat| basis: {
        if (!repeat.collapse or block.max_width == null or block.max_width.? != .px)
            return error.UnsupportedIntrinsicInlineSize;
        break :basis std.math.mul(u32, block.max_width.?.px, subpixels_per_px) catch return error.InvalidMetrics;
    } else null;
    var items: [grid.max_items]grid.Item = undefined;
    var rows: [grid.max_tracks]grid.Track = undefined;
    var columns: [grid.max_tracks]grid.Track = undefined;
    const row_height: ?u32 = if (template.row_repeat != null) height: {
        if (block.min_height != null or block.max_height != null or block.relative_height != null or block.content_height == null)
            return error.UnsupportedIntrinsicInlineSize;
        break :height std.math.mul(u32, block.content_height.?, subpixels_per_px) catch return error.InvalidMetrics;
    } else null;
    const row_gap = std.math.mul(u32, template.row_gap, subpixels_per_px) catch return error.InvalidMetrics;
    const col_gap = std.math.mul(u32, template.column_gap, subpixels_per_px) catch return error.InvalidMetrics;
    const row_count = try expandAutoFill(template.rows, template.row_repeat, row_height, row_gap, &rows);
    const col_count = try expandAutoFill(template.columns, template.column_repeat, repeat_basis, col_gap, &columns);
    const selected = items[0..children.len];
    const leading = try canonicalGridItems(children, row_count, col_count, selected);
    var scope = try grid.locateGrowing(row_count + leading.rows, col_count + leading.columns, selected, template.mode, .{ .rows = true, .columns = true });
    prependGridTracks(&columns, col_count, leading.columns, template.auto_columns);
    extendGridTracks(&columns, col_count + leading.columns, scope.columns, template.auto_columns);
    const concrete = compactAutoFit(columns[0..scope.columns], template.column_repeat, template.columns.len, col_count, leading.columns, scope.cells[0..selected.len], selected, true);
    for (concrete) |*track| {
        const length = switch (track.*) {
            .fixed => |fixed| fixed,
            .bounded => |bounded| switch (block.intrinsic_width orelse return error.UnsupportedIntrinsicInlineSize) {
                .min_content => bounded.minimum,
                .max_content => bounded.maximum,
                .fit_content => return error.UnsupportedIntrinsicInlineSize,
            },
            else => return error.UnsupportedIntrinsicInlineSize,
        };
        if (length != .px_64) return error.UnsupportedIntrinsicInlineSize;
        track.* = .{ .fixed = length };
    }
    if (concrete.len == 0) return 0;
    var slots: [grid.max_tracks]grid.Slice = undefined;
    const exact = try grid.sizeTracks(.{ .tracks = concrete, .gap = .{ .px_64 = col_gap } }, &slots);
    if (exact % subpixels_per_px != 0 or exact / subpixels_per_px > max_viewport_axis) return error.UnsupportedFractionalTrack;
    if (repeat_basis) |ceiling| {
        // The intrinsic pass used the definite max width. Ensure the
        // actual used-width repetition converges to the same geometry;
        // don't claim parity for a line identity or gap that depends on
        // preserving a different repetition count between these passes.
        if (exact > ceiling or block.min_width != null) return error.UnsupportedIntrinsicInlineSize;
        var final_columns: [grid.max_tracks]grid.Track = undefined;
        var final_items: [grid.max_items]grid.Item = undefined;
        const final_col_count = try expandAutoFill(template.columns, template.column_repeat, exact, col_gap, &final_columns);
        const final_selected = final_items[0..children.len];
        const final_leading = try canonicalGridItems(children, row_count, final_col_count, final_selected);
        var final_scope = try grid.locateGrowing(row_count + final_leading.rows, final_col_count + final_leading.columns, final_selected, template.mode, .{ .rows = true, .columns = true });
        prependGridTracks(&final_columns, final_col_count, final_leading.columns, template.auto_columns);
        extendGridTracks(&final_columns, final_col_count + final_leading.columns, final_scope.columns, template.auto_columns);
        const final_tracks = compactAutoFit(final_columns[0..final_scope.columns], template.column_repeat, template.columns.len, final_col_count, final_leading.columns, final_scope.cells[0..children.len], final_selected, true);
        if (final_tracks.len != concrete.len) return error.UnsupportedIntrinsicInlineSize;
        var final_slots: [grid.max_tracks]grid.Slice = undefined;
        const final_extent = try grid.sizeTracks(.{ .tracks = final_tracks, .available = exact, .gap = .{ .px_64 = col_gap }, .alignment = template.align_columns }, &final_slots);
        if (final_extent != exact) return error.UnsupportedIntrinsicInlineSize;
        for (slots[0..concrete.len], final_slots[0..concrete.len]) |first, last| {
            if (!std.meta.eql(first, last)) return error.UnsupportedIntrinsicInlineSize;
        }
        for (scope.cells[0..children.len], final_scope.cells[0..children.len], selected, final_selected) |before, after, old_item, new_item| {
            if (!std.meta.eql(before, after) or old_item.row_span != new_item.row_span or old_item.column_span != new_item.column_span)
                return error.UnsupportedIntrinsicInlineSize;
        }
    }
    return exact / subpixels_per_px;
}

fn gridCanOverflow(template: GridTemplate, children: []const Block) bool {
    if (!template.allow_visible_overflow or children.len == 0) return false;
    for (children) |child| {
        if (!child.grid_overflow_leaf or child.text.len != 0 or child.kind != .text or child.content_width == null or
            child.content_height == null or child.flex_overflow != .visible or child.relative_width != null or
            child.relative_height != null or child.min_width != null or child.max_width != null or child.aspect_ratio != null or
            child.stretch.any()) return false;
    }
    return true;
}

/// Overflow capability is not evidence of actual overflow. Keep the
/// existing native liberal placement branch, but prove each fixed
/// passive border box really fits its own solved grid area before the
/// rule painter can use that branch. No viewport/track clipping guess.
/// The content box can be wider than the actual occupied tracks. A
/// track-owned rule still ends at the last solved track, not at the
/// containing content box edge. This lane proves start-aligned, monotone,
/// nonempty tracks entirely inside the box. Overhanging tracks and
/// an unrepresented leading origin keep their dedicated future proof.
fn underfilledGridGapAxis(policy: GapRuleGeometry.Snap, tracks: []const GapRuleGeometry.Track, extent: u32, host_size: u32) LayoutError!u32 {
    if (tracks.len == 0 or extent == host_size) return host_size;
    if (policy != .chromium_dpr1_opaque_rect or extent > host_size or extent % subpixels_per_px != 0 or tracks[0].start_64 != 0)
        return error.UnsupportedGapDecorationGeometry;
    var prior_end: u32 = 0;
    for (tracks) |track| {
        if (track.size_64 == 0 or track.start_64 < prior_end or track.start_64 > extent or track.size_64 > extent - track.start_64)
            return error.UnsupportedGapDecorationGeometry;
        prior_end = track.start_64 + track.size_64;
    }
    if (prior_end != extent) return error.UnsupportedGapDecorationGeometry;
    return extent;
}

fn gapRuleFixedChildFits(child: Block, area: grid.Rect) bool {
    if (!child.grid_overflow_leaf or child.replaced_line != null or child.replaced_block_height_64 != null or
        child.replaced_column_height_64 != null or child.owned_grid_nested_content != null or
        child.grid_replaced_flex != null or child.grid_flow_contents.len != 0 or child.percent_padding.any())
        return false;
    const pads = child.padding orelse Insets{};
    const border = child.border_edges orelse Insets.uniform(child.border_width);
    if (!pads.bounded() or !border.bounded()) return false;
    const x = pads.horizontal() + border.horizontal();
    const y = pads.vertical() + border.vertical();
    const inner_w = (innerSize(child.content_width, child.box_sizing, x) catch return false) orelse return false;
    const inner_h = (innerSize(child.content_height, child.box_sizing, y) catch return false) orelse return false;
    return (@as(u64, inner_w) + x) * subpixels_per_px <= area.width and
        (@as(u64, inner_h) + y) * subpixels_per_px <= area.height;
}

const PreparedGrid = struct { border_height_64: u32, tracks_overhang: bool = false };

fn fixedOrAutoOverhangTracks(tracks: []const grid.Track) bool {
    for (tracks) |track| switch (track) {
        .auto => {},
        .fixed => |length| if (length != .px_64 or length.px_64 == 0 or length.px_64 % subpixels_per_px != 0) return false,
        else => return false,
    };
    return true;
}

fn settledPassiveTrackOverhang(source: ?GridOverhangSource, host_id: u32, template: GridTemplate, model: BoxModel, children: []const Block, areas: []const grid.Placed, selected: []const grid.Item, leading_rows: usize, leading_cols: usize) bool {
    const roster = source orelse return false;
    if (roster.owner != host_id or roster.cells == 0 or roster.cells != children.len or roster.cells != areas.len or
        roster.cells != selected.len or !template.allow_visible_overflow or template.subgrid_columns or
        template.column_repeat != null or template.row_repeat != null or
        template.align_columns != .start or template.align_rows != .start or
        template.justify_items_inline != .stretch or template.align_items_at_center or
        (template.mode != .row_sparse and template.mode != .column_sparse) or leading_rows != 0 or leading_cols != 0 or
        !fixedOrAutoOverhangTracks(template.rows) or !fixedOrAutoOverhangTracks(template.columns) or
        !fixedOrAutoOverhangTracks(template.auto_rows) or !fixedOrAutoOverhangTracks(template.auto_columns) or
        model.content_inset.horizontal() != 0 or model.content_inset.vertical() != 0 or
        model.inline_px64 != null or model.content_height == null or model.height_bounds.min != 0 or model.height_bounds.max != null)
        return false;
    for (children, areas, selected) |child, slot, item| {
        const cell = child.grid_item orelse return false;
        const typed_lines = cell.authored orelse grid.AuthoredLines{};
        if (!std.meta.eql(typed_lines, grid.AuthoredLines{}) or cell.row_start != null or cell.column_start != null or
            item.column_span != 1 or item.row_span != 1 or child.kind != .text or child.text.len != 0 or child.font != null or
            child.content_width != null or child.content_height != null or child.relative_width != null or child.relative_height != null or
            child.fractional_width != null or child.intrinsic_width != null or child.aspect_ratio != null or child.stretch.any() or
            child.min_width != null or child.max_width != null or child.min_height != null or child.max_height != null or
            child.floating != null or child.replaced_line != null or child.replaced_block_height_64 != null or
            child.replaced_column_height_64 != null or child.grid_replaced_flex != null or child.grid_flow_contents.len != 0 or
            child.grid_inline_self != null or child.grid_block_self != null or child.percent_padding.any() or
            (child.padding orelse Insets{}).horizontal() != 0 or (child.padding orelse Insets{}).vertical() != 0 or
            !std.meta.eql(child.border_edges orelse Insets.uniform(child.border_width), Insets{}) or
            slot.area.width == 0 or slot.area.height == 0 or slot.area.x % subpixels_per_px != 0 or slot.area.y % subpixels_per_px != 0 or
            slot.area.width % subpixels_per_px != 0 or slot.area.height % subpixels_per_px != 0)
            return false;
    }
    return true;
}

fn hasContainedGridInkWithNeutralContributor(
    host_id: u32,
    template: GridTemplate,
    model: BoxModel,
    authored_columns: []const grid.Track,
    placed: []const grid.Placed,
    children: []const Block,
    selected: []const grid.Item,
    extent: grid.Extent,
    allowed: bool,
) LayoutError!bool {
    const source = template.passive_root_intrinsic_span orelse return false;
    if (!allowed or !flexible_grid_minimum.acceptsAxis(authored_columns) or
        template.align_columns != .start or template.align_rows != .start or
        template.justify_items_inline != .stretch or template.align_items_at_center or
        template.mode != .row_sparse or model.content_inset.horizontal() != 0 or model.content_inset.vertical() != 0 or
        model.inline_px64 != null or model.height_bounds.min != 0 or model.height_bounds.max != null or
        children.len > grid.max_items or placed.len != children.len or selected.len != children.len)
        return error.UnsupportedGridScope;
    const host_height_64 = if (model.content_height) |h| h * subpixels_per_px else extent.height;
    var cells: [grid.max_items]GridNoninkSpan.Cell = undefined;
    for (children, selected, placed, cells[0..children.len]) |child, item, used, *out| {
        if (child.text.len != 0 or child.font != null or child.content_width != null or child.content_height != null or
            child.min_width != null or child.grid_inline_self != null or child.grid_block_self != null or
            child.border_width != 0 or child.border_edges != null or child.owned_intrinsic_action)
            return error.UnsupportedGridScope;
        // A source-matched neutral item must still be the actual
        // multi-column contributor touching an authored flexible minimum.
        const neutral = child.transparent_grid_intrinsic_span_owner != null;
        if (neutral) {
            if (child.transparent_grid_intrinsic_span_owner != host_id or item.column_span < 2 or
                (child.padding orelse Insets{}).horizontal() == 0 or
                !gridHasAutoMinimum(authored_columns[used.cell.column..][0..item.column_span]))
                return error.UnsupportedGridScope;
        } else if (!std.meta.eql(child.padding orelse Insets{}, Insets{})) return error.UnsupportedGridScope;
        out.* = .{ .id = child.id, .area = used.area, .transparent_spanning_contributor = neutral };
    }
    return GridNoninkSpan.isContained(source, host_id, model.exactWidth(), host_height_64, extent, cells[0..children.len]);
}

fn prepareGrid(host_id: u32, template: GridTemplate, model: BoxModel, children: []const Block, areas: []grid.Placed, opt: Options, rule_stage: ?*GapRuleGeometry.Stage) LayoutError!PreparedGrid {
    if (children.len > max_blocks) return error.UnsupportedGridScope;
    var items: [max_blocks]grid.Item = undefined;
    for (children) |child| {
        if (child.margin.left != 0 or child.margin.right != 0 or child.margin.top != 0 or child.margin.bottom != 0 or
            child.auto_margin.left or child.auto_margin.right or child.grid_template != null or child.flex_row != null or
            child.min_height != null or child.max_height != null or
            (child.min_width != null and child.min_width.? != .px) or child.max_width != null or child.flow_parent != null)
            return error.UnsupportedGridScope;
    }
    const selected = items[0..children.len];
    const allow_overflow = gridCanOverflow(template, children);
    const width_64 = model.content_width * subpixels_per_px;
    const height_64 = if (model.content_height) |height| height * subpixels_per_px else null;
    // Layout's post-content block clamp is not an authored definite track
    // basis. Do not infer a non-start offset from an unresolved bound.
    if (template.align_rows != .start and height_64 == null and
        (model.height_bounds.min != 0 or model.height_bounds.max != null))
        return error.UnsupportedGridScope;
    const col_gap = template.column_gap * subpixels_per_px;
    const row_gap = template.row_gap * subpixels_per_px;
    var cols_staging: [grid.max_tracks]grid.Track = undefined;
    var rows_staging: [grid.max_tracks]grid.Track = undefined;
    // A row auto-repeat with an indefinite block axis may read a specified
    // minimum; its dependency is not present in this bounded witness.
    if (template.row_repeat != null and height_64 == null and model.height_bounds.min != 0)
        return error.UnsupportedGridScope;
    const col_explicit = try expandAutoFill(template.columns, template.column_repeat, width_64, col_gap, &cols_staging);
    const row_explicit = try expandAutoFill(template.rows, template.row_repeat, height_64, row_gap, &rows_staging);
    const leading = try canonicalGridItems(children, row_explicit, col_explicit, selected);
    var placement = try grid.locateGrowing(row_explicit + leading.rows, col_explicit + leading.columns, selected, template.mode, .{ .rows = true, .columns = true });
    const cells = placement.cells[0..selected.len];
    prependGridTracks(&cols_staging, col_explicit, leading.columns, template.auto_columns);
    prependGridTracks(&rows_staging, row_explicit, leading.rows, template.auto_rows);
    extendGridTracks(&cols_staging, col_explicit + leading.columns, placement.columns, template.auto_columns);
    extendGridTracks(&rows_staging, row_explicit + leading.rows, placement.rows, template.auto_rows);
    // Geometry may compact collapsed auto-fit tracks, but CSS line
    // numbering and the placement order above always saw the full grid.
    const col_tracks = compactAutoFit(cols_staging[0..placement.columns], template.column_repeat, template.columns.len, col_explicit, leading.columns, cells, selected, true);
    const row_tracks = compactAutoFit(rows_staging[0..placement.rows], template.row_repeat, template.rows.len, row_explicit, leading.rows, cells, selected, false);
    // Compact replacements must not invent inline intrinsic
    // contributions. Their owner validates the known-definite corridor.
    for (children, cells, selected) |child, cell, item| {
        const replacement = child.grid_replaced_flex orelse continue;
        if (replacement.host_kind != .ordinary_block) continue;
        if (cell.column + item.column_span > col_tracks.len or
            !replacement.admitsOrdinaryInlineScope(col_tracks[cell.column .. cell.column + item.column_span], item.row_span))
            return error.UnsupportedGridScope;
    }
    const passive_spans_allowed = !template.subgrid_columns and template.column_repeat == null and template.row_repeat == null and
        leading.rows == 0 and leading.columns == 0 and !template.checked_dual_text_halves;
    try solveGridAutoTracks(col_tracks, width_64, col_gap, template.stretch_columns, cells, selected, children, &.{}, opt, passive_spans_allowed, true);
    var computed_columns: [grid.max_tracks]grid.Track = undefined;
    var computed_rows: [grid.max_tracks]grid.Track = undefined;
    const columns = try resolveDefiniteOrdinaryGridFlexMinimum(col_tracks, cells, selected, children, &computed_columns, passive_spans_allowed, col_gap, &.{}, opt, true);
    var column_geometry: [grid.max_tracks]grid.Slice = undefined;
    if (template.checked_dual_text_halves) {
        if (!template.pinned_equal_flex_rounding or template.column_repeat != null or
            template.row_repeat != null or leading.columns != 0 or leading.rows != 0 or
            col_explicit != 12 or placement.columns != 12 or placement.rows != 1 or
            row_explicit != 0 or selected.len != 2 or !children[0].grid_direct_decimal_label or
            !completeDirectGridBand(children[1]) or !provedGridCardText(children[0]) or
            !provedGridCardText(children[1]))
            return error.UnsupportedGridScope;
        for (cells, selected, 0..) |cell, item, i| {
            if (cell.row != 0 or cell.column != i * 6 or item.column_span != 6 or item.row_span != 1)
                return error.UnsupportedGridScope;
        }
    }
    const columns_axis: grid.Axis = .{ .tracks = columns, .available = width_64, .gap = .{ .px_64 = col_gap }, .equal_half_partition_witnessed = template.checked_dual_text_halves, .alignment = template.align_columns, .pinned_equal_flex_rounding = template.pinned_equal_flex_rounding and
        template.column_repeat == null and leading.columns == 0 and placement.columns == col_explicit };
    if (columns.len != 0) _ = try grid.sizeTracks(columns_axis, &column_geometry);
    const has_indefinite_flex = height_64 == null and for (row_tracks) |track| {
        if (track == .flex) break true;
    } else false;
    const rows = if (has_indefinite_flex) measured: {
        if (template.row_repeat != null or model.height_bounds.max != null or
            template.align_rows != .start or children.len > grid.max_items)
            return error.UnsupportedGridScope;
        const finished_inline = column_geometry[0..columns.len];
        var measurements: [grid.max_items]grid_subgrid.RowContribution = undefined;
        for (cells, selected, children, measurements[0..children.len]) |cell, item, child, *measurement| {
            if (child.relative_height != null or child.aspect_ratio != null or child.stretch.any() or
                child.percent_padding.any() or child.floating != null or child.rtl_containing or
                child.inline_grid_line != null or child.replaced_line != null or child.clipped_initial_indent != null or
                child.fractional_width != null or child.intrinsic_width != null or child.flow_root or
                child.percent_margin.top != 0 or child.percent_margin.bottom != 0 or
                (child.content_height == null and child.text.len != 0 and !child.grid_intrinsic_row_leaf))
                return error.UnsupportedGridScope;
            const area_width = gridAreaInlineWidth(finished_inline, cell.column, item.column_span);
            const natural = try gridNaturalBlockContribution(child, area_width, opt);
            measurement.* = .{ .start = cell.row, .span = item.row_span, .maximum = natural };
        }
        const settled = grid_subgrid.resolveIndefiniteSingleFlexRowsWithMinimum(row_tracks, row_gap, measurements[0..children.len], model.height_bounds.min * subpixels_per_px) catch return error.UnsupportedGridScope;
        @memcpy(computed_rows[0..settled.len], settled.tracks[0..settled.len]);
        break :measured computed_rows[0..settled.len];
    } else ordinary: {
        try solveGridAutoTracks(row_tracks, height_64, row_gap, template.stretch_rows, cells, selected, children, column_geometry[0..columns.len], opt, passive_spans_allowed, false);
        break :ordinary try resolveDefiniteOrdinaryGridFlexMinimum(row_tracks, cells, selected, children, &computed_rows, passive_spans_allowed and height_64 != null, row_gap, column_geometry[0..columns.len], opt, false);
    };
    const grid_options: grid.Options = .{
        .columns = columns_axis,
        .rows = .{ .tracks = rows, .available = height_64, .gap = .{ .px_64 = row_gap }, .alignment = template.align_rows },
        .mode = template.mode,
    };
    const extent = if (selected.len != 0) try grid.placeResolved(grid_options, selected, cells, areas) else empty: {
        var axis: [grid.max_tracks]grid.Slice = undefined;
        break :empty grid.Extent{
            .width = if (columns.len == 0) 0 else try grid.sizeTracks(grid_options.columns, &axis),
            .height = if (rows.len == 0) 0 else try grid.sizeTracks(grid_options.rows, &axis),
        };
    };
    const host_height_64 = if (height_64) |h| h else extent.height;
    const quiet_span = try hasContainedGridInkWithNeutralContributor(host_id, template, model, col_tracks, areas, children, selected, extent, passive_spans_allowed and rule_stage == null);
    const tracks_overhang = (extent.width > width_64 or extent.height > host_height_64) and
        settledPassiveTrackOverhang(template.passive_root_track_overhang, host_id, template, model, children, areas, selected, leading.rows, leading.columns);
    if (rule_stage) |stage| {
        // Spans, repeated-track collapse and fragments are still separate
        // owners. Track overhang cannot establish item visibility there.
        if (template.subgrid_columns or template.column_repeat != null or template.row_repeat != null or
            leading.columns != 0 or leading.rows != 0 or
            columns.len > GapRuleGeometry.max_slots or rows.len > GapRuleGeometry.max_slots) return error.UnsupportedGapDecorationGeometry;
        const has_span = for (selected) |item| {
            if (item.column_span != 1 or item.row_span != 1) break true;
        } else false;
        if (has_span and (stage.grid_span_source == null or tracks_overhang or allow_overflow or
            template.align_rows != .start or template.align_columns != .start or
            model.content_inset.horizontal() != 0 or model.content_inset.vertical() != 0 or
            model.inline_px64 != null or model.content_height == null))
            return error.UnsupportedGapDecorationGeometry;
        for (children, areas) |child, slot| {
            if (allow_overflow and !gapRuleFixedChildFits(child, slot.area)) return error.UnsupportedGapDecorationGeometry;
        }
        var y_axis: [grid.max_tracks]grid.Slice = undefined;
        if (rows.len != 0 and try grid.sizeTracks(grid_options.rows, &y_axis) != extent.height)
            return error.UnsupportedGapDecorationGeometry;
        const inset_y = model.content_inset.vertical() * subpixels_per_px;
        const content_height = if (tracks_overhang)
            host_height_64
        else
            model.boxHeight64(extent.height) catch return error.UnsupportedGapDecorationGeometry;
        if (content_height < inset_y) return error.UnsupportedGapDecorationGeometry;
        var row_tracks_solved: [GapRuleGeometry.max_slots]GapRuleGeometry.Track = undefined;
        var col_tracks_solved: [GapRuleGeometry.max_slots]GapRuleGeometry.Track = undefined;
        for (col_tracks_solved[0..columns.len], column_geometry[0..columns.len]) |*target, slot|
            target.* = .{ .start_64 = slot.offset, .size_64 = slot.size };
        for (row_tracks_solved[0..rows.len], y_axis[0..rows.len]) |*target, slot|
            target.* = .{ .start_64 = slot.offset, .size_64 = slot.size };
        const used_rows = row_tracks_solved[0..rows.len];
        const used_columns = col_tracks_solved[0..columns.len];
        if (has_span) {
            var spans: [max_blocks]GapRuleGeometry.GridSegments.Span = undefined;
            for (children, selected, cells, spans[0..children.len]) |child, item, cell, *span|
                span.* = .{ .source = child.id, .row = cell.row, .column = cell.column, .rows = item.row_span, .columns = item.column_span };
            try stage.installGridSpanBreaks(host_id, used_rows, used_columns, spans[0..children.len], .{
                .inline_64 = extent.width,
                .block_64 = extent.height,
            }, .{ .inline_64 = width_64, .block_64 = content_height - inset_y });
        } else if (tracks_overhang) {
            try stage.installGridOverhang(used_rows, used_columns, .{ .inline_64 = extent.width, .block_64 = extent.height }, .{ .inline_64 = width_64, .block_64 = host_height_64 });
        } else {
            const inline_size = try underfilledGridGapAxis(stage.snap, used_columns, extent.width, width_64);
            const block_size = try underfilledGridGapAxis(stage.snap, used_rows, extent.height, content_height - inset_y);
            try stage.install(used_rows, used_columns, .{ .inline_64 = inline_size, .block_64 = block_size }, gapRuleOffset(model));
        }
    }
    if (extent.height > max_document_height * subpixels_per_px) return error.UnsupportedGridScope;
    if (!allow_overflow and !tracks_overhang and !quiet_span and (extent.width > model.content_width * subpixels_per_px or
        extent.height > (model.content_height orelse max_document_height) * subpixels_per_px))
        return error.UnsupportedGridScope;
    for (areas, 0..) |slot, i| {
        const area = slot.area;
        const owned_flow = children[i].grid_flow_contents.len != 0 or children[i].grid_replaced_flex != null or provedGridCardText(children[i]);
        const exact_label = template.justify_items_inline == .end and measuredGridEndText(children[i]);
        if ((!owned_flow and area.height % subpixels_per_px != 0) or area.width == 0 or
            ((area.x % subpixels_per_px != 0 or area.width % subpixels_per_px != 0) and !owned_flow and !exact_label and !fractionalGridPaintLeaf(children[i]) and
                !(columns_axis.pinned_equal_flex_rounding and definiteEndSnapshotLeaf(children[i]))))
            return error.UnsupportedFractionalTrack;
        if (area.height == 0) {
            // An occupied implicit auto row can still have zero used
            // height. Admit only a measured empty, unsized paint leaf;
            // it cannot create positive-height content or an action.
            const child = children[i];
            const pad = child.padding orelse Insets{};
            const border = child.border_edges orelse Insets.uniform(child.border_width);
            if (child.kind != .text or child.text.len != 0 or (child.content_height orelse 0) != 0 or
                child.relative_height != null or child.aspect_ratio != null or child.stretch.blockAxis() or
                pad.vertical() != 0 or border.vertical() != 0 or child.percent_padding.any())
                return error.UnsupportedGridScope;
        }
        for (areas[0..i], children[0..i], selected[0..i]) |previous, earlier, earlier_item| {
            if (quiet_span and (children[i].transparent_grid_intrinsic_span_owner != null or earlier.transparent_grid_intrinsic_span_owner != null)) continue;
            const other = previous.area;
            if (area.x < other.x + other.width and other.x < area.x + area.width and
                area.y < other.y + other.height and other.y < area.y + area.height)
            {
                // These already measured items still contributed to track
                // sizing. Alpha is only a overlap paint-admission input.
                if (!exact_label or !measuredGridEndText(earlier) or !grid_end_text.sameCellPair(
                    children[i].grid_end_text_paint.?,
                    earlier.grid_end_text_paint.?,
                    slot.cell,
                    previous.cell,
                    selected[i],
                    earlier_item,
                    area,
                    other,
                )) return error.UnsupportedGridScope;
            }
        }
    }
    if (tracks_overhang) return .{ .border_height_64 = host_height_64, .tracks_overhang = true };
    return .{ .border_height_64 = if (allow_overflow)
        model.height_bounds.clamp(model.content_height, extent.height) + model.content_inset.vertical() * subpixels_per_px
    else
        try model.boxHeight64(extent.height) };
}

fn measureInto(blocks: []const Block, opt: Options, prepared: []Prepared, exact_inline_witnesses: bool) LayoutError!Result {
    return measureIntoAtGridBasis(blocks, opt, prepared, exact_inline_witnesses, null);
}

fn measureIntoAtGridBasis(blocks: []const Block, opt: Options, prepared: []Prepared, exact_inline_witnesses: bool, grid_basis_64: ?u32) LayoutError!Result {
    var grid_areas: [max_blocks]grid.Placed = undefined;
    return measureIntoPhases(blocks, opt, prepared, exact_inline_witnesses, grid_basis_64, &grid_areas, .{ .compatibility = null });
}

const CountedPhases = struct {
    areas: []grid.Placed,
    parent_bits: []bool,
    ratio_bits: []bool,
    child_count: []usize,
    only_child: []usize,
    scope: CountedOuterGrid,
};

const LayoutPhases = union(enum) {
    compatibility: ?PassiveClipInlineOwner,
    flat_document,
    counted_outer: CountedPhases,
};

noinline fn measureIntoPhases(blocks: []const Block, opt: Options, prepared: []Prepared, exact_inline_witnesses: bool, grid_basis_64: ?u32, grid_areas: []grid.Placed, phases: LayoutPhases) LayoutError!Result {
    if (opt.width == 0 or opt.width > max_viewport_axis or opt.height == 0 or opt.height > max_viewport_axis or
        opt.scroll_y > max_document_height) return error.InvalidViewport;
    if (opt.outer > max_metric or opt.padding > max_metric or opt.gap > max_metric or
        opt.cell_width == 0 or opt.cell_width > max_metric or opt.line_height == 0 or opt.line_height > max_metric or
        opt.width < 2 * (opt.outer + opt.padding) + opt.cell_width) return error.InvalidMetrics;
    if (phases == .compatibility and blocks.len > max_blocks) return error.InputLimit;
    std.debug.assert(prepared.len >= blocks.len);
    for (blocks) |*block| if (block.overflow_wrap == .break_all and !knownAsciiWordBreak(block))
        return error.UnsupportedTextWrapping;
    const fractional_document = for (blocks) |block| {
        if (block.fractional_width != null) break true;
    } else false;
    if (fractional_document) for (blocks, 0..) |block, i| {
        // Geometry paths which infer positions from whole pixels must not
        // see a fractional inline result. One measured exception is a
        // fixed-size leaf inside a measured, integral-origin flow root.
        // Existing child placement can use the parent's floored content
        // width as a conservative fit bound, never as a percentage basis.
        if (block.flow_parent) |p| {
            const nested_track_row = measured: {
                const row = block.flex_row orelse break :measured false;
                if (p >= i or blocks[p].fractional_width != null or blocks[p].flow_parent != null or blocks[p].flex_item or
                    blocks[p].flex_row != null or blocks[p].grid_template != null or block.fractional_width != null or
                    block.text.len != 0)
                    break :measured false;
                var end = i + 1;
                while (end < blocks.len and blocks[end].flex_item and blocks[end].admitted_flex_owner == i) : (end += 1) {}
                break :measured preciseTrackGroup(row, blocks[i + 1 .. end]);
            };
            if (!nested_track_row and (!exact_inline_witnesses or p >= i or blocks[p].flow_parent != null or
                blocks[p].fractional_width == null or !blocks[p].flow_root or blocks[p].flex_item or
                blocks[p].flex_row != null or blocks[p].auto_margin.left or blocks[p].auto_margin.right or
                block.content_width == null or block.fractional_width != null or block.relative_width != null or
                block.min_width != null or block.max_width != null or block.stretch.any() or block.aspect_ratio != null or
                block.percent_padding.any() or block.percent_margin.left != 0 or block.percent_margin.right != 0 or
                block.auto_margin.left or block.auto_margin.right or block.text.len != 0 or
                block.flow_root or block.flex_item or block.flex_row != null))
                return error.UnsupportedFractionalWidthScope;
        }
        if (block.grid_template != null or block.grid_item != null or block.columns != null or block.floating != null or block.clear_float != .none)
            return error.UnsupportedFractionalWidthScope;
    };
    var bytes: usize = 0;
    if (opt.margin_collapse != null and (opt.gap != 0 or opt.outer != 0)) return error.InvalidMetrics;
    var container: ?usize = null;
    var fractional_flex_row = false;
    var visible_grid: ?usize = null;
    var visible_grid_track_end: ?usize = null;
    var counted_grid_seen = false;
    const passive_inline: ?PassiveClipInlineOwner = switch (phases) {
        .compatibility => |owner| owner,
        else => null,
    };
    for (blocks, 0..) |specified, i| {
        var grid_area: ?grid.Rect = null;
        var block = specified;
        if (!block.flex_item) {
            if (container) |parent| if (blocks[parent].grid_template == null) try finishFlex(parent, i, blocks, prepared, opt);
            container = null;
            visible_grid = null;
            visible_grid_track_end = null;
            fractional_flex_row = false;
        }
        if (block.id == 0 or (block.kind != .control and block.disabled)) return error.InvalidNode;
        var local = opt;
        if (block.flow_parent) |parent| {
            if (parent >= i or (blocks[parent].intrinsic_width != null and !prepared[parent].fit_content_children) or block.flex_item or
                blocks[parent].flex_row != null or blocks[parent].grid_template != null or blocks[parent].flex_item or
                blocks[parent].kind != .text or blocks[parent].text.len != 0 or
                (block.margin.top < 0 and !block.allow_nested_leading_margin and block.owned_grid_card_role != .card and !sourcedFooterOverlap(block)) or block.margin.bottom < 0 or
                opt.margin_collapse == null)
                return error.UnsupportedNestedFlow;
            if (prepared[parent].columns) |geometry| {
                if (block.columns != null or block.relative_height != null or
                    isPercentage(block.min_height) or isPercentage(block.max_height))
                    return error.UnsupportedMulticolScope;
                local.width = if (block.column_spanner) prepared[parent].model.content_width else geometry.width;
                local.containing_height = null;
            } else {
                if (block.column_spanner) return error.UnsupportedMulticolScope;
                local.width = prepared[parent].model.content_width;
                local.containing_height = prepared[parent].model.content_height;
            }
            local.outer = 0;
            local.padding = 0;
            if (block.signed_tabs) |signed| {
                if (grid_basis_64 == null or !block.owned_grid_flow_leaf or !blocks[parent].owned_grid_flow_leaf or
                    prepared[parent].model.exactWidth() % subpixels_per_px != 0 or
                    signed.left == 0 or signed.right == 0 or signed.left > 128 or signed.right > 128 or
                    block.content_width != null or block.relative_width != null or block.fractional_width != null)
                    return error.UnsupportedGridScope;
                local.width = std.math.add(u32, local.width, signed.left + signed.right) catch return error.UnsupportedGridScope;
                if (local.width > max_viewport_axis) return error.UnsupportedGridScope;
            }
            if (block.grid_template != null) {
                if (block.kind != .text or block.text.len != 0 or block.font != null or blocks[parent].columns != null)
                    return error.UnsupportedGridScope;
                container = i;
            }
            if (block.flex_row != null) {
                const owned_contained_member = owned: {
                    const containing_id = block.owned_contained_parent orelse break :owned false;
                    const h = blocks[parent];
                    const row = block.flex_row.?;
                    if (h.id != containing_id or h.owned_contained_child != block.id or !h.flow_root or !h.clip_contained_child_overflow or
                        h.flex_row != null or h.content_height != null or row.direction != .column or row.wrap or row.wrap_reverse or block.flex_item or
                        block.content_height != null or block.relative_height != null or block.min_height != null or block.max_height != null) return nestedFlexExactHold(10, block.id, blocks[parent].id);
                    break :owned true;
                };
                if (block.fixed_nested_row and
                    (blocks[parent].flow_parent == null or block.capped_nested_row or
                        block.flex_row.?.direction != .row or block.flex_row.?.wrap or block.flex_row.?.wrap_reverse))
                    return nestedFlexExactHold(11, block.id, blocks[parent].id);
                if (block.sticky_backdrop_nested_row and
                    (blocks[parent].flow_parent == null or blocks[blocks[parent].flow_parent.?].flow_parent != null or
                        block.capped_nested_row or block.fixed_nested_row or block.flex_row.?.direction != .row or
                        block.flex_row.?.wrap or block.flex_row.?.wrap_reverse))
                    return nestedFlexExactHold(12, block.id, blocks[parent].id);
                if (block.owned_nested_replaced_column) {
                    const row = block.flex_row.?;
                    if (row.direction != .column or row.wrap or row.wrap_reverse or block.flex_item or
                        block.content_height != null or block.relative_height != null or
                        block.min_height != null or block.max_height != null or
                        block.capped_nested_row or block.fixed_nested_row or block.sticky_backdrop_nested_row or
                        block.flow_root or i + 1 >= blocks.len or
                        blocks[i + 1].admitted_flex_owner != i or blocks[i + 1].replaced_column_height_64 == null)
                        return nestedFlexExactHold(13, block.id, blocks[parent].id);
                    // The ordinary ancestors remain independently sized.
                    // This is no anonymous/flattened wrapper substitute.
                    var ancestor: ?usize = parent;
                    while (ancestor) |at| : (ancestor = blocks[at].flow_parent) {
                        const p = blocks[at];
                        if (p.flex_item or p.flex_row != null or p.grid_template != null or p.kind != .text or
                            p.floating != null or p.clear_float != .none or p.columns != null or
                            (p.flow_parent != null and p.flow_parent.? >= at))
                            return nestedFlexExactHold(14, block.id, blocks[parent].id);
                    }
                }
                if (block.kind != .text or block.text.len != 0 or block.font != null or
                    (!block.capped_nested_row and !block.fixed_nested_row and !block.sticky_backdrop_nested_row and !block.owned_nested_replaced_column and !owned_contained_member and blocks[parent].flow_parent != null) or
                    blocks[parent].columns != null or block.columns != null or block.floating != null or block.clear_float != .none)
                    return nestedFlexExactHold(15, block.id, blocks[parent].id);
                const bp = blocks[parent];
                const border = bp.border_edges orelse Insets.uniform(bp.border_width);
                const inset = prepared[parent].model.content_inset;
                if (block.margin.left < -@as(i32, @intCast(inset.left -| border.left)) or
                    block.margin.right < -@as(i32, @intCast(inset.right -| border.right)))
                    return nestedFlexExactHold(16, block.id, blocks[parent].id);
                container = i;
            }
        } else if (block.column_spanner) {
            return error.UnsupportedMulticolScope;
        } else if (block.flex_item) {
            const parent = container orelse return error.InvalidFlex;
            if (block.admitted_flex_owner != null and block.admitted_flex_owner.? != parent)
                return error.UnsupportedFlexDescendantFlow;
            if (block.flex_row != null or block.margin.left < 0 or block.margin.right < 0 or
                block.margin.top < 0 or block.margin.bottom < 0) return error.InvalidFlex;
            if (block.auto_margin.left or block.auto_margin.right) {
                const row = blocks[parent].flex_row orelse return error.InvalidFlex;
                if (row.direction == .column or row.direction == .column_reverse or row.wrap_reverse or
                    block.kind != .text or block.text.len != 0 or block.intrinsic_width != null)
                    return error.InvalidFlex;
                if ((block.auto_margin.left and block.margin.left != 0) or (block.auto_margin.right and block.margin.right != 0))
                    return error.InvalidMetrics;
            }
            if (blocks[parent].grid_template != null) {
                if (block.grid_item == null) return error.UnsupportedGridScope;
                const area = grid_areas[i].area;
                grid_area = area;
                local.width = area.width / subpixels_per_px;
                local.containing_height = area.height / subpixels_per_px;
            } else {
                if (block.grid_item != null) return error.UnsupportedGridScope;
                local.width = prepared[parent].model.content_width;
                if (block.aspect_ratio != null) local.containing_height = prepared[parent].model.content_height;
            }
            local.outer = 0;
            local.padding = 0;
        } else if (block.flex_row != null or block.grid_template != null) {
            if (block.kind != .text or block.text.len != 0 or block.font != null)
                return error.InvalidFlex;
            container = i;
            if (fractional_document and block.flex_row != null) {
                fractional_flex_row = block.fractional_width != null or for (blocks[i + 1 ..]) |child| {
                    if (!child.flex_item) break false;
                    if (child.fractional_width != null) break true;
                } else false;
            }
        }
        if (block.flex_auto_block != null and (!block.flex_item or block.grid_item != null))
            return error.InvalidFlex;
        for (blocks[0..i]) |previous| {
            if (previous.id == block.id) return error.DuplicateNode;
        }
        if (block.text.len > max_text_bytes - bytes) return error.InputLimit;
        bytes += block.text.len;
        if (block.inline_advances_64.len != 0 and (block.font == null or block.inline_advances_64.len != block.text.len)) return error.InvalidMetrics;
        if (block.inline_metric_runs.len != 0) {
            // A compacted Grid item flow is reparsed by the same inline
            // measurement engine. Its bounded text leaf may own one complete
            // font run while the enclosing normal-flow strut stays distinct.
            const owned_flow = block.owned_grid_flow_leaf or (block.owned_ordinary_inline_band and block.flow_parent != null);
            const owned_complete_run = owned_flow and block.inline_metric_runs.len == 1 and
                block.inline_metric_runs[0].start == 0 and block.inline_metric_runs[0].end == block.text.len and
                block.inline_metric_runs[0].raise_64 == 0 and block.white_space == .normal and !block.forced_break and
                plainOwnedFlowChild(block);
            const direct_grid_band = completeDirectGridBand(block);
            if (block.font == null or block.kind != .text or (block.flex_item and !direct_grid_band) or (block.flow_parent != null and !owned_complete_run) or
                block.flex_row != null or block.grid_template != null or block.columns != null or block.inline_advances_64.len != 0)
                return error.InvalidMetrics;
            if (block.inline_metric_runs.len > max_inline_metric_runs) return error.InputLimit;
            var past: usize = 0;
            for (block.inline_metric_runs) |run| {
                if (run.start < past or run.start >= run.end or run.end > block.text.len or !run.metrics.valid() or @abs(run.raise_64) > 1024 * subpixels_per_px or
                    (run.advances_64.len != 0 and ((!owned_complete_run and !direct_grid_band) or run.advances_64.len != run.end - run.start)) or
                    !std.unicode.utf8ValidateSlice(block.text[run.start..run.end]) or
                    std.mem.indexOfScalar(u8, block.text[run.start..run.end], '\n') != null)
                    return error.InvalidMetrics;
                past = run.end;
            }
        }
        if (block.font) |font| {
            if (!font.valid()) return error.InvalidMetrics;
            if (font.alignment == .justify or font.alignment_last == .justify) {
                // Word-space distribution is attested only for the existing
                // homogeneous, horizontal, collapsed ASCII text run. Do not
                // substitute it for CJK expansion, bidi, or preserved space.
                if ((block.white_space != .normal and block.white_space != .nowrap and block.white_space != .pre_line) or
                    font.face.unicode_count != 0 or block.inline_metric_runs.len != 0 or block.inline_advances_64.len != 0 or
                    block.columns != null or block.floating != null)
                    return error.UnsupportedTextWrapping;
            }
            var cursor: usize = 0;
            var glyphs: usize = 0;
            var expected_glyphs: usize = 0;
            if (font.face.unicode_count > font.face.unicode.len) return error.UnsupportedText;
            for (font.face.unicode[0..font.face.unicode_count]) |glyph| {
                const index = glyph.byte_start;
                var represented = false;
                for (block.inline_metric_runs) |run| {
                    if (run.start <= index and index < run.end) {
                        represented = true;
                        break;
                    }
                }
                expected_glyphs += @intFromBool(!represented);
            }
            for (block.inline_metric_runs) |run| expected_glyphs += run.metrics.face.unicode_count;
            while (cursor < block.text.len) {
                if (block.text[cursor] == '\n') {
                    if (!block.forced_break and !block.white_space.segmentBreaks()) return error.UnsupportedText;
                    cursor += 1;
                    continue;
                }
                const cluster = block.clusterAt(cursor) orelse return error.UnsupportedText;
                if (cluster.advance_64 > max_metric * subpixels_per_px) return error.UnsupportedText;
                glyphs += @intFromBool(cluster.byte_len > 1);
                cursor += cluster.byte_len;
            }
            if (glyphs != expected_glyphs) return error.UnsupportedText;
        } else {
            if (block.text.len != 0 and (block.white_space == .pre_line or block.white_space == .break_spaces or
                (block.white_space == .normal and block.overflow_wrap != .normal))) return error.UnsupportedTextWrapping;
            for (block.text) |byte| {
                if (byte != '\n' and (byte < ' ' or byte > '~')) return error.UnsupportedText;
            }
        }
        const percent = block.percent_margin;
        if (!percent.bounded()) return error.InvalidMetrics;
        if (block.flex_item and (percent.top != 0 or percent.right != 0 or percent.bottom != 0 or percent.left != 0))
            return error.InvalidFlex;
        const basis = local.width - 2 * local.outer;
        var ordinary_math_padding = false;
        if (block.ordinary_inline_math) |recipe| if (recipe.definite_flex == null) {
            ordinary_math_padding = !std.meta.eql(recipe.padding, @as([4]?OrdinaryInlineMath.Term, @splat(null)));
            if (grid_basis_64 != null or fractional_document or opt.margin_collapse == null or
                block.kind != .text or block.flex_item or block.flex_row != null or block.grid_template != null or block.grid_item != null or
                block.columns != null or block.floating != null or block.clear_float != .none or block.flow_root or block.rtl_containing or
                block.intrinsic_width != null or block.aspect_ratio != null or block.stretch.any() or
                block.replaced_line != null or block.replaced_block_height_64 != null or block.replaced_column_height_64 != null)
                return error.UnsupportedFractionalWidthScope;
            if (block.flow_parent) |parent| {
                const host = blocks[parent];
                if (host.intrinsic_width != null or host.flex_row != null or host.flex_item or host.grid_template != null or
                    host.columns != null or host.floating != null or host.flow_root or prepared[parent].model.inline_px64 != null)
                    return error.UnsupportedFractionalWidthScope;
            }
            try applyOrdinaryInlineMath(&block, recipe, basis, local.padding);
        };
        if (block.percent_padding.any()) {
            if (block.flex_item or block.flex_row != null or block.grid_template != null or block.columns != null or
                block.floating != null or block.clear_float != .none or block.flow_root or opt.margin_collapse == null)
                return error.InvalidMetrics;
            block.padding = try block.percent_padding.resolve(block.padding orelse Insets.uniform(local.padding), basis);
        }
        block.margin = .{
            .top = try resolveMarginPercentage(block.margin.top, percent.top, basis),
            .right = try resolveMarginPercentage(block.margin.right, percent.right, basis),
            .bottom = try resolveMarginPercentage(block.margin.bottom, percent.bottom, basis),
            .left = try resolveMarginPercentage(block.margin.left, percent.left, basis),
        };
        if (block.owned_grid_margin_after_64 != 0 and (!ownedGridFlowChild(block) or block.margin.bottom != 0 or
            block.owned_grid_margin_after_64 > 128 * subpixels_per_px or local.margin_collapse == null or block.flow_parent == null and grid_basis_64 == null))
            return error.UnsupportedGridScope;
        if (block.flow_parent != null and (block.margin.bottom < 0 or
            (block.margin.top < 0 and !block.allow_nested_leading_margin and block.owned_grid_card_role != .card and !sourcedFooterOverlap(block))))
            return error.UnsupportedNestedFlow;
        if (block.owned_grid_card_role == .card) {
            const owner = block.flow_parent orelse return error.UnsupportedOwnedGridCard;
            if (blocks[owner].owned_grid_card_role != .carrier or block.grid_template == null or
                local.outer != 0 or block.margin.left >= 0 or block.margin.left != block.margin.right or
                block.margin.left < -128 or block.margin.top > 0 or block.margin.top < -4 or block.margin.bottom != 0 or
                block.content_width != null or block.relative_width != null or block.fractional_width != null or
                block.intrinsic_width != null or block.min_width != null or block.max_width != null or
                block.content_height != null or block.relative_height != null or block.min_height != null or block.max_height != null or
                block.floating != null or block.clear_float != .none or block.rtl_containing or block.flow_root or
                block.flex_item or block.text.len != 0 or block.kind != .text or block.aspect_ratio != null or
                block.percent_padding.any() or !std.meta.eql(block.auto_margin, AutoMargins{}) or !std.meta.eql(block.percent_margin, Margins{}))
                return error.UnsupportedOwnedGridCard;
        }
        const parent_grid_template = if (grid_area != null) blocks[container.?].grid_template else null;
        const grid_inline: GridItemAlignment = if (parent_grid_template) |template|
            block.grid_inline_self orelse template.justify_items_inline
        else
            .stretch;
        const grid_block: GridItemAlignment = if (parent_grid_template) |template|
            block.grid_block_self orelse (if (template.align_items_at_center) .center else .stretch)
        else
            .stretch;
        const grid_item_inline_center = grid_inline == .center;
        const grid_item_inline_end = grid_inline == .end;
        const exact_aligned_text = (grid_inline == .start or grid_inline == .end) and
            parent_grid_template.?.justify_items_inline == .end and measuredGridEndText(block);
        const exact_end_text = grid_item_inline_end and exact_aligned_text;
        const grid_item_block_center = grid_block == .center;
        const card_text = if (block.grid_card_text) |align_mode| owned: {
            const host = container orelse return error.UnsupportedOwnedGridCard;
            const heading_scope = block.grid_direct_heading and blocks[host].grid_template != null and
                blocks[host].grid_template.?.pinned_equal_flex_rounding and block.grid_heading_margin_after_64 <= 128 * subpixels_per_px;
            const label_scope = block.grid_direct_decimal_label and !block.grid_direct_heading and
                block.grid_heading_margin_after_64 == 0 and blocks[host].grid_template != null and
                blocks[host].grid_template.?.checked_dual_text_halves;
            const band_scope = completeDirectGridBand(block) and !block.grid_direct_heading and blocks[host].grid_template != null and
                blocks[host].grid_template.?.pinned_equal_flex_rounding;
            const card_scope = !block.grid_direct_heading and block.grid_heading_margin_after_64 == 0 and blocks[host].owned_grid_card_role == .card;
            if (!provedGridCardText(block) or grid_area == null or (!heading_scope and !label_scope and !card_scope and !band_scope) or
                grid_inline != .stretch or grid_block != .stretch) return error.UnsupportedOwnedGridCard;
            break :owned align_mode;
        } else null;
        const replaced_flex: ?GridReplacedFlex.Use = if (block.grid_replaced_flex) |fit| solved: {
            const area = grid_area orelse return error.UnsupportedGridScope;
            if (grid_inline != .stretch or grid_block != .stretch or (fit.host_kind == .flex and !block.flex_item) or block.kind != .text or
                block.text.len != 0 or block.font != null or block.grid_template != null or block.flex_row != null or
                block.grid_flow_contents.len != 0 or block.columns != null or block.rtl_containing or
                block.content_width != null or block.content_height != null or block.relative_height != null or
                block.relative_width != null or block.fractional_width != null or block.intrinsic_width != null or
                block.aspect_ratio != null or block.min_width != null or block.max_width != null or
                block.min_height != null or block.max_height != null or block.flow_parent != null or block.replaced_line != null or
                block.replaced_block_height_64 != null or block.inline_grid_line != null or block.stretch.any() or
                block.percent_padding.any() or block.border_width != 0 or block.border_edges != null or
                !std.meta.eql(block.padding orelse Insets{}, Insets{}) or !std.meta.eql(block.margin, Margins{}) or
                !std.meta.eql(block.percent_margin, Margins{}) or !std.meta.eql(block.auto_margin, AutoMargins{}))
                return error.UnsupportedGridScope;
            break :solved fit.stretch(area.width, area.height) catch return error.UnsupportedGridScope;
        } else null;
        if (grid_item_inline_end and !exact_end_text) {
            // The area provides the anchor, not the width. Do not invent
            // an auto fit-content size or a direction-dependent position.
            if (block.kind != .text or block.text.len != 0 or block.content_width == null or
                block.content_height == null or block.rtl_containing or block.relative_width != null or
                block.relative_height != null or block.fractional_width != null or block.intrinsic_width != null or
                block.aspect_ratio != null or block.min_width != null or block.max_width != null or block.stretch.any() or
                block.percent_padding.any() or block.replaced_line != null or block.flex_row != null or
                block.grid_template != null or block.columns != null or
                !std.meta.eql(block.margin, Margins{}) or !std.meta.eql(block.auto_margin, AutoMargins{}))
                return error.UnsupportedGridScope;
        }
        if (grid_item_inline_center or grid_item_block_center) {
            // Own the centered item's size before anchoring either axis.
            // Inline normal-flow text needs a separate precise fit-content
            // proof before a passive paint leaf may use this path.
            if (block.kind != .text or block.text.len != 0 or block.rtl_containing or
                block.fractional_width != null or block.intrinsic_width != null or block.aspect_ratio != null or
                block.min_width != null or block.max_width != null or block.stretch.any() or block.relative_width != null or
                block.relative_height != null or block.percent_padding.any() or block.replaced_line != null or
                block.flex_row != null or block.grid_template != null or block.columns != null)
                return error.UnsupportedGridScope;
            if (grid_item_inline_center and block.content_width == null) {
                const inset = (block.padding orelse Insets{}).horizontal() +
                    (block.border_edges orelse Insets.uniform(block.border_width)).horizontal();
                block.content_width = if (block.box_sizing == .border_box) inset else 0;
            }
        }
        if (grid_area) |area| {
            if (!grid_item_block_center and card_text == null and block.content_height == null and block.relative_height == null) {
                const height = area.height / subpixels_per_px;
                const border = block.border_edges orelse Insets{ .top = block.border_width, .right = block.border_width, .bottom = block.border_width, .left = block.border_width };
                const inset = (block.padding orelse Insets{}).vertical() + border.vertical();
                block.content_height = switch (block.box_sizing) {
                    .border_box => height,
                    .content_box => std.math.sub(u32, height, inset) catch return error.UnsupportedGridScope,
                };
            }
        }
        if (block.grid_template) |template| {
            if (block.intrinsic_width != null) {
                var end = i + 1;
                while (end < blocks.len and blocks[end].flex_item) : (end += 1) {}
                block.content_width = try fixedGridIntrinsicInline(template, block, blocks[i + 1 .. end]);
                block.intrinsic_width = null;
            }
        }
        if (block.flex_row != null and block.intrinsic_width != null) {
            block.content_width = try fixedFlexMaxContent(block, blocks[i + 1 ..], local);
            block.intrinsic_width = null;
        }
        if (block.stretch.any()) try resolveNormalStretch(blocks, prepared, i, local, &block);
        const flex_basis_64: ?u32 = if (block.flex_item and grid_area == null and fractional_flex_row)
            prepared[container.?].model.exactWidth()
        else
            null;
        const nested_intrinsic = if ((block.intrinsic_width == .fit_content or
            (block.ordinary_max_content_parent and block.intrinsic_width == .max_content)) and block.kind == .text and
            block.flex_row == null and block.grid_template == null and !block.flex_item and opt.margin_collapse != null)
            try fitContentChildren(blocks, i)
        else
            null;
        const owned_column_parent = if (block.flow_parent) |p|
            if (blocks[p].owned_auto_column_gap != null) p else null
        else
            null;
        const passive_containing_end: ?u32 = if (passive_inline) |owner| permitted: {
            if (i != owner.leaf_slot) break :permitted null;
            const parent = block.flow_parent orelse return error.UnsupportedPassiveClipInline;
            if (parent != owner.host_slot or block.id != owner.leaf_source or blocks[parent].id != owner.host_source or
                local.width != prepared[parent].model.content_width or prepared[parent].model.inline_px64 != null or
                !std.meta.eql(prepared[parent].model.content_inset, Insets{}))
                return error.UnsupportedPassiveClipInline;
            // Keep local.width as the actual parent width. This separate
            // bound only certifies the independently authored wider leaf.
            break :permitted opt.width;
        } else null;
        var model = if (passive_containing_end) |limit|
            try modelForBlockWithPassiveLimit(local, block, 0, null, limit)
        else if (owned_column_parent) |p|
            try modelForOwnedColumnItem(local, block, prepared[p].model, blocks[p].owned_auto_column_start)
        else if (block.capped_nested_row) capped: {
            const parent = block.flow_parent orelse return nestedFlexExactHold(20, block.id, 0);
            if (blocks[parent].flow_parent == null or prepared[parent].model.inline_px64 != null or
                block.flex_row == null or block.relative_width != 100 or block.box_sizing != .border_box or
                block.max_width == null or block.max_width.? != .px or block.content_width != null or
                block.min_width != null or block.margin.left != 0 or block.margin.right != 0 or
                !block.auto_margin.left or !block.auto_margin.right or block.percent_padding.any() or
                block.rtl_containing or block.fractional_width != null or block.flow_root)
                return nestedFlexExactHold(21, block.id, blocks[parent].id);
            break :capped try modelFor(local, block);
        } else if (block.flow_parent != null and block.flex_row != null)
            try modelForNestedFlex(local, block, prepared[block.flow_parent.?].model)
        else if (block.fractional_width != null or flex_basis_64 != null)
            try modelForFractional(local, block, flex_basis_64)
        else
            try modelForBlock(local, block, if (definiteRatioInline(block, local))
                try ratioChildMinimum(blocks, i)
            else
                0, nested_intrinsic);
        if (grid_basis_64) |root_basis| {
            var basis_px64 = if (block.flow_parent) |parent| prepared[parent].model.exactWidth() else root_basis;
            if (block.signed_tabs) |signed|
                basis_px64 = std.math.add(u32, basis_px64, (signed.left + signed.right) * subpixels_per_px) catch return error.UnsupportedGridScope;
            const inset = @as(u32, @intCast(block.margin.left + block.margin.right)) + model.content_inset.horizontal();
            if (inset * subpixels_per_px >= basis_px64) return error.UnsupportedGridScope;
            const available_64 = basis_px64 - inset * subpixels_per_px;
            const used_64 = if (block.capped_paragraph_panel) capped: {
                const cap = block.max_width orelse return error.UnsupportedGridScope;
                if (cap != .px or cap.px == 0 or cap.px > max_viewport_axis or inset != 0)
                    return error.UnsupportedGridScope;
                break :capped @min(available_64, cap.px * subpixels_per_px);
            } else available_64;
            model.content_width = used_64 / subpixels_per_px;
            model.inline_px64 = used_64;
        }
        if (definiteFlexInline(&block) != null) {
            const parent = block.admitted_flex_owner orelse return error.UnsupportedFractionalWidthScope;
            if (grid_area != null or parent >= i or container == null or container.? != parent)
                return error.UnsupportedFractionalWidthScope;
            try writeDefiniteFlexPreferred(&block, &blocks[parent], &prepared[parent].model, &model);
        }
        if (block.resolved_inline_basis_64) |basis_64| {
            if (block.flex_item or block.flow_parent != null or block.content_width != null or block.relative_width != null or
                block.fractional_width != null or (block.flex_row != null and !block.precise_ordinary_row and !block.proven_nav_row) or
                (block.text.len != 0 and !block.precise_ordinary_text) or block.rtl_containing or
                local.padding != 0 or local.outer != 0 or ceilPx(basis_64) != local.width)
                return error.UnsupportedFlexDescendantFlow;
            const inset = @as(u32, @intCast(block.margin.left + block.margin.right)) + model.content_inset.horizontal();
            if (inset * subpixels_per_px >= basis_64) return error.UnsupportedFlexDescendantFlow;
            const used_64 = basis_64 - inset * subpixels_per_px;
            model.content_width = used_64 / subpixels_per_px;
            model.inline_px64 = used_64;
        }
        if (block.measured_detached_flex_inline_64) |width_64| {
            if (block.flex_item or block.flex_row == null or block.flow_parent != null or block.text.len != 0 or
                block.content_width != null or block.relative_width != null or block.fractional_width != null or
                width_64 + model.content_inset.horizontal() * subpixels_per_px > local.width * subpixels_per_px)
                return error.UnsupportedFlexDescendantFlow;
            model.content_width = width_64 / subpixels_per_px;
            model.inline_px64 = width_64;
        }
        if (block.nested_max_row and !block.flex_item) {
            const inner = block.measured_nested_row_inline_64 orelse return error.UnsupportedFlexDescendantFlow;
            if (inner + model.content_inset.horizontal() * subpixels_per_px > local.width * subpixels_per_px)
                return error.UnsupportedFlexDescendantFlow;
            model.content_width = inner / subpixels_per_px;
            model.inline_px64 = inner;
        }
        if (replaced_flex) |used| {
            model.content_width = used.inline_64 / subpixels_per_px;
            model.inline_px64 = used.inline_64;
        } else if (card_text != null) {
            const edges = model.content_inset.horizontal() * subpixels_per_px;
            if (grid_area.?.width <= edges) return error.UnsupportedOwnedGridCard;
            const exact = grid_area.?.width - edges;
            model.content_width = exact / subpixels_per_px;
            model.inline_px64 = exact;
        } else if (grid_area) |area| {
            if (area.x % subpixels_per_px != 0 or area.width % subpixels_per_px != 0) {
                const measured_end = parent_grid_template.?.pinned_equal_flex_rounding and definiteEndSnapshotLeaf(block);
                if (prepared[container.?].inline_offset_px64 != 0) return error.UnsupportedFractionalTrack;
                if (exact_aligned_text) {
                    // Defer the fitted width to the actual shaped max-content.
                } else if (measured_end) {
                    // The item's definite width survives; the exact area
                    // endpoint is consumed later by the normal alignment.
                    model.inline_px64 = model.content_width * subpixels_per_px;
                } else {
                    if ((!fractionalGridPaintLeaf(block) and block.grid_flow_contents.len == 0) or
                        grid_inline != .stretch or model.content_inset.horizontal() != 0) return error.UnsupportedFractionalTrack;
                    model.content_width = area.width / subpixels_per_px;
                    model.inline_px64 = area.width;
                }
            }
        }
        const grid_item_at_start = grid_inline == .start;
        if (exact_end_text) {
            const intrinsic = try intrinsicInlineSize(block);
            _ = try grid_end_text.offset(grid_area.?.width, intrinsic.min_64, intrinsic.max_64);
            model.content_width = intrinsic.max_64 / subpixels_per_px;
            model.inline_px64 = intrinsic.max_64;
        }
        if (grid_item_at_start and block.content_width == null and block.relative_width == null and
            block.fractional_width == null and block.intrinsic_width == null)
        {
            const area = grid_area.?;
            if (block.min_width != null or block.max_width != null or block.aspect_ratio != null or block.stretch.any() or
                block.kind != .text or block.rtl_containing or block.percent_padding.any())
                return error.UnsupportedGridScope;
            const intrinsic = try intrinsicInlineSize(block);
            const inset_64 = model.content_inset.horizontal() * subpixels_per_px;
            // Scope: the available grid area contains the entire shaped
            // line. Thus reducing the auto inline size to its one-line
            // max-content contribution never changes row track sizing.
            if (@as(u64, intrinsic.max_64) + inset_64 > area.width) return error.UnsupportedGridScope;
            model.content_width = intrinsic.max_64 / subpixels_per_px;
            model.inline_px64 = intrinsic.max_64;
        }
        const atomic_line: ?inline_grid_text.Used = if (block.inline_grid_line) |outer| line: {
            if (block.content_width != null or block.relative_width != null or block.fractional_width != null or block.intrinsic_width != null or
                block.min_width != null or block.max_width != null or block.content_height != null or block.relative_height != null or
                block.min_height != null or block.max_height != null or block.aspect_ratio != null or block.stretch.any() or
                block.columns != null or block.flex_item or block.flex_row != null or block.grid_template != null or
                block.floating != null or block.clear_float != .none or block.forced_break or block.inline_metric_runs.len != 0 or
                block.kind != .text or block.text.len == 0 or opt.margin_collapse == null or
                !std.meta.eql(block.margin, Margins{}) or block.auto_margin.left or block.auto_margin.right or
                block.border_width != 0 or block.border_edges != null or block.percent_padding.any())
                return error.UnsupportedGridScope;
            const font = block.font orelse return error.UnsupportedGridScope;
            const inner = font.strutExtents() orelse return error.UnsupportedGridScope;
            const shaped = try intrinsicInlineSize(block);
            const p = model.content_inset;
            const used = inline_grid_text.solve(.{
                .available = @intCast(basis * subpixels_per_px),
                .min_content = @intCast(shaped.min_64),
                .max_content = @intCast(shaped.max_64),
                .padding = .{ @intCast(p.top * subpixels_per_px), @intCast(p.right * subpixels_per_px), @intCast(p.bottom * subpixels_per_px), @intCast(p.left * subpixels_per_px) },
                .inner = inner,
                .outer = outer,
            }) orelse return error.UnsupportedGridScope;
            model.content_width = @intCast(@divFloor(used.track_inline, subpixels_per_px));
            model.inline_px64 = @intCast(used.track_inline);
            break :line used;
        } else null;
        const columns: ?multicol.Geometry = if (block.columns) |configuration| blk: {
            if (block.flex_item or block.flex_row != null or block.grid_template != null or block.kind != .text or
                block.aspect_ratio != null or opt.margin_collapse == null or
                block.min_height != null or block.max_height != null or block.relative_height != null)
                return error.UnsupportedMulticolScope;
            break :blk try configuration.geometry(model.content_width);
        } else null;
        if (block.owned_paired_cta_row) |ownership| {
            const parent = container orelse return error.UnsupportedFlexDescendantFlow;
            const host = blocks[parent];
            const row = host.flex_row orelse return error.UnsupportedFlexDescendantFlow;
            const sizing = block.flex_sizing orelse FlexSizing{};
            const verified = PairedCtaLayout.measure(ownership.owner, ownership.anchors, ownership.column_gap_64, ownership.before_64) catch return error.UnsupportedFlexDescendantFlow;
            if (!std.meta.eql(verified, ownership.*) or block.id != ownership.owner.id or
                host.id != ownership.owner.parent or !host.owned_nested_replaced_column or row.direction != .column or row.wrap or row.wrap_reverse or
                !block.flex_item or block.admitted_flex_owner != parent or block.flow_parent != null or grid_area != null or
                block.kind != .text or block.text.len != 0 or block.font != null or block.flex_row != null or
                block.content_width != null or block.relative_width != null or block.fractional_width != null or
                block.min_width != null or block.max_width != null or block.intrinsic_width != null or
                block.content_height != null or block.relative_height != null or block.min_height != null or block.max_height != null or
                block.aspect_ratio != null or block.replaced_column_height_64 != null or block.flex_flow_height_64 != null or
                block.owned_column_flex_text != null or block.percent_padding.any() or model.content_inset.horizontal() != 0 or model.content_inset.vertical() != 0 or
                block.margin.left != 0 or block.margin.right != 0 or block.margin.bottom != 0 or block.margin.top < 0 or
                @as(i64, block.margin.top) * subpixels_per_px != @as(i64, ownership.before_64) or block.auto_margin.left or block.auto_margin.right or
                block.flex_overflow != .visible or sizing.alignment_override != .center or
                sizing.basis != .auto or sizing.grow != 0 or sizing.shrink != 1 or sizing.order != 0 or
                verified.inline_64 > prepared[parent].model.exactWidth())
                return error.UnsupportedFlexDescendantFlow;
            model.inline_px64 = verified.inline_64;
            model.content_width = verified.inline_64 / subpixels_per_px;
        }
        if (block.owned_column_flex_text) |ownership| {
            const parent = container orelse return error.UnsupportedFlexDescendantFlow;
            const host = blocks[parent];
            const row = host.flex_row orelse return error.UnsupportedFlexDescendantFlow;
            const sizing = block.flex_sizing orelse FlexSizing{};
            if (!block.flex_item or block.admitted_flex_owner != parent or block.id != ownership.source or
                host.id != ownership.parent or !host.owned_nested_replaced_column or row.direction != .column or
                row.wrap or row.wrap_reverse or grid_area != null or block.kind != .text or block.flex_row != null or
                block.flow_parent != null or block.text.len == 0 or block.font == null or
                block.white_space != .normal or block.forced_break or block.inline_metric_runs.len != 0 or
                block.content_height != null or block.relative_height != null or block.min_height != null or block.max_height != null or
                block.content_width != null or block.relative_width != null or block.fractional_width != null or
                block.min_width != null or block.intrinsic_width != null or
                block.aspect_ratio != null or block.replaced_column_height_64 != null or block.flex_flow_height_64 != null or
                block.percent_padding.any() or model.content_inset.horizontal() != 0 or
                !std.meta.eql(block.margin, Margins{}) or block.auto_margin.left or block.auto_margin.right or
                block.flex_overflow != .visible or sizing.alignment_override != .center or
                sizing.basis != .auto or sizing.grow != 0 or sizing.shrink != 1 or sizing.order != 0)
                return error.UnsupportedFlexDescendantFlow;
            const font = block.font.?;
            const caption = ownership.kind == .fitting_caption;
            const cap = block.max_width;
            if (caption) {
                // A caption is still real normal text. Its authored max-inline
                // rule and offer keep a real proven single fitted line here.
                if (font.font_px != 32 or lineHeight64(block, local) != 44 * subpixels_per_px or
                    font.alignment != .center or model.content_inset.top != 4 or model.content_inset.bottom != 4 or
                    cap == null or cap.? != .percent or cap.?.percent != 100) return error.UnsupportedFlexDescendantFlow;
            } else if (!((font.font_px == 40 and lineHeight64(block, local) == 3520) or
                (font.font_px == 52 and lineHeight64(block, local) == 4576)) or model.content_inset.vertical() != 0 or cap != null)
                return error.UnsupportedFlexDescendantFlow;
            for (block.text) |ch| if (!std.ascii.isAlphanumeric(ch) and !(caption and ch == ' '))
                return error.UnsupportedFlexDescendantFlow;
            const shape = try intrinsicInlineSize(block);
            if (shape.min_64 == 0 or (!caption and shape.min_64 != shape.max_64) or shape.max_64 > prepared[parent].model.exactWidth())
                return error.UnsupportedFlexDescendantFlow;
            model.content_width = shape.max_64 / subpixels_per_px;
            model.inline_px64 = shape.max_64;
        }
        var text_model = model;
        if (columns) |geometry| text_model.content_width = geometry.width;
        if (grid_area) |area| if (model.content_width + model.content_inset.horizontal() > area.width / subpixels_per_px and
            visible_grid != container)
            return error.UnsupportedGridScope;
        const flex_inline: ?InlineIntrinsic = flex_metrics: {
            if (!block.flex_item or block.text.len == 0) break :flex_metrics null;
            const row = blocks[container orelse return error.InvalidFlex].flex_row orelse break :flex_metrics null;
            if (row.direction != .row and row.direction != .row_reverse) break :flex_metrics null;
            break :flex_metrics intrinsicInlineSize(block) catch |err| switch (err) {
                error.UnsupportedIntrinsicInlineSize => null,
                else => return err,
            };
        };
        if (block.owned_flex_word) |word| {
            const parent = container orelse return error.InvalidFlex;
            const host = blocks[parent];
            const row = host.flex_row orelse return error.InvalidFlex;
            const vertical = row.direction == .column or row.direction == .column_reverse;
            const font = block.font orelse return error.InvalidFlex;
            const ink = font.face.positioned_inline_ink orelse return error.InvalidFlex;
            const strut = font.strutExtents() orelse return error.InvalidFlex;
            const intrinsic = try intrinsicInlineSize(block);
            if (word.source != block.id or word.parent != host.id or block.admitted_flex_owner != parent or
                !block.flex_item or block.kind != .text or block.flow_parent != null or block.flex_row != null or
                block.grid_item != null or block.grid_template != null or block.columns != null or block.rtl_containing or
                block.white_space != .normal or block.overflow_wrap != .normal or block.forced_break or
                block.inline_metric_runs.len != 0 or block.inline_advances_64.len != block.text.len or
                block.flex_overflow != .visible or vertical == block.flex_precise_text or
                !word.matches(.{
                    .min = intrinsic.min_64,
                    .max = intrinsic.max_64,
                    .line = font.advanceY(),
                    .baseline = @intCast(strut[0]),
                    .ink_above = ink.above,
                    .ink_below = ink.below,
                    .ink_right = ink.right,
                }))
                return error.InvalidFlex;
            // The column's cross-size must already have an authored
            // definite basis. No auto-inline or second wrap pass is implied.
            if (vertical and (block.content_width == null or !word.fitsInline(model.exactWidth())))
                return error.InvalidFlex;
            if (!vertical and flex_inline == null) return error.InvalidFlex;
        }
        if (block.flex_overflow != .visible and !block.fit_auto_scroll) {
            const row = if (block.flex_item) blocks[container orelse return error.InvalidFlex].flex_row else null;
            if (row == null or ((row.?.direction != .row and row.?.direction != .row_reverse) and
                (block.aspect_ratio == null or block.text.len != 0)))
                return error.UnsupportedFlexOverflow;
            if (block.text.len != 0) {
                // We do not draw local scrollbars or clip free glyph ink.
                // Admit only certified confined glyph cells and verify that
                // final reflow fits the box, including vertically.
                const font = block.font orelse return error.UnsupportedFlexOverflow;
                if (flex_inline == null or !font.face.tight_cell_ink or font.advanceY() < font.face.ascent_64 + font.face.descent_64)
                    return error.UnsupportedFlexOverflow;
            }
        }
        // Preserve the certified authored text input. The measured
        // block copy can now contain the used row height; that is not
        // an authored height and must not discard its exact inline width.
        var spans = spansFor(if (exact_aligned_text) specified else block, text_model, local);
        const max_columns = text_model.content_width / opt.cell_width;
        var count: usize = 0;
        if (block.replaced_line != null and (!block.flex_item or block.text.len != 0 or block.kind != .text or
            block.flex_row != null or block.flex_flow_height_64 != null or model.content_inset.horizontal() != 0 or
            model.content_inset.vertical() != 0 or block.content_width != null or block.relative_width != null or
            block.content_height != null or block.relative_height != null))
            return error.UnsupportedFlexDescendantFlow;
        if (block.measured_compound_row) |compound| {
            const parent = container orelse return error.UnsupportedFlexDescendantFlow;
            if (!block.flex_item or !blocks[parent].nested_max_row or block.admitted_flex_owner != parent or
                block.text.len != 0 or block.kind != .text or block.flex_row != null or block.flex_flow_height_64 != null or
                block.replaced_line != null or model.content_inset.horizontal() != 0 or model.content_inset.vertical() != 0 or
                block.content_width != null or block.relative_width != null or block.fractional_width != null or
                block.content_height != null or block.relative_height != null or compound.width_64 == 0 or compound.height_64 == 0 or
                compound.width_64 > max_viewport_axis * subpixels_per_px or compound.height_64 > 128 * subpixels_per_px)
                return error.UnsupportedFlexDescendantFlow;
        }
        if (block.replaced_column_height_64) |height| {
            if (height == 0 or height > max_viewport_axis * subpixels_per_px or
                block.kind != .text or block.text.len != 0 or block.content_width == null or
                !block.flex_item or block.flex_row != null or block.grid_template != null or block.grid_item != null or
                block.floating != null or block.clear_float != .none or block.flow_parent != null or block.columns != null or
                block.content_height != null or block.relative_height != null or block.aspect_ratio != null or block.relative_width != null or
                block.min_width != null or block.max_width != null or block.min_height != null or block.max_height != null or
                block.replaced_line != null or block.replaced_block_height_64 != null or block.measured_compound_row != null or
                block.flex_flow_height_64 != null or model.content_inset.horizontal() != 0 or model.content_inset.vertical() != 0)
                return error.InvalidFlex;
        }
        if (block.replaced_block_height_64) |height| {
            if (height == 0 or height > max_viewport_axis * subpixels_per_px or
                block.kind != .text or block.text.len != 0 or block.content_width == null or
                block.flex_item or block.flex_row != null or block.grid_template != null or block.grid_item != null or
                block.floating != null or block.clear_float != .none or block.flow_parent != null or block.columns != null or
                block.content_height != null or block.relative_height != null or block.aspect_ratio != null or
                block.min_height != null or block.max_height != null or block.replaced_line != null or
                block.measured_compound_row != null or block.flex_flow_height_64 != null or model.content_inset.vertical() != 0)
                return error.InvalidMetrics;
        }
        if (block.terminal_block_height_64) |height| {
            if (height == 0 or height > max_viewport_axis * subpixels_per_px or i + 1 != blocks.len or
                block.kind != .text or block.text.len != 0 or block.flow_parent != null or block.flow_root or
                block.flex_item or block.flex_row != null or block.grid_template != null or block.grid_item != null or
                block.floating != null or block.clear_float != .none or block.columns != null or
                block.content_height != null or block.relative_height != null or block.min_height != null or
                block.max_height != null or block.aspect_ratio != null or block.replaced_line != null or
                block.measured_compound_row != null or block.flex_flow_height_64 != null or
                block.replaced_block_height_64 != null or model.content_inset.vertical() != 0 or
                !std.meta.eql(block.margin, Margins{}))
                return error.InvalidMetrics;
        }
        const initial_extent: ?u32 = if (block.owned_initial_block_extent) |extent| initial: {
            const parent = block.flow_parent orelse return error.InvalidMetrics;
            if (extent.source != block.id or extent.parent_source == 0 or extent.parent_source == extent.source or
                parent >= i or blocks[parent].id != extent.parent_source or
                extent.height_64 == 0 or extent.height_64 > max_viewport_axis * subpixels_per_px or
                block.kind != .text or block.text.len != 0 or block.font != null or
                block.flex_item or block.flex_row != null or block.grid_template != null or block.grid_item != null or
                block.floating != null or block.clear_float != .none or block.columns != null or
                block.content_height != null or block.relative_height != null or block.min_height != null or
                block.max_height != null or block.aspect_ratio != null or block.replaced_line != null or
                block.measured_compound_row != null or block.flex_flow_height_64 != null or
                block.replaced_block_height_64 != null or block.terminal_block_height_64 != null or
                block.ordinary_raster_figure != null or block.ordered_grid_picture != null or
                block.owned_grid_nested_content != null or block.intrinsic_width != null or
                block.percent_padding.any())
            {
                if (comptime builtin.os.tag != .freestanding) std.debug.print("Native initial extent source={d} parent={d} fixedHeight={any} relativeHeight={any} styleRoot={any} count={d}\n", .{ block.id, blocks[parent].id, block.content_height, block.relative_height, block.flow_root, block.text.len });
                return error.InvalidMetrics;
            }
            if ((block.auto_margin.left or block.auto_margin.right) and
                !(block.auto_margin.left and block.auto_margin.right and block.relative_width == 100 and
                    block.margin.left == 0 and block.margin.right == 0 and block.box_sizing == .border_box and
                    model.exactWidth() + model.content_inset.horizontal() * subpixels_per_px == prepared[parent].model.exactWidth()))
                return error.InvalidMetrics;
            for (blocks[i + 1 ..]) |child| {
                if (child.flow_parent == i or child.admitted_flex_owner == i or child.grid_owner == i)
                    return error.InvalidMetrics;
            }
            if (extent.role == .contained) {
                if (!block.flow_root or block.margin.top < 0 or block.margin.bottom < 0)
                    return error.InvalidMetrics;
            } else {
                // The footer is ordinary formatting. Its real signed
                // margin and background remain in layout, not containment.
                if (block.flow_root or block.margin.left != 0 or block.margin.right != 0 or model.content_inset.vertical() != 0 or
                    (block.margin.top < 0 and !sourcedFooterOverlap(block)))
                    return error.InvalidMetrics;
                if (sourcedFooterOverlap(block)) {
                    var preceding: ?u32 = null;
                    for (blocks[parent + 1 .. i]) |sibling|
                        if (sibling.flow_parent == parent) {
                            preceding = sibling.id;
                        };
                    if (preceding != extent.preceding_source) return error.InvalidMetrics;
                }
            }
            break :initial extent.height_64;
        } else null;
        const picture_height: ?u32 = if (block.ordered_grid_picture) |fit| picture: {
            const width = grid_basis_64 orelse return error.UnsupportedGridScope;
            if (!block.owned_grid_flow_leaf or block.owned_grid_column_order == null or
                !plainOwnedFlowChild(block) or block.flow_parent != null or block.text.len != 0 or
                block.content_height != null or !std.meta.eql(block.margin, Margins{}) or
                model.content_inset.horizontal() != 0 or model.content_inset.vertical() != 0 or
                model.exactWidth() != width)
                return error.UnsupportedGridScope;
            break :picture try fit.heightFor(width);
        } else null;
        const figure_line: ?u32 = if (block.ordinary_raster_figure) |figure| owned: {
            if (block.kind != .text or block.text.len != 0 or block.flex_item or block.grid_item != null or
                block.grid_template != null or block.flex_row != null or block.flow_root or block.floating != null or
                block.clear_float != .none or block.columns != null or block.owned_grid_flow_leaf or block.flow_parent == null or
                model.content_height != null or model.content_inset.horizontal() != 0 or model.content_inset.vertical() != 0 or
                block.replaced_block_height_64 != null or block.replaced_line != null or picture_height != null or
                block.terminal_block_height_64 != null or !std.meta.eql(block.margin, Margins{}))
                return error.InvalidMetrics;
            break :owned (try figure.used(model.exactWidth())).line_64;
        } else null;
        const nested_grid_height: ?u32 = if (block.owned_grid_nested_content) |nested| measured: {
            const parent = block.flow_parent orelse return error.UnsupportedGridScope;
            // A terminal direct source leaf in the ordinary block sequence.
            // Other role adapters or generic children cannot share its slot.
            switch (nested.role) {
                .nested_in_grid => {
                    if (grid_basis_64 == null or parent >= i or !blocks[parent].owned_grid_flow_leaf or
                        nested.source_id == 0 or nested.parent_id == 0 or nested.source_id == nested.parent_id or
                        block.id != nested.source_id or blocks[parent].id != nested.parent_id or
                        !ownedGridFlowChild(block) or block.disabled or block.text.len != 0 or block.font != null or
                        block.ordered_grid_picture != null or block.ordered_grid_summary or block.owned_grid_column_order != null or
                        block.ordinary_raster_figure != null or block.content_height != null or
                        block.replaced_column_height_64 != null or block.flex_flow_height_64 != null or
                        block.signed_tabs != null or block.clipped_initial_indent != null or
                        !std.meta.eql(block.margin, Margins{}) or model.content_inset.horizontal() != 0 or
                        model.content_inset.vertical() != 0 or model.exactWidth() == 0 or
                        model.exactWidth() != prepared[parent].model.exactWidth())
                        return error.UnsupportedGridScope;
                },
                .ordinary_in_flow => {
                    if (parent >= i or nested.source_id == 0 or nested.parent_id == 0 or nested.source_id == nested.parent_id or
                        block.id != nested.source_id or blocks[parent].id != nested.parent_id or
                        block.disabled or block.text.len != 0 or block.font != null or
                        block.kind != .text or block.columns != null or block.floating != null or
                        block.clear_float != .none or block.flex_item or block.flex_row != null or
                        block.grid_template != null or block.grid_item != null or block.grid_owner != null or block.rtl_containing or
                        block.flow_root or block.aspect_ratio != null or block.percent_padding.any() or
                        block.owned_initial_block_extent != null or block.terminal_block_height_64 != null or
                        block.max_width != null or block.min_width != null or block.max_height != null or block.min_height != null or
                        grid_basis_64 != null or block.owned_grid_flow_leaf or blocks[parent].owned_grid_flow_leaf or
                        blocks[parent].flex_row != null or blocks[parent].grid_template != null or blocks[parent].columns != null or
                        block.margin.left != 0 or block.margin.right != 0 or block.margin.top < 0 or block.margin.bottom < 0 or
                        block.auto_margin.left or block.auto_margin.right or !std.meta.eql(block.percent_margin, Margins{}) or
                        block.ordered_grid_picture != null or block.ordered_grid_summary or block.owned_grid_column_order != null or
                        block.ordinary_raster_figure != null or block.content_height != null or
                        block.replaced_column_height_64 != null or block.flex_flow_height_64 != null or
                        block.signed_tabs != null or block.clipped_initial_indent != null or
                        model.content_inset.horizontal() != 0 or model.content_inset.vertical() != 0 or model.exactWidth() == 0 or
                        model.exactWidth() != prepared[parent].model.exactWidth())
                        return error.UnsupportedGridScope;
                },
            }
            for (blocks[i + 1 ..]) |later|
                if (later.flow_parent == i or later.grid_owner == i or later.admitted_flex_owner == i)
                    return error.UnsupportedGridScope;
            const fit = nested.measure(nested.ctx, .{
                .parent_id = nested.parent_id,
                .source_id = nested.source_id,
                .containing_px64 = prepared[parent].model.exactWidth(),
                .content_px64 = model.exactWidth(),
            }) orelse return error.UnsupportedGridScope;
            if (fit.inline_px64 != model.exactWidth() or fit.block_px64 == 0 or
                fit.block_px64 > max_document_height * subpixels_per_px)
                return error.UnsupportedGridScope;
            break :measured fit.block_px64;
        } else null;
        var content_64: u32 = nested_grid_height orelse figure_line orelse picture_height orelse initial_extent orelse block.terminal_block_height_64 orelse block.replaced_block_height_64 orelse block.replaced_column_height_64 orelse
            (if (block.replaced_line) |line| line.height_64 else if (block.measured_compound_row) |row| row.height_64 else block.flex_flow_height_64 orelse 0);
        if (block.clipped_initial_indent) |indent| {
            const now = block.font orelse return error.UnsupportedTextIndent;
            if (indent >= 0 or block.white_space != .nowrap or
                (block.kind != .text and !block.clipped_control_label) or block.text.len == 0 or
                block.forced_break or columns != null or block.flex_item or block.inline_metric_runs.len != 0 or
                block.replaced_line != null or model.content_height == null)
                return error.UnsupportedTextIndent;
            const right_ink = now.face.clipped_run_right_ink_64 orelse measured: {
                if (!now.face.tight_cell_ink and !now.face.ordinary_cell_ink and now.face.ordinary_single_line_ink == null)
                    return error.UnsupportedTextIndent;
                break :measured (try intrinsicInlineSize(block)).max_64;
            };
            if (@as(i64, indent) * subpixels_per_px + right_ink + model.content_inset.left * subpixels_per_px >= 0)
                return error.UnsupportedTextIndent;
            // The line still consumes its normal block-axis extent even
            // though all of its proved ink lies left of the clipping edge.
            content_64 = if (block.clipped_control_label) 0 else now.advanceY();
        }
        // A flex item's tentative block width isn't its used width. The
        // flex solver reflows supported text after main sizing has finished.
        if (flex_inline == null and block.clipped_initial_indent == null) while (try spans.next()) |span| {
            if (block.font == null and span.end - span.start > max_columns) return error.InvalidMetrics;
            const height = spanExtent(block, span, local).height();
            if (height > max_metric * subpixels_per_px) return error.InvalidMetrics;
            content_64 = std.math.add(u32, content_64, height) catch return error.InputLimit;
            count += 1;
        };
        const line_height_64 = lineHeight64(block, opt);
        // Bound this first visible-line lane to the last certified
        // normal-flow text leaf. Otherwise a later block background can
        // intersect earlier inline ink, which needs phased paint ordering.
        const allow_text_overflow = block.allow_visible_text_overflow and
            i + 1 == blocks.len and block.kind == .text and block.text.len != 0 and block.font != null and
            columns == null and !model.ratio_auto_min and block.floating == null and block.clear_float == .none and
            !block.flow_root and !block.flex_item and block.flex_row == null and block.grid_template == null and
            block.flex_overflow == .visible and opt.margin_collapse != null;
        if (columns == null and !model.ratio_auto_min and !allow_text_overflow) if (model.content_height) |n| {
            if (@as(u64, n) * subpixels_per_px < content_64) return error.InvalidMetrics;
        };
        const column_lines = if (columns) |geometry| try multicol.planLines(
            block.columns.?,
            geometry,
            count,
            line_height_64,
            if (model.content_height) |height| height * subpixels_per_px else null,
        ) else null;
        if (column_lines) |column| content_64 = column.height_64;
        const inset_height = model.content_inset.vertical() * subpixels_per_px;
        const contained_content: ?u32 = if (block.initial_size_containment) |substitute| owned: {
            if (block.kind != .text or block.flow_root or block.flex_item or block.grid_item != null or
                block.flex_row != null or block.grid_template != null or columns != null or
                block.floating != null or block.clear_float != .none or block.flex_overflow != .visible or
                block.relative_height != null or block.aspect_ratio != null or block.replaced_line != null or
                opt.margin_collapse == null or substitute.block_px > max_viewport_axis or
                nested_grid_height != null or figure_line != null or picture_height != null or initial_extent != null or
                block.terminal_block_height_64 != null or block.replaced_block_height_64 != null or
                block.replaced_column_height_64 != null or block.measured_compound_row != null or block.flex_flow_height_64 != null)
                return error.UnsupportedIntrinsicInlineSize;
            // Explicit height remains authored. Only auto block size
            // treats its content as the synthetic intrinsic contribution.
            break :owned if (model.content_height == null) substitute.block_px * subpixels_per_px else null;
        } else null;
        const requested_content = contained_content orelse content_64;
        const box_height_without_overflow = model.height_bounds.clamp(model.content_height, requested_content) + inset_height;
        const extra_ink = box_height_without_overflow - inset_height < content_64;
        if (contained_content != null and extra_ink and !allow_text_overflow)
            return error.InvalidMetrics;
        const text_overflows = allow_text_overflow and extra_ink;
        var box_height_64 = if (text_overflows) box_height_without_overflow else try model.boxHeight64(requested_content);
        if (block.grid_template) |template| {
            var end = i + 1;
            while (end < blocks.len and blocks[end].flex_item) : (end += 1) {}
            if (gridCanOverflow(template, blocks[i + 1 .. end])) visible_grid = i;
            if (block.gap_rule_stage != null and (grid_basis_64 != null or block.flow_parent != null or block.flex_item or
                block.rtl_containing or block.flex_overflow != .visible or block.fractional_width != null))
                return error.UnsupportedGapDecorationGeometry;
            const scope: ?CountedOuterGrid = switch (phases) {
                .counted_outer => |active| active.scope,
                else => null,
            };
            const settled: PreparedGrid = defer_grid: {
                if (scope) |g| if (g.source == block.id) {
                    const parent = block.flow_parent orelse return error.UnsupportedGridScope;
                    if (end != i + 1 or counted_grid_seen) return error.UnsupportedGridScope;
                    counted_grid_seen = true;
                    break :defer_grid .{ .border_height_64 = try measuredScopedGridHeight(g, block, model, blocks[parent], prepared[parent].model) };
                };
                break :defer_grid try prepareGrid(block.id, template, model, blocks[i + 1 .. end], grid_areas[i + 1 .. end], local, block.gap_rule_stage);
            };
            box_height_64 = settled.border_height_64;
            if (settled.tracks_overhang) visible_grid_track_end = i;
        }
        if (atomic_line) |line| if (count != 1 or box_height_64 != line.block_size) return error.UnsupportedGridScope;
        const empty_table_line: ?inline_grid_text.Used = if (block.empty_inline_table_strut) |outer| blk: {
            if (atomic_line != null or count != 0 or block.text.len != 0 or block.kind != .text or
                block.content_width == null or block.content_height == null or block.flow_parent != null or
                block.flex_item or block.grid_template != null or block.columns != null or
                block.floating != null or block.clear_float != .none or block.percent_padding.any() or
                !std.meta.eql(block.margin, Margins{}) or block.auto_margin.left or block.auto_margin.right or
                opt.margin_collapse == null) return error.InvalidMetrics;
            const width_64 = model.exactWidth() + model.content_inset.horizontal() * subpixels_per_px;
            break :blk inline_grid_text.solveKnownAtomic(
                @intCast(basis * subpixels_per_px),
                @intCast(width_64),
                @intCast(box_height_64),
                outer,
            ) orelse return error.InvalidMetrics;
        } else null;
        if (replaced_flex) |used| box_height_64 = used.block_64;
        const card_text_offset: u32 = if (card_text) |alignment| shift: {
            const area = grid_area.?;
            if (area.height < block.grid_heading_margin_after_64 or area.height - block.grid_heading_margin_after_64 < box_height_64)
                return error.UnsupportedOwnedGridCard;
            const stretch_height = area.height - block.grid_heading_margin_after_64;
            const free = stretch_height - box_height_64;
            box_height_64 = stretch_height;
            break :shift switch (alignment) {
                .start => 0,
                .center => free / 2,
                .end => free,
            };
        } else 0;
        if ((block.blockified_grid_text or block.grid_direct_inline_band) and (grid_area == null or count != 1))
            return error.UnsupportedGridScope;
        if ((grid_item_at_start or exact_end_text) and block.text.len != 0 and count != 1)
            return error.UnsupportedGridScope;
        prepared[i] = .{
            .model = model,
            .inline_offset_px64 = if (block.capped_nested_row and
                (local.width - model.content_width - model.content_inset.horizontal()) % 2 != 0) 32 else 0,
            .inline_line = atomic_line orelse empty_table_line,
            .fit_content_children = nested_intrinsic != null,
            .grid_content_offset_64 = card_text_offset,
            .height_64 = if (block.grid_flow_contents.len != 0) grid_area.?.height else box_height_64,
            .line_count = count,
            .text_overflow_edge_64 = if (text_overflows)
                model.content_inset.top * subpixels_per_px + content_64
            else
                null,
            .resolved_percent_padding = if (block.percent_padding.any() or ordinary_math_padding) block.padding else null,
            .flex_inline = flex_inline,
            .columns = columns,
            .column_lines = column_lines,
            .column_decoration = if (column_lines) |p| text: {
                if (p.total == 0) break :text null;
                break :text .{
                    .width = columns.?.width,
                    .pitch = columns.?.pitch,
                    .occupied = p.placement(p.total - 1).column + 1,
                    .content_left = model.content_inset.left,
                    .content_top = model.content_inset.top,
                    .height_64 = p.height_64,
                };
            } else null,
            .used_margin = block.margin,
            .used_before = (MarginStrut{}).include(block.margin.top),
            .used_after = (MarginStrut{}).include64(block.margin.bottom * subpixels_per_px +
                @as(i32, @intCast(block.owned_grid_margin_after_64))),
        };
        if (grid_area) |area| {
            if (box_height_64 > area.height and visible_grid != container) return error.UnsupportedGridScope;
            const parent = container.?;
            if (visible_grid == container or visible_grid_track_end == container) {
                const far_edge: u64 = @as(u64, prepared[parent].model.content_inset.top) * subpixels_per_px + area.y + box_height_64;
                prepared[i].extends_parent = far_edge > prepared[parent].height_64;
            }
            prepared[i].parent = parent;
            const inline_size = model.exactWidth() + model.content_inset.horizontal() * subpixels_per_px;
            if (((grid_item_inline_center or grid_item_inline_end) and inline_size > area.width) or
                (grid_item_block_center and box_height_64 > area.height)) return error.UnsupportedGridScope;
            const inline_shift = if (replaced_flex) |used| used.margin_start_64 else if (exact_end_text)
                try grid_end_text.offset(area.width, inline_size, inline_size)
            else if (grid_item_inline_end) area.width - inline_size else if (grid_item_inline_center) (area.width - inline_size) / 2 else 0;
            const block_shift = if (grid_item_block_center) (area.height - box_height_64) / 2 else 0;
            if ((grid_item_inline_center and (area.width - inline_size) % 2 != 0) or
                (grid_item_block_center and (area.height - box_height_64) % 2 != 0)) return error.UnsupportedFractionalTrack;
            const x_64 = area.x + inline_shift;
            prepared[i].x = prepared[parent].model.content_inset.left + x_64 / subpixels_per_px;
            prepared[i].inline_offset_px64 = @intCast(x_64 % subpixels_per_px);
            prepared[i].y_64 = prepared[parent].model.content_inset.top * subpixels_per_px + area.y + block_shift;
        }
    }
    if (container) |parent| if (blocks[parent].grid_template == null) try finishFlex(parent, blocks.len, blocks, prepared, opt);
    switch (phases) {
        .compatibility => {
            try stageDeferredClearedFloats(blocks, opt, prepared);
            try measureNestedFlow(blocks, opt, prepared);
        },
        .flat_document => {},
        .counted_outer => |work| {
            if (!counted_grid_seen) return error.UnsupportedGridScope;
            const n = blocks.len;
            try stageDeferredClearedFloatsOnScratch(blocks, opt, prepared, work.child_count[0..n], work.only_child[0..n]);
            try measureNestedFlowOnScratch(blocks, opt, prepared, work.parent_bits[0..n], work.ratio_bits[0..n]);
        },
    }
    var flow = try MarginFlow.init(blocks, opt, prepared);
    var floating: floats.Flow = .{ .width = opt.width - 2 * opt.outer };
    var flow_count: usize = 0;
    for (blocks, 0..) |block, i| {
        const item = &prepared[i];
        if (item.deferred_root) |deferred| {
            try resolveDeferredClearedFloat(&flow, &floating, blocks, prepared, opt, i, deferred);
            flow_count += 1;
        } else if (item.deferred_member) {
            // Its formatting-context coordinates were assigned together
            // with the carrier, before any caller-owned output is changed.
        } else if (item.parent orelse block.flow_parent) |parent| {
            if (block.owned_grid_card_role == .card) {
                if (prepared[parent].inline_offset_px64 != 0) return error.UnsupportedOwnedGridCard;
                const extent = try OwnedGridCard.inlineEdges(prepared[parent].x * subpixels_per_px, prepared[parent].model.exactWidth(), @as(u32, @intCast(-block.margin.left)) * subpixels_per_px, opt.width * subpixels_per_px);
                if (extent.width != item.model.exactWidth() + item.model.content_inset.horizontal() * subpixels_per_px)
                    return error.UnsupportedOwnedGridCard;
                item.x = extent.x / subpixels_per_px;
            } else {
                item.x += prepared[parent].x;
            }
            if (blocks[parent].capped_nested_row or (blocks[parent].tab_role != .none and block.tab_role != .none)) {
                const residual = @as(u32, item.inline_offset_px64) + prepared[parent].inline_offset_px64;
                item.x += residual / subpixels_per_px;
                item.inline_offset_px64 = @intCast(residual % subpixels_per_px);
            }
            item.y_64 += prepared[parent].y_64;
        } else {
            const previous_end = flow.y;
            if (try placeBlockWithFloats(&flow, &floating, i, block, item, opt.outer, opt.margin_collapse != null)) {
                if (item.propagated_before and i >= flow.leading_count and item.y_64 < previous_end)
                    return error.UnsupportedNestedFlow;
                flow_count += 1;
            }
        }
        if (@as(u64, item.y_64) + item.height_64 > max_document_height * subpixels_per_px) return error.InputLimit;
        if (item.column_bands != null and item.y_64 % subpixels_per_px != 0)
            return error.UnsupportedColumnGeometry;
        if (item.continuations) |fragments| {
            const continuation_count = 1 + (fragments.remaining_64 - 1) / fragments.capacity_64;
            if (@as(u64, item.x) + @as(u64, continuation_count) * fragments.pitch + item.model.content_width + item.model.content_inset.horizontal() > max_document_height)
                return error.ColumnFragmentLimit;
        }
        if (item.column_lines) |column_lines| if (column_lines.total != 0) {
            const last = column_lines.placement(column_lines.total - 1);
            const offset_x = try item.columns.?.x(last.column);
            // Range-check publication coordinates, including overflow columns.
            if (@as(u64, item.x) + item.model.content_inset.left + offset_x + item.columns.?.width > max_document_height)
                return error.ColumnFragmentLimit;
        };
    }
    for (prepared[0..blocks.len]) |item| {
        if (!item.owned_word_inline_overhang) continue;
        const parent = prepared[item.parent orelse return error.InvalidFlex];
        const left = @as(u64, item.x) * subpixels_per_px + item.inline_offset_px64;
        const right = left + item.model.exactWidth() + item.model.content_inset.horizontal() * subpixels_per_px;
        const bottom = @as(u64, item.y_64) + item.height_64;
        if (right > @as(u64, opt.width) * subpixels_per_px or item.y_64 < parent.y_64 or
            bottom > @as(u64, parent.y_64) + parent.height_64)
            return error.UnsupportedFlexOverflow;
    }
    for (blocks, 0..) |block, i| if (block.fit_auto_scroll) {
        if (block.flex_item or block.flex_row == null or block.flex_row.?.direction != .column or
            block.flex_overflow != .scrollable or block.text.len != 0 or block.flow_parent == null)
            return error.UnsupportedFlexOverflow;
        const host = prepared[i];
        const border = block.border_edges orelse Insets.uniform(block.border_width);
        const left = (@as(u64, host.x) + border.left) * subpixels_per_px;
        const right = @as(u64, host.x) * subpixels_per_px + host.model.exactWidth() +
            (host.model.content_inset.horizontal() - border.right) * subpixels_per_px;
        const top = @as(u64, host.y_64) + border.top * subpixels_per_px;
        const bottom = @as(u64, host.y_64) + host.height_64 - border.bottom * subpixels_per_px;
        for (blocks[i + 1 ..], i + 1..) |descendant, j| {
            const item = prepared[j];
            if (item.parent != i) continue;
            if (descendant.admitted_flex_owner != i or descendant.kind != .text or descendant.text.len != 0 or
                descendant.flex_row != null or descendant.floating != null or item.text_overflow_edge_64 != null or
                item.continuations != null or item.extends_parent or !std.meta.eql(descendant.percent_margin, Margins{}))
                return error.UnsupportedFlexOverflow;
            const x = @as(u64, item.x) * subpixels_per_px + item.inline_offset_px64;
            const y = @as(u64, item.y_64);
            const end_x = x + item.model.exactWidth() + item.model.content_inset.horizontal() * subpixels_per_px +
                @as(u64, @intCast(@max(0, item.used_margin.right))) * subpixels_per_px;
            const end_y = y + item.height_64 + @as(u64, @intCast(@max(0, item.used_margin.bottom))) * subpixels_per_px;
            if (x < left or y < top or end_x > right or end_y > bottom) return error.UnsupportedFlexOverflow;
        }
    };
    var result = try flow.finish(flow_count);
    result.boxes_written = blocks.len;
    for (prepared[0..blocks.len]) |item| {
        result.lines_written += item.line_count;
        if (item.text_overflow_edge_64) |offset| {
            const edge = @as(u64, item.y_64) + offset;
            if (edge > max_document_height * subpixels_per_px) return error.InputLimit;
            result.visible_child_overflow_end_64 = @max(result.visible_child_overflow_end_64 orelse 0, @as(u32, @intCast(edge)));
        }
        if (item.extends_parent) {
            const edge = item.y_64 + item.height_64;
            result.visible_child_overflow_end_64 = @max(result.visible_child_overflow_end_64 orelse 0, edge);
        }
    }
    return result;
}

fn emptyFloatCarrier(block: Block, item: *const Prepared, width: u32) bool {
    return block.neutral_float_flow and item.height_64 == 0 and
        item.model.content_inset.horizontal() == 0 and item.model.content_inset.vertical() == 0 and
        item.model.content_width == width and block.content_width == null and block.relative_width == null and
        block.intrinsic_width == null and block.min_width == null and block.max_width == null and
        block.content_height == null and block.relative_height == null and block.min_height == null and block.max_height == null and
        block.floating == null and !block.flow_root and !block.flex_item and block.flex_row == null and block.grid_template == null and
        block.columns == null and block.aspect_ratio == null and block.kind == .text and block.text.len == 0 and
        !block.auto_margin.left and !block.auto_margin.right and
        item.used_margin.left == 0 and item.used_margin.right == 0 and item.used_margin.bottom == 0 and item.used_margin.top >= 0;
}

/// Recognize the same-BFC chain before local nested layout tries to
/// finalize it. Nothing is moved out of the source tree. Only the initial
/// placement of this narrowly proven geometric dependency is deferred.
fn stageDeferredClearedFloats(blocks: []const Block, opt: Options, prepared: []Prepared) LayoutError!void {
    if (opt.margin_collapse == null) return;
    var child_count: [max_blocks]usize = undefined;
    var only_child: [max_blocks]usize = undefined;
    return stageDeferredClearedFloatsOnScratch(blocks, opt, prepared, child_count[0..blocks.len], only_child[0..blocks.len]);
}

noinline fn stageDeferredClearedFloatsOnScratch(blocks: []const Block, opt: Options, prepared: []Prepared, child_count: []usize, only_child: []usize) LayoutError!void {
    if (opt.margin_collapse == null) return;
    @memset(child_count, 0);
    for (blocks, 0..) |block, index| if (block.flow_parent) |parent| {
        child_count[parent] += 1;
        only_child[parent] = index;
    };
    const width = opt.width - 2 * opt.outer;
    for (blocks, 0..) |block, clearer| {
        if (block.clear_float == .none or child_count[clearer] != 1 or
            !emptyFloatCarrier(block, &prepared[clearer], width))
            continue;
        const floating_child = only_child[clearer];
        const leaf = blocks[floating_child];
        if (leaf.floating == null or child_count[floating_child] != 0 or floating_child != clearer + 1 or
            leaf.clear_float != .none or leaf.flow_root or prepared[floating_child].height_64 == 0 or
            !std.meta.eql(prepared[floating_child].used_margin, Margins{}))
            continue;
        var root = clearer;
        while (blocks[root].flow_parent) |parent| {
            if (parent + 1 != root or child_count[parent] != 1 or
                !emptyFloatCarrier(blocks[parent], &prepared[parent], width) or
                blocks[parent].clear_float != .none or prepared[root].used_margin.top != 0)
                break;
            root = parent;
        }
        if (blocks[root].flow_parent != null) continue;
        _ = try floatOuterWidth(leaf, &prepared[floating_child]);
        prepared[root].deferred_root = .{ .clearer = clearer, .floating_child = floating_child };
        for (prepared[root + 1 .. floating_child + 1]) |*member| member.deferred_member = true;
    }
}

fn resolveDeferredClearedFloat(flow: *MarginFlow, floating: *floats.Flow, blocks: []const Block, prepared: []Prepared, opt: Options, root: usize, deferred: DeferredClear) LayoutError!void {
    // Prior normal flow supplies a non-collapsing anchor. Leading parent
    // margin feedback is a different CSS dependency, not covered here.
    if (flow.all_empty or root < flow.leading_count or flow.pending.negative != 0)
        return error.UnsupportedFloatScope;
    const base = &prepared[root];
    const m = base.used_margin;
    const hypothetical = flow.y + flow.pending.include(m.top).value64();
    if (hypothetical < 0 or hypothetical > max_document_height * subpixels_per_px)
        return error.UnsupportedFloatScope;
    const normal_top: u32 = @intCast(hypothetical);
    const cleared_top = @max(normal_top, floating.clearance(blocks[deferred.clearer].clear_float));
    if (cleared_top > normal_top) {
        // Intervening clearance prevents the cleared margin strut from
        // reaching and collapsing with an ancestor's bottom margin.
        flow.y = cleared_top;
        flow.pending = .{};
        flow.all_empty = false;
    } else {
        _ = try flow.place(root, blocks[root], m, base.used_before, base.used_after, 0);
    }
    for (prepared[root .. deferred.clearer + 1], root..) |*carrier, index| {
        carrier.x = opt.outer;
        carrier.y_64 = if (index == deferred.clearer) cleared_top else normal_top;
        carrier.height_64 = if (index == deferred.clearer) 0 else cleared_top - normal_top;
    }
    const leaf = blocks[deferred.floating_child];
    const projected = &prepared[deferred.floating_child];
    const area = try floating.place(leaf.floating.?, try floatOuterWidth(leaf, projected), projected.height_64, cleared_top, .none);
    projected.x = area.x + opt.outer;
    projected.y_64 = area.y_64;
    projected.extends_parent = projected.model.content_width + projected.model.content_inset.horizontal() != 0;
}

fn floatOuterWidth(block: Block, item: *const Prepared) LayoutError!u32 {
    if (block.relative_width != null or block.content_width == null or block.intrinsic_width != null or
        block.kind != .text or block.columns != null or block.flex_item or block.flex_row != null or block.grid_template != null or
        block.auto_margin.left or block.auto_margin.right or item.used_margin.top < 0 or item.used_margin.bottom < 0 or
        item.used_margin.left < 0 or item.used_margin.right < 0)
        return error.UnsupportedFloatScope;
    const horizontal_margin: u32 = @intCast(item.used_margin.left + item.used_margin.right);
    return item.model.content_width + item.model.content_inset.horizontal() + horizontal_margin;
}

/// Shared root/nested flow. Only ordinary in-flow boxes return true.
fn placeBlockWithFloats(flow: *MarginFlow, floating: *floats.Flow, index: usize, block: Block, item: *Prepared, outer: u32, collapsed: bool) LayoutError!bool {
    const margin = item.used_margin;
    if (item.inline_line) |line| {
        if (!collapsed or floating.clearance(.both) > flow.y) return error.UnsupportedGridScope;
        item.x = item.model.x;
        const top = try flow.place(index, block, margin, item.used_before, item.used_after, @intCast(line.next_block_top));
        item.y_64 = top + @as(u32, @intCast(line.box_top));
        return true;
    }
    if (block.floating) |side| {
        if (!collapsed or block.flow_root) return error.UnsupportedFloatScope;
        const width = try floatOuterWidth(block, item);
        const top = flow.y + flow.pending.value64();
        if (top < 0 or top > max_document_height * subpixels_per_px) return error.UnsupportedFloatScope;
        const margin_height_64: u32 = @as(u32, @intCast(margin.top + margin.bottom)) * subpixels_per_px;
        const area = try floating.place(side, width, item.height_64 + margin_height_64, @intCast(top), block.clear_float);
        item.x = area.x + outer + @as(u32, @intCast(margin.left));
        item.y_64 = area.y_64 + @as(u32, @intCast(margin.top)) * subpixels_per_px;
        return false;
    }
    item.x = item.model.x;
    const float_bottom = floating.clearance(.both);
    if (float_bottom <= flow.y) {
        item.y_64 = try flow.place(index, block, margin, item.used_before, item.used_after, item.height_64);
        return true;
    }
    if (!collapsed or index < flow.leading_count) return error.UnsupportedFloatScope;
    const floor = floating.clearance(block.clear_float);
    const propagated_clear = item.propagated_before and !block.flow_root and item.owns_children and
        item.height_64 != 0 and block.clear_float != .none;
    if ((item.propagated_before or item.used_before.negative != 0) and !propagated_clear)
        return error.UnsupportedFloatScope;
    const top = flow.y + flow.pending.merge(item.used_before).value64();
    if (top > max_document_height * subpixels_per_px) return error.UnsupportedFloatScope;
    // When the parent and its first in-flow child would adjoin, the
    // child's top strut can move both the parent and its preceding float.
    // Any matching float then needs clearance, which separates the edge.
    const leading = flow.opt.margin_collapse.?.before and flow.all_empty;
    const leading_clearance = leading and propagated_clear and floor > flow.y and
        flow.pending.value64() == 0 and floor == float_bottom;
    if (leading and !leading_clearance and item.used_before.value64() != 0)
        return error.UnsupportedFloatScope;
    const needs_clearance = leading_clearance or (floor > flow.y and floor > top);
    var effective = margin;
    var before = item.used_before;
    var requested: u32 = undefined;
    if (needs_clearance) {
        // Clearance compensates the author's margin. If the independent
        // margin would start the parent below its cleared content, a
        // negative child offset is needed and this lane can't publish it.
        if (item.height_64 == 0 or margin.top < 0 or flow.pending.value64() < 0 or
            (!leading_clearance and propagated_clear and
                (flow.y + @max(flow.pending.value64(), margin.top * subpixels_per_px) > floor or
                    (flow.pending.value64() != 0 and item.used_before.negative != 0))))
            return error.UnsupportedFloatScope;
        flow.y = floor;
        flow.pending = .{};
        flow.all_empty = false;
        effective.top = 0;
        before = .{};
        requested = floor;
    } else {
        if (top < 0) return error.UnsupportedFloatScope;
        requested = @intCast(top);
    }
    if (requested < float_bottom) {
        if (!block.flow_root and block.neutral_float_flow and !item.owns_children and
            block.clear_float == .none and block.kind == .text and block.text.len == 0 and
            item.model.content_inset.vertical() == 0 and item.model.content_inset.horizontal() == 0)
        {
            // CSS2 ordinary blocks flow as if the float were not there.
            // An empty unpainted leaf cannot require inline shortening or
            // float-vs-block paint reordering.
            item.y_64 = try flow.place(index, block, effective, before, item.used_after, item.height_64);
            return true;
        }
        if (!block.flow_root) return error.UnsupportedFloatScope;
        if (block.content_width != null) {
            _ = try floatOuterWidth(block, item);
            const border_width = item.model.content_width + item.model.content_inset.horizontal();
            const spot = try floating.avoid(border_width, requested, @intCast(margin.left), floating.width);
            flow.y += spot.y_64 - requested;
            item.x = spot.x + outer;
        } else {
            // An empty auto-width BFC may be remeasured against the actual
            // band. Reject other cases without changing descendant widths.
            if (item.owns_children or item.line_count != 0 or block.text.len != 0 or block.relative_width != null or
                block.intrinsic_width != null or block.aspect_ratio != null or block.auto_margin.left or block.auto_margin.right or
                margin.left < 0 or margin.right < 0 or isPercentage(block.min_width) or isPercentage(block.max_width))
                return error.UnsupportedFloatScope;
            const inset = item.model.content_inset.horizontal();
            const minimum_content = if (block.min_width) |minimum| try widthBound(minimum, block.box_sizing, floating.width, inset) else 0;
            const width_cap = std.math.sub(u32, floating.width, @intCast(margin.right)) catch return error.UnsupportedFloatGeometry;
            const minimum_border = @max(1, minimum_content + inset);
            const spot = try floating.avoid(minimum_border, requested, @intCast(margin.left), width_cap);
            item.model.content_width = @min(item.model.content_width, spot.right - spot.x - inset);
            flow.y += spot.y_64 - requested;
            item.x = spot.x + outer;
        }
    }
    item.y_64 = try flow.place(index, block, effective, before, item.used_after, item.height_64);
    return true;
}

/// Widths are prepared parent-first. Child heights are finalized
/// leaf-first, then each box is translated to its parent's content origin.
/// Still uses MarginFlow for the actual sibling-collapse rules.
fn measureNestedFlow(blocks: []const Block, opt: Options, prepared: []Prepared) LayoutError!void {
    var parents: [max_blocks]bool = undefined;
    var affected: [max_blocks]bool = undefined;
    return measureNestedFlowOnScratch(blocks, opt, prepared, parents[0..blocks.len], affected[0..blocks.len]);
}

noinline fn measureNestedFlowOnScratch(blocks: []const Block, opt: Options, prepared: []Prepared, parents: []bool, affected: []bool) LayoutError!void {
    @memset(parents, false);
    for (blocks) |block| if (block.flow_parent) |p| {
        parents[p] = true;
    };
    var p = blocks.len;
    while (p != 0) {
        p -= 1;
        if (blocks[p].tab_role == .row) {
            try placeOwnedTabStrip(blocks, prepared, p);
            continue;
        }
        if (blocks[p].owned_auto_column_gap) |gap| {
            try placeOwnedAutoColumn(blocks, prepared, p, gap, opt);
            continue;
        }
        if (!parents[p]) continue;
        const owner = &prepared[p];
        if (owner.deferred_root != null or owner.deferred_member) continue;
        owner.owns_children = true;
        if (owner.columns != null) {
            try placeColumnChildren(blocks, p, prepared, parents);
            continue;
        }
        const inset = owner.model.content_inset;
        if (blocks[p].owned_grid_card_role == .carrier) {
            const carrier = blocks[p];
            const list = carrier.flow_parent orelse return error.UnsupportedOwnedGridCard;
            if (blocks[list].owned_grid_card_role != .list or carrier.grid_template != null or carrier.flex_row != null or
                carrier.floating != null or carrier.flow_root or carrier.text.len != 0 or carrier.kind != .text or
                carrier.content_height != null or carrier.relative_height != null or owner.model.height_bounds.min != 0 or
                owner.model.height_bounds.max != null or inset.bottom != 0 or inset.horizontal() != 0 or
                !std.meta.eql(carrier.padding orelse Insets{}, Insets{}) or !std.meta.eql(carrier.margin, Margins{}) or
                !std.meta.eql(carrier.percent_margin, Margins{}) or !std.meta.eql(carrier.auto_margin, AutoMargins{}))
                return error.UnsupportedOwnedGridCard;
            var sole: ?usize = null;
            for (blocks[p + 1 ..], p + 1..) |child, i| {
                if (child.flow_parent != p) continue;
                if (sole != null or child.owned_grid_card_role != .card) return error.UnsupportedOwnedGridCard;
                sole = i;
            }
            const child_slot = sole orelse return error.UnsupportedOwnedGridCard;
            const child = &prepared[child_slot];
            const used = try OwnedGridCard.cardFlow(inset.top * subpixels_per_px, @as(u32, @intCast(-child.used_margin.top)) * subpixels_per_px, child.height_64);
            child.y_64 = used.y;
            owner.height_64 = used.height;
            owner.used_before = (MarginStrut{}).include64(used.collapsed_before);
            owner.propagated_before = used.collapsed_before != 0;
            continue;
        }
        if (blocks[p].owned_grid_card_role == .list) {
            if (blocks[p].grid_template != null or blocks[p].flex_row != null or blocks[p].floating != null or
                blocks[p].flow_root or blocks[p].text.len != 0 or blocks[p].kind != .text)
                return error.UnsupportedOwnedGridCard;
            for (blocks[p + 1 ..]) |child| {
                if (child.flow_parent == p and child.owned_grid_card_role != .carrier)
                    return error.UnsupportedOwnedGridCard;
            }
        }
        var local = opt;
        const flow_root = blocks[p].flow_root;
        const flex_item_edges = if (blocks[p].flow_parent) |parent| blocks[parent].owned_auto_column_gap != null or blocks[parent].signed_tabs != null else false;
        if (blocks[p].floating != null) return error.UnsupportedFloatScope;
        local.margin_collapse = .{
            .before = !flow_root and !flex_item_edges and inset.top == 0,
            .after = !flow_root and !flex_item_edges and inset.bottom == 0 and owner.model.content_height == null,
        };
        var flow: MarginFlow = .{ .opt = local, .y = 0 };
        var first_child: ?usize = null;
        if (local.margin_collapse.?.before) {
            for (blocks[p + 1 ..], p + 1..) |block, i| {
                if (block.flow_parent != p) continue;
                if (block.floating != null) break;
                if (first_child == null) first_child = i;
                flow.leading_count = i + 1;
                flow.leading_margin = flow.leading_margin.merge(prepared[i].used_before);
                if (prepared[i].height_64 != 0 or block.kind != .text or block.text.len != 0 or block.flow_root) break;
                flow.leading_margin = flow.leading_margin.merge(prepared[i].used_after);
            }
        }
        var floating: floats.Flow = .{ .width = owner.model.content_width };
        var overlap_scope = blocks[p].allow_empty_sibling_overlap and blocks[p].flow_parent == null and
            owner.model.content_height == null and owner.model.height_bounds.min == 0 and owner.model.height_bounds.max == null;
        if (overlap_scope) for (blocks[p + 1 ..], p + 1..) |child, i| {
            if (child.flow_parent != p) continue;
            if (!child.allow_empty_sibling_overlap or parents[i]) {
                overlap_scope = false;
                break;
            }
        };
        var empty_overlap = false;
        var previous_in_flow: ?u32 = null;
        for (blocks[p + 1 ..], p + 1..) |block, i| {
            if (block.flow_parent != p) continue;
            const child = &prepared[i];
            const previous_end = flow.y;
            const in_flow = try placeBlockWithFloats(&flow, &floating, i, block, child, 0, true);
            if (in_flow and i >= flow.leading_count and child.y_64 < previous_end and
                (child.propagated_before or child.used_before.negative != 0))
            {
                const ordered_cards = blocks[p].owned_grid_card_role == .list and block.owned_grid_card_role == .carrier and
                    child.used_before.positive == 0 and child.used_before.negative >= -4 * subpixels_per_px and
                    previous_end - child.y_64 <= 4 * subpixels_per_px and child.height_64 >= 4 * subpixels_per_px and floating.count == 0;
                const bound_footer = sourcedFooterOverlap(block) and block.owned_initial_block_extent.?.preceding_source == previous_in_flow and
                    child.used_before.positive == 0 and child.used_before.negative == -subpixels_per_px and
                    previous_end - child.y_64 == subpixels_per_px and child.height_64 > subpixels_per_px and
                    !child.propagated_before and floating.count == 0;
                if (!ordered_cards and !bound_footer) {
                    if (!overlap_scope or child.propagated_before or floating.count != 0) {
                        if (comptime builtin.os.tag != .freestanding) std.debug.print("Native actual overlapping nested flow source={d} parent={d} previous={any} offset64={d} signs={any}\n", .{ block.id, blocks[p].id, previous_in_flow, previous_end - child.y_64, child.used_before });
                        return error.UnsupportedNestedFlow;
                    }
                    empty_overlap = true;
                }
            }
            if (in_flow) previous_in_flow = block.id;
            // The nested flex host's model is already in parent-border
            // space; each leaf still uses the actual row content box.
            if (block.flex_row == null or block.capped_nested_row) child.x += inset.left;
            child.y_64 += inset.top * subpixels_per_px;
        }
        const used = try flow.finish(0);
        var ordinary_height = used.document_height_64 orelse used.document_height * subpixels_per_px;
        if (!flow_root and inset.bottom == 0) if (owner.model.content_height) |height| {
            // The sole stretch-sized child may carry a trailing margin
            // ignored by the sizing equation. Its used border box can
            // fill this definite parent even when its hypothetical margin
            // end extends below; no child paint crosses the parent's edge.
            const limit = height * subpixels_per_px;
            if (flow.y <= limit and ordinary_height > limit) {
                for (blocks[p + 1 ..], p + 1..) |child_block, i| {
                    if (child_block.flow_parent != p or !child_block.stretch.blockAxis() or
                        prepared[i].used_after.value64() <= 0) continue;
                    ordinary_height = @intCast(flow.y);
                    break;
                }
            }
        };
        const float_extent = floating.clearance(.both);
        const children_height = if (flow_root) @max(ordinary_height, float_extent) else ordinary_height;
        // A net-zero strut still carries both signs. Merging its net
        // value would discard a negative contribution when an outer
        // sibling supplies a larger positive margin.
        const escapes_before = used.collapsed_before.positive != 0 or used.collapsed_before.negative != 0;
        if (escapes_before) {
            const first = first_child orelse return error.UnsupportedNestedFlow;
            if (!blocks[p].allow_nested_leading_margin or prepared[first].height_64 == 0)
                return error.UnsupportedNestedFlow;
        }
        // CSS2's tentative auto height excludes a last child's adjoining
        // bottom strut. A binding min-height separates that edge: a positive
        // trailing strut does not propagate below the parent and doesn't
        // change the min-height used size. Child boxes still must fit.
        const bounds = owner.model.height_bounds;
        const can_cap = !flow_root and floating.count == 0 and blocks[p].allow_visible_child_overflow and
            owner.model.content_height == null and bounds.max != null and bounds.max.? != 0 and !owner.model.ratio_auto_min;
        const capped_height = if (can_cap) @max(bounds.min, bounds.max.?) * subpixels_per_px else null;
        const capped = if (capped_height) |value| children_height > value else false;
        const traps_bottom = owner.model.content_height == null and
            (capped or bounds.min * subpixels_per_px > children_height);
        if (used.collapsed_after.value64() != 0 and !traps_bottom) {
            if (bounds.max != null and !can_cap) return error.UnsupportedNestedFlow;
            owner.used_after = owner.used_after.merge(used.collapsed_after);
        }
        if (owner.model.raisesRatioMinimum(children_height)) {
            // Descendant percentages may need a second layout pass after
            // enlarging the ratio-derived definite basis. Never paint with
            // geometry measured against a stale basis.
            @memset(affected, false);
            affected[p] = true;
            for (blocks[p + 1 ..], p + 1..) |block, i| {
                const parent = block.flow_parent orelse continue;
                if (!affected[parent]) continue;
                affected[i] = true;
                if (block.relative_height != null or isPercentage(block.min_height) or isPercentage(block.max_height))
                    return error.UnsupportedAspectRatio;
            }
        }
        const paint_contained = flow_root and blocks[p].clip_contained_child_overflow and owner.model.content_height != null and !capped;
        const allow_overflow = floating.count == 0 and !owner.model.ratio_auto_min and (paint_contained or
            (!flow_root and blocks[p].allow_visible_child_overflow and ((owner.model.content_height orelse 0) > 0 or capped)));
        if (allow_overflow) {
            // Used block height is definite, independently of the measured
            // descendant cursor. Let safe leaves contribute visual overflow
            // without expanding the parent's box or moving its next sibling.
            owner.height_64 = (if (capped) capped_height.? else owner.model.content_height.? * subpixels_per_px) + inset.vertical() * subpixels_per_px;
        } else {
            owner.height_64 = owner.model.boxHeight64(children_height) catch |err| switch (err) {
                error.UnsupportedHeightOverflow => return error.UnsupportedNestedFlow,
                else => return err,
            };
        }
        // An ordinary block may not silently isolate an escaping float.
        if (!flow_root and float_extent > owner.height_64 - inset.vertical() * subpixels_per_px)
            return error.UnsupportedFloatScope;
        if (escapes_before) {
            // A zero-height owner can collapse through its own margins;
            // retain that separately bounded lane rather than guessing.
            if (owner.height_64 == 0) return error.UnsupportedNestedFlow;
            owner.used_before = owner.used_before.merge(used.collapsed_before);
            owner.propagated_before = true;
        }
        const content_end = owner.height_64 - inset.bottom * subpixels_per_px;
        for (blocks[p + 1 ..], p + 1..) |block, i| {
            if (block.flow_parent != p) continue;
            const child = &prepared[i];
            if (@as(u64, child.y_64) + child.height_64 <= content_end) continue;
            const local_scroll = blocks[p].owned_clipped_scrollport;
            if ((!allow_overflow and !empty_overlap) or (parents[i] and !local_scroll) or
                block.kind != .text or (block.text.len != 0 and !local_scroll) or
                block.flex_item or block.flex_row != null or block.grid_template != null or block.columns != null)
                return error.UnsupportedNestedFlow;
            // Zero-area border boxes need not enlarge scrolling overflow.
            child.extends_parent = !paint_contained and !local_scroll and child.height_64 != 0 and
                child.model.content_width + child.model.content_inset.horizontal() != 0;
        }
    }
}

fn placeOwnedTabStrip(blocks: []const Block, prepared: []Prepared, root: usize) LayoutError!void {
    const owner = &prepared[root];
    const row = blocks[root];
    const inset = owner.model.content_inset;
    if (!row.owned_grid_flow_leaf or inset.horizontal() != 0 or inset.top != 0 or owner.model.content_height != null or
        inset.bottom == 0 or row.margin.bottom < 0 or row.tab_gap > 128 or row.text.len != 0)
        return error.UnsupportedGridScope;
    const Measure = struct {
        blocks: []const Block,
        anchors: []const usize,
        fn width(raw: *const anyopaque, content: []const u8) ?u32 {
            const self: *const @This() = @ptrCast(@alignCast(raw));
            for (self.anchors) |i| {
                if (self.blocks[i].text.ptr == content.ptr and self.blocks[i].text.len == content.len) {
                    const shaped = intrinsicInlineSize(self.blocks[i]) catch return null;
                    return shaped.max_64;
                }
            }
            return null;
        }
    };
    var authors: [16]tab_strip.Tab = undefined;
    var sources: [16][3]usize = undefined;
    var anchors: [16]usize = undefined;
    var count: usize = 0;
    var i = root + 1;
    while (i < blocks.len and blocks[i].flow_parent == root) : (i += 3) {
        if (count == authors.len or i + 2 >= blocks.len) return error.UnsupportedGridScope;
        const a = i + 2;
        const link = blocks[a];
        const link_inset = prepared[a].model.content_inset;
        const border = link.border_edges orelse Insets.uniform(link.border_width);
        if (blocks[i].tab_role != .item or blocks[i + 1].tab_role != .wrapper or link.tab_role != .anchor or
            blocks[i + 1].flow_parent != i or link.flow_parent != i + 1 or !link.owned_grid_flow_leaf or
            prepared[i].model.content_inset.horizontal() != 0 or prepared[i].model.content_inset.vertical() != 0 or
            prepared[i + 1].model.content_inset.horizontal() != 0 or prepared[i + 1].model.content_inset.vertical() != 0 or
            link_inset.horizontal() != 0 or link.text.len == 0 or prepared[a].line_count != 1 or
            link.font == null or border.bottom == 0 or link_inset.top < border.top)
            return error.UnsupportedGridScope;
        authors[count] = .{
            .ids = .{ .item = blocks[i].id, .wrapper = blocks[i + 1].id, .link = link.id },
            .label = link.text,
            .line_block_64 = link.font.?.advanceY(),
            .padding_before_64 = link_inset.top * subpixels_per_px,
            .padding_after_64 = (link_inset.bottom - border.bottom) * subpixels_per_px,
            .border_after_64 = border.bottom * subpixels_per_px,
            .margin_after_64 = link.tab_margin_after * @as(i32, subpixels_per_px),
            .nowrap = link.white_space == .nowrap,
        };
        sources[count] = .{ i, i + 1, a };
        anchors[count] = a;
        count += 1;
    }
    for (blocks[i..]) |next| if (next.flow_parent == root) return error.UnsupportedGridScope;
    const ctx: Measure = .{ .blocks = blocks, .anchors = anchors[0..count] };
    var got: [16]tab_strip.UsedTab = undefined;
    const used = tab_strip.measure(.{
        .scrollport_width_64 = owner.model.exactWidth(),
        .start_padding_64 = 0,
        .end_padding_64 = 0,
        .gap_64 = row.tab_gap * subpixels_per_px,
        .row_border_after_64 = inset.bottom * subpixels_per_px,
        .row_margin_after_64 = @as(u32, @intCast(row.margin.bottom)) * subpixels_per_px,
    }, authors[0..count], .{ .ctx = &ctx, .width = Measure.width }, got[0..count]) catch return error.UnsupportedGridScope;
    owner.height_64 = used.row.height;
    owner.owns_children = true;
    for (got[0..count], sources[0..count]) |geometry, indices| {
        for (indices, [_]tab_strip.Rect{ geometry.flex_item, geometry.wrapper, geometry.anchor }, 0..) |at, g, depth| {
            const item = &prepared[at];
            item.x = if (depth == 0) g.x / subpixels_per_px else 0;
            item.inline_offset_px64 = if (depth == 0) @intCast(g.x % subpixels_per_px) else 0;
            item.y_64 = 0;
            item.height_64 = g.height;
            item.model.content_width = g.width / subpixels_per_px;
            item.model.inline_px64 = g.width;
        }
    }
}

fn placeOwnedAutoColumn(blocks: []const Block, prepared: []Prepared, host: usize, gap: u32, opt: Options) LayoutError!void {
    const owner = &prepared[host];
    const source = blocks[host];
    if (opt.margin_collapse == null or gap > max_viewport_axis or source.kind != .text or source.text.len != 0 or
        source.content_height != null or source.relative_height != null or source.min_height != null or source.max_height != null or
        source.flex_item or source.flex_row != null or source.grid_template != null or source.columns != null or source.flow_root or
        source.floating != null or source.clear_float != .none or owner.deferred_root != null or owner.deferred_member)
        return error.UnsupportedNestedFlex;
    const unit = subpixels_per_px;
    const inset = owner.model.content_inset;
    var cursor: u64 = 0;
    var members: usize = 0;
    for (blocks[host + 1 ..], host + 1..) |child, i| {
        if (child.flow_parent != host) continue;
        const item = &prepared[i];
        if (child.kind != .text or child.flex_item or child.flex_row != null or child.grid_item != null or
            child.grid_template != null or child.columns != null or child.floating != null or child.clear_float != .none or
            child.rtl_containing or child.auto_margin.left or child.auto_margin.right or child.percent_margin.top != 0 or child.percent_margin.bottom != 0 or
            child.margin.top < 0 or child.margin.bottom < 0 or item.propagated_before or item.extends_parent or
            item.deferred_root != null or item.deferred_member or item.continuations != null or item.inline_offset_px64 != 0)
            return error.UnsupportedNestedFlex;
        if (members != 0) cursor += @as(u64, gap) * unit;
        // No margin collapse between flex items, not even adjacent zeros
        // carrying internal margin struts. Use the actual outer margins.
        cursor += @as(u64, @intCast(child.margin.top)) * unit;
        const y = cursor + inset.top * unit;
        if (y + item.height_64 > @as(u64, max_document_height) * unit) return error.InputLimit;
        item.x = item.model.x;
        item.y_64 = @intCast(y);
        cursor += item.height_64 + @as(u64, @intCast(child.margin.bottom)) * unit;
        members += 1;
    }
    const height = cursor + inset.vertical() * unit;
    if (height > @as(u64, max_document_height) * unit) return error.InputLimit;
    owner.height_64 = @intCast(height);
    owner.owns_children = members != 0;
}

/// Project a border-box fit into the authored basis so the shared min/max
/// and preferred-size machinery still handles the final cascade constraints.
pub fn stretchValue(available: u32, margin_before: i64, margin_after: i64, border_padding: u32, sizing: BoxSizing) LayoutError!u32 {
    const fit = @max(border_padding, @as(i64, available) - margin_before - margin_after);
    if (fit > max_viewport_axis) return error.UnsupportedStretchScope;
    const border_size: u32 = @intCast(fit);
    return if (sizing == .border_box) border_size else border_size - border_padding;
}

fn resolveNormalStretch(blocks: []const Block, prepared: []Prepared, index: usize, local: Options, block: *Block) LayoutError!void {
    if (local.margin_collapse == null or block.kind != .text or block.flex_item or block.flex_row != null or
        block.grid_template != null or block.columns != null or block.floating != null or
        block.clear_float != .none or block.flow_root or block.aspect_ratio != null)
        return error.UnsupportedStretchScope;
    for (blocks[index + 1 ..]) |other| {
        if (other.flow_parent == index) return error.UnsupportedStretchScope;
    }
    const stretch = block.stretch;
    const pad = block.padding orelse Insets.uniform(local.padding);
    const border = block.border_edges orelse Insets.uniform(block.border_width);
    if (stretch.inlineAxis()) {
        const size = try stretchValue(local.width - 2 * local.outer, block.margin.left, block.margin.right, pad.horizontal() + border.horizontal(), block.box_sizing);
        if (stretch.width) block.content_width = size;
        if (stretch.min_width) block.min_width = .{ .px = size };
        if (stretch.max_width) block.max_width = .{ .px = size };
    }
    if (stretch.blockAxis()) {
        if (local.containing_height) |height| {
            var top = block.margin.top;
            var bottom = block.margin.bottom;
            if (top != 0 or bottom != 0) {
                const parent = block.flow_parent orelse return error.UnsupportedStretchScope;
                if (blocks[parent].flow_root or top < 0 or bottom < 0) return error.UnsupportedStretchScope;
                // Project adjoining edges only for an isolated in-flow
                // child. Intervening siblings or BFC rules require the
                // full margin-ignoring algorithm, not a guessed basis.
                for (blocks[parent + 1 ..], parent + 1..) |other, j| {
                    if (j != index and other.flow_parent == parent) return error.UnsupportedStretchScope;
                }
                const inset = prepared[parent].model.content_inset;
                if (inset.top == 0) top = 0;
                if (inset.bottom == 0) bottom = 0;
            }
            const size = try stretchValue(height, top, bottom, pad.vertical() + border.vertical(), block.box_sizing);
            if (stretch.height) block.content_height = size;
            if (stretch.min_height) block.min_height = .{ .px = size };
            if (stretch.max_height) block.max_height = .{ .px = size };
        }
        // An indefinite basis supplies no length (preferred auto,
        // unconstrained maximum, automatic minimum).
    }
    block.stretch = .{};
}

fn isPercentage(value: ?Width) bool {
    return if (value) |size| size == .percent else false;
}

/// This lane admits only boxes which stay whole. In particular don't
/// publish a moved/clipped approximation for a breakable descendant whose
/// continuation would need another physical fragment.
fn placeColumnChildren(blocks: []const Block, p: usize, prepared: []Prepared, parents: []const bool) LayoutError!void {
    const owner = &prepared[p];
    const geometry = owner.columns.?;
    const configuration = blocks[p].columns.?;
    if (owner.line_count != 0) return error.UnsupportedMulticolScope;
    var ordered: [max_blocks]usize = undefined;
    var items: [max_blocks]multicol.FlowItem = undefined;
    var count: usize = 0;
    var has_spanner = false;
    for (blocks[p + 1 ..], p + 1..) |block, i| {
        if (block.flow_parent != p) continue;
        const child = &prepared[i];
        has_spanner = has_spanner or block.column_spanner;
        const available = if (block.column_spanner) owner.model.content_width else geometry.width;
        if (parents[i] or child.columns != null or block.flex_row != null or block.grid_template != null or
            block.flex_item or (!block.column_spanner and (child.used_margin.top != 0 or child.used_margin.bottom != 0)) or
            child.used_margin.left < 0 or child.used_margin.right < 0 or
            (!block.column_spanner and child.model.x + child.model.content_width + child.model.content_inset.horizontal() > available))
            return error.UnsupportedMulticolScope;
        if (block.column_spanner and (block.kind != .text or block.break_before != .auto or block.break_after != .auto or
            block.floating != null or block.clear_float != .none or block.rtl_containing or child.continuations != null or
            child.used_margin.top < 0 or child.used_margin.bottom < 0 or
            (child.height_64 == 0 and (child.used_margin.top != 0 or child.used_margin.bottom != 0))))
            return error.UnsupportedMulticolScope;
        ordered[count] = i;
        items[count] = .{
            .height_64 = child.height_64,
            .before = block.break_before,
            .after = block.break_after,
            .sliceable = block.plain_column_slice and !block.avoid_inner_break and
                block.kind == .text and child.line_count == 0 and child.model.content_inset.vertical() == 0,
        };
        count += 1;
    }
    const fixed_64 = if (owner.model.content_height) |height| height * subpixels_per_px else null;
    if (!has_spanner) {
        const band = try placeColumnGroup(blocks, p, prepared, ordered[0..count], items[0..count], configuration, geometry, fixed_64, 0);
        owner.height_64 = try owner.model.boxHeight64(band.height_64);
        owner.column_decoration = band;
        return;
    }

    // A spanner closes the previous set, which balances even under
    // column-fill:auto. Relate each rule band to its own used extent.
    if (owner.model.height_bounds.min != 0 or owner.model.height_bounds.max != null)
        return error.UnsupportedMulticolScope;
    // This first compositor lane paints integer CSS-pixel bands.
    // Fractional edges need Chromium's separate fragment paint snapping,
    // so do not publish SVG antialias seams as certified first frames.
    for (ordered[0..count]) |index| {
        const block = blocks[index];
        const child = &prepared[index];
        if (child.height_64 % subpixels_per_px != 0) return error.UnsupportedColumnGeometry;
        if (child.line_count != 0) {
            const face = (block.font orelse return error.UnsupportedColumnGeometry).face;
            if (!face.tight_cell_ink or face.ascent_64 % subpixels_per_px != 0 or face.descent_64 % subpixels_per_px != 0)
                return error.UnsupportedColumnGeometry;
        }
    }
    var bands: ColumnBands = .{};
    var y_64: u32 = 0;
    var pending_margin: u32 = 0;
    var start: usize = 0;
    for (0..count + 1) |j| {
        if (j != count and !blocks[ordered[j]].column_spanner) continue;
        if (j != start) {
            // Margins of a spanner cannot adjoin the interior margins of a
            // column formatting context. Discharge the pending margin once.
            y_64 = std.math.add(u32, y_64, pending_margin) catch return error.ColumnFragmentLimit;
            pending_margin = 0;
            var effective = configuration;
            if (j < count) effective.fill = .balance;
            var set_geometry = geometry;
            const room_64: ?u32 = if (j < count)
                null // A fitting prefix balances independently of box height.
            else if (fixed_64) |size| room: {
                if (y_64 >= size) return error.UnsupportedMulticolScope;
                break :room size - y_64;
            } else room: {
                if (effective.fill == .auto) {
                    // Without a finite fragmentainer, the trailing
                    // sequential set fills only its first column. Its
                    // column width and pitch still come from the authored
                    // multi-column geometry, not a resized containing box.
                    for (items[start..j]) |item| {
                        if (item.before == .column or item.after == .column) return error.UnsupportedMulticolScope;
                    }
                    set_geometry.count = 1;
                }
                break :room null;
            };
            const band = try placeColumnGroup(blocks, p, prepared, ordered[start..j], items[start..j], effective, set_geometry, room_64, y_64);
            if (band.height_64 % subpixels_per_px != 0) return error.UnsupportedColumnGeometry;
            try bands.append(band);
            y_64 = std.math.add(u32, y_64, band.height_64) catch return error.ColumnFragmentLimit;
        }
        if (j == count) break;
        const spanner = &prepared[ordered[j]];
        const top_margin = @as(u32, @intCast(spanner.used_margin.top)) * subpixels_per_px;
        y_64 = std.math.add(u32, y_64, @max(pending_margin, top_margin)) catch return error.ColumnFragmentLimit;
        spanner.x = owner.model.content_inset.left + spanner.model.x;
        spanner.y_64 = std.math.add(u32, owner.model.content_inset.top * subpixels_per_px, y_64) catch return error.ColumnFragmentLimit;
        y_64 = std.math.add(u32, y_64, spanner.height_64) catch return error.ColumnFragmentLimit;
        pending_margin = @as(u32, @intCast(spanner.used_margin.bottom)) * subpixels_per_px;
        start = j + 1;
    }
    y_64 = std.math.add(u32, y_64, pending_margin) catch return error.ColumnFragmentLimit;
    if (fixed_64) |fixed| if (y_64 > fixed) return error.UnsupportedMulticolScope;
    owner.height_64 = try owner.model.boxHeight64(fixed_64 orelse y_64);
    owner.column_bands = bands;
}

fn placeColumnGroup(
    blocks: []const Block,
    p: usize,
    prepared: []Prepared,
    ordered: []const usize,
    items: []const multicol.FlowItem,
    configuration: multicol.Columns,
    geometry: multicol.Geometry,
    fixed_64: ?u32,
    set_offset_64: u32,
) LayoutError!ColumnDecoration {
    const owner = &prepared[p];
    const top_64 = std.math.add(u32, owner.model.content_inset.top * subpixels_per_px, set_offset_64) catch return error.ColumnFragmentLimit;
    var result: [max_blocks]multicol.Placement = undefined;
    if (ordered.len == 1) {
        const index = ordered[0];
        const block = blocks[index];
        const child = &prepared[index];
        if (block.transparent_column_text) |fragment| {
            const font = block.font orelse return error.UnsupportedMulticolScope;
            if (block.kind != .text or child.line_count == 0 or child.model.content_width != geometry.width or child.model.x != 0 or
                child.used_margin.left != 0 or child.used_margin.right != 0 or
                child.model.content_inset.horizontal() != 0 or child.model.content_inset.vertical() != 0 or
                child.model.content_height != null or child.model.height_bounds.min != 0 or child.model.height_bounds.max != null or
                block.floating != null or block.clear_float != .none or
                block.flex_overflow != .visible or block.break_before != .auto or block.break_after != .auto or block.avoid_inner_break or
                block.inline_metric_runs.len != 0 or block.inline_advances_64.len != 0 or !font.face.tight_cell_ink or
                font.advanceY() < font.face.ascent_64 + font.face.descent_64)
                return error.UnsupportedMulticolScope;
            var effective = configuration;
            effective.widows = fragment.widows;
            effective.orphans = fragment.orphans;
            const flow = try multicol.planLines(effective, geometry, child.line_count, font.advanceY(), fixed_64);
            child.height_64 = flow.height_64;
            child.columns = geometry;
            child.column_lines = flow;
            child.x = owner.model.content_inset.left;
            child.y_64 = top_64;
            return .{
                .width = geometry.width,
                .pitch = geometry.pitch,
                .occupied = flow.placement(flow.total - 1).column + 1,
                .content_left = owner.model.content_inset.left,
                .content_top = owner.model.content_inset.top,
                .height_64 = flow.height_64,
                .set_offset_64 = set_offset_64,
            };
        }
    }
    const used = try multicol.placeChildren(configuration, geometry, items, fixed_64, result[0..ordered.len]);
    for (ordered, result[0..ordered.len], 0..) |index, fragment, j| {
        const child = &prepared[index];
        if (j != 0) {
            const prior = result[j - 1];
            const forced = items[j - 1].after == .column or items[j].before == .column;
            const continued = prepared[ordered[j - 1]].continuations;
            // A successor can share the final physical column of a split
            // box even when their initial fragment columns differ.
            const prior_final_column = if (continued) |sequence|
                prior.column + 1 + (sequence.remaining_64 - 1) / sequence.capacity_64
            else
                prior.column;
            if (prior_final_column != fragment.column and !forced and !items[j].sliceable and !blocks[index].avoid_inner_break and blocks[index].kind == .text) {
                // A default breakable box may have needed a continuation.
                // No such box may be reclassified as atomic just to fit.
                const prior_end = if (continued) |sequence| blk: {
                    const trailing = sequence.remaining_64 % sequence.capacity_64;
                    break :blk if (trailing == 0) sequence.capacity_64 else trailing;
                } else @as(u64, prior.y_64) + items[j - 1].height_64;
                if (prior_end < used.column_64 and child.height_64 != 0) return error.UnsupportedMulticolScope;
            }
        }
        child.x = owner.model.content_inset.left + try geometry.x(fragment.column) + child.model.x;
        child.y_64 = std.math.add(u32, top_64, fragment.y_64) catch return error.ColumnFragmentLimit;
        const in_first = used.column_64 - fragment.y_64;
        if (child.height_64 > in_first) {
            if (!items[j].sliceable or used.column_64 == 0) return error.UnsupportedMulticolScope;
            child.continuations = .{
                .pitch = geometry.pitch,
                .capacity_64 = used.column_64,
                .remaining_64 = child.height_64 - in_first,
                .first_consumed_64 = fragment.y_64,
            };
            child.height_64 = in_first;
        }
    }
    return .{
        .width = geometry.width,
        .pitch = geometry.pitch,
        .occupied = used.occupied,
        .content_left = owner.model.content_inset.left,
        .content_top = owner.model.content_inset.top,
        .height_64 = used.content_64,
        .set_offset_64 = set_offset_64,
    };
}

/// Bounded CSS block flow. The same state machine
/// supplies preflight and publication. A self-collapsing empty box is still
/// assigned its CSS border-box position, but does not advance the flow.
const MarginFlow = struct {
    opt: Options,
    y: i64,
    pending: MarginStrut = .{},
    leading_count: usize = 0,
    leading_margin: MarginStrut = .{},
    all_empty: bool = true,

    fn init(blocks: []const Block, opt: Options, prepared: []const Prepared) LayoutError!MarginFlow {
        var result: MarginFlow = .{ .opt = opt, .y = opt.outer * subpixels_per_px };
        const policy = opt.margin_collapse orelse return result;
        if (!policy.before) return result;
        for (blocks, 0..) |block, index| {
            if (block.flow_parent != null or prepared[index].parent != null) continue;
            if (block.floating != null) {
                // Do not collapse float margins or look past them when
                // deciding leading clearance for a following flow box.
                break;
            }
            result.leading_margin = result.leading_margin.merge(prepared[index].used_before);
            result.leading_count = index + 1;
            if (block.kind != .text or block.text.len != 0 or block.flex_row != null or block.flow_root or prepared[index].height_64 != 0) break;
            result.leading_margin = result.leading_margin.merge(prepared[index].used_after);
        }
        return result;
    }

    fn place(self: *MarginFlow, index: usize, block: Block, margin: Margins, before: MarginStrut, after: MarginStrut, height_64: u32) LayoutError!u32 {
        const collapsed = self.opt.margin_collapse != null;
        const through = collapsed and block.kind == .text and block.text.len == 0 and block.flex_row == null and !block.flow_root and height_64 == 0;
        const leading = collapsed and index < self.leading_count;
        const y = if (!collapsed)
            self.y + @as(i64, margin.top) * subpixels_per_px
        else if (leading)
            self.y
        else
            self.y + self.pending.merge(before).value64();
        if (through) {
            if (!leading) self.pending = self.pending.merge(before).merge(after);
        } else {
            self.all_empty = false;
            self.pending = after;
            self.y = y + height_64;
            if (!collapsed) self.y += (@as(i64, margin.bottom) + self.opt.gap) * subpixels_per_px;
        }
        if (y < 0 or y > max_document_height * subpixels_per_px or self.y > (@as(i64, max_document_height) + self.opt.gap) * subpixels_per_px)
            return error.InputLimit;
        return @intCast(y);
    }

    fn finish(self: MarginFlow, count: usize) LayoutError!Result {
        const policy = self.opt.margin_collapse;
        const raw_height = if (policy) |collapse|
            self.y + if (collapse.after) @as(i64, 0) else self.pending.value64()
        else if (count != 0)
            self.y + self.opt.outer * subpixels_per_px - self.opt.gap * subpixels_per_px
        else
            0;
        const height = @max(0, raw_height);
        if (height > max_document_height * subpixels_per_px) return error.InputLimit;
        return .{
            .boxes_written = count,
            .lines_written = 0,
            .document_height = ceilPx(@intCast(height)),
            .document_height_64 = if (height % subpixels_per_px != 0) @intCast(height) else null,
            .collapsed_before = self.leading_margin,
            .collapsed_after = if (policy != null and policy.?.after) self.pending else .{},
            .collapses_through = policy != null and policy.?.before and policy.?.after and self.all_empty,
        };
    }
};

const BoxModel = struct {
    inline_px64: ?u32 = null,

    x: u32 = 0,
    content_inset: Insets,
    content_width: u32,
    content_height: ?u32,
    height_bounds: HeightBounds = .{},
    ratio_auto_min: bool = false,
    fn exactWidth(self: BoxModel) u32 {
        return self.inline_px64 orelse self.content_width * subpixels_per_px;
    }

    fn boxHeight64(model: BoxModel, content_64: u32) LayoutError!u32 {
        // For this admitted normal-flow profile the measured in-flow
        // content is the block-axis automatic minimum. Overflow/clipping
        // with an explicit smaller minimum remains outside the profile.
        if (model.raisesRatioMinimum(content_64)) {
            if (model.height_bounds.max) |max| if (content_64 > max * subpixels_per_px)
                return error.UnsupportedHeightOverflow;
            return content_64 + model.content_inset.vertical() * subpixels_per_px;
        }
        const used = try model.height_bounds.used(model.content_height, content_64);
        return used + model.content_inset.vertical() * subpixels_per_px;
    }

    fn raisesRatioMinimum(model: BoxModel, content_64: u32) bool {
        return model.ratio_auto_min and content_64 > model.content_height.? * subpixels_per_px;
    }
};

fn innerSize(authored: ?u32, sizing: BoxSizing, padding: u32) LayoutError!?u32 {
    const size = authored orelse return null;
    if (size > max_viewport_axis) return error.InvalidMetrics;
    return switch (sizing) {
        .content_box => size,
        .border_box => std.math.sub(u32, size, padding) catch error.InvalidMetrics,
    };
}

pub const HeightBounds = struct {
    min: u32 = 0,
    max: ?u32 = null,

    pub fn resolve(min: ?Width, max: ?Width, basis: ?u32, sizing: BoxSizing, inset: u32) LayoutError!HeightBounds {
        return .{
            .min = (try resolveHeightBound(min, basis, sizing, inset)) orelse 0,
            .max = try resolveHeightBound(max, basis, sizing, inset),
        };
    }

    pub fn definite(self: HeightBounds, height: ?u32) ?u32 {
        const value = height orelse return null;
        return @max(self.min, @min(self.max orelse value, value));
    }

    fn clamp(self: HeightBounds, height: ?u32, content_64: u32) u32 {
        const tentative = if (height) |px| px * subpixels_per_px else content_64;
        return @max(self.min * subpixels_per_px, @min(if (self.max) |px| px * subpixels_per_px else tentative, tentative));
    }

    pub fn used(self: HeightBounds, height: ?u32, content_64: u32) LayoutError!u32 {
        const result = self.clamp(height, content_64);
        if (result < content_64) return error.UnsupportedHeightOverflow;
        return result;
    }
};

pub fn resolveHeightBound(value: ?Width, basis: ?u32, sizing: BoxSizing, inset: u32) LayoutError!?u32 {
    const size = value orelse return null;
    const px = switch (size) {
        .px => |n| n,
        // An indefinite normal-flow containing block cannot supply a
        // percentage height: preferred becomes auto, min zero, max none.
        .percent => |n| try percentageWidth(n, basis orelse return null),
    };
    if (px > max_viewport_axis) return error.InvalidMetrics;
    return if (sizing == .border_box) px -| inset else px;
}

fn percentageWidth(percent: u32, containing_width: u32) LayoutError!u32 {
    if (percent > max_viewport_axis) return error.InvalidMetrics;
    const scaled = @as(u64, percent) * containing_width;
    // This compositor has integral coordinates; reject rather than silently round.
    if (scaled % 100 != 0 or scaled / 100 > max_viewport_axis) return error.InvalidMetrics;
    return @intCast(scaled / 100);
}

fn widthBound(bound: Width, sizing: BoxSizing, containing_width: u32, inset: u32) LayoutError!u32 {
    const width = switch (bound) {
        .px => |value| value,
        .percent => |value| try percentageWidth(value, containing_width),
    };
    if (width > max_viewport_axis) return error.InvalidMetrics;
    return if (sizing == .border_box) width -| inset else width;
}

fn applyOrdinaryInlineMath(block: *Block, recipe: *const OrdinaryInlineMath.Recipe, basis: u32, default_padding: u32) LayoutError!void {
    if (recipe.width != null and (block.content_width != null or block.relative_width != null or block.fractional_width != null) or
        recipe.minimum != null and block.min_width != null or recipe.maximum != null and block.max_width != null)
        return error.InvalidMetrics;
    if (recipe.width) |t| block.content_width = @intCast(t.used(basis, max_viewport_axis, true) catch return error.UnsupportedFractionalWidthScope);
    if (recipe.minimum) |t| block.min_width = .{ .px = @intCast(t.used(basis, max_viewport_axis, true) catch return error.UnsupportedFractionalWidthScope) };
    if (recipe.maximum) |t| block.max_width = .{ .px = @intCast(t.used(basis, max_viewport_axis, true) catch return error.UnsupportedFractionalWidthScope) };
    var padding = block.padding orelse Insets.uniform(default_padding);
    inline for (.{ "top", "right", "bottom", "left" }, 0..) |side, index| {
        if (recipe.margin[index]) |t| {
            if (@field(block.margin, side) != 0 or @field(block.percent_margin, side) != 0) return error.InvalidMetrics;
            const used = t.used(basis, max_viewport_axis, false) catch return error.UnsupportedFractionalMargin;
            // Existing standards-body overlap checks run on authored
            // integral margins before this late join. Do not let the
            // pending representation bypass their negative-margin fence.
            if (used < 0) return error.UnsupportedFractionalMargin;
            @field(block.margin, side) = @intCast(used);
        }
        if (recipe.padding[index]) |t| {
            if (@field(block.percent_padding, side) != null) return error.InvalidMetrics;
            @field(padding, side) = @intCast(t.used(basis, max_viewport_axis, true) catch return error.UnsupportedFractionalWidthScope);
        }
    }
    if (block.padding != null or !std.meta.eql(recipe.padding, @as([4]?OrdinaryInlineMath.Term, @splat(null))))
        block.padding = padding;
    block.ordinary_inline_math = null;
}

fn resolveMarginPercentage(length: anytype, percent: @TypeOf(length), width: u32) LayoutError!@TypeOf(length) {
    if (percent == 0) return length;
    if (length != 0) return error.InvalidMetrics;
    const scaled = @as(i64, percent) * width;
    if (@mod(scaled, 100) != 0) return error.UnsupportedFractionalMargin;
    const used = @divExact(scaled, 100);
    if (@abs(used) > max_viewport_axis) return error.InvalidMetrics;
    return @intCast(used);
}

fn modelForFractional(opt: Options, block: Block, containing_px64: ?u32) LayoutError!BoxModel {
    if ((block.text.len != 0 and !(block.flex_item and block.flex_precise_text and block.font != null)) or
        ((block.auto_margin.left or block.auto_margin.right or block.max_width != null) and !block.fractional_track_leaf) or
        block.min_width != null or block.aspect_ratio != null or
        block.stretch.any() or block.intrinsic_width != null or block.percent_padding.any())
        return error.UnsupportedFractionalWidthScope;
    const basis = containing_px64 orelse (opt.width - 2 * opt.outer) * subpixels_per_px;
    const authored: ?u32 = if (block.fractional_width) |width| blk: {
        if (block.content_width != null or block.relative_width != null) return error.InvalidMetrics;
        break :blk try width.resolve(basis);
    } else if (block.relative_width) |percent| (try (FractionalWidth{ .significand = @as(u64, percent) * 10, .scale = 1, .unit = .percent }).resolve(basis)) else null;
    var projected = block;
    projected.fractional_width = null;
    if (authored) |raw| {
        projected.relative_width = null;
        projected.content_width = raw / subpixels_per_px;
    }
    var model = try modelFor(opt, projected);
    if (authored) |raw| {
        const inset = model.content_inset.horizontal() * subpixels_per_px;
        const width = if (block.box_sizing == .border_box) raw -| inset else raw;
        const available_px64 = @as(i64, basis) -
            (@as(i64, model.content_inset.horizontal()) + block.margin.left + block.margin.right) * subpixels_per_px;
        if (!block.flex_item and width > available_px64) return error.InvalidMetrics;
        model.inline_px64 = width;
    }
    return model;
}

/// Measure the auto-width flex carrier using its parent's content width,
/// but represent its signed origin in the parent's nonnegative border space.
/// A negative physical margin can borrow only the corresponding parent
/// padding, never cross the border or require negative document coordinates.
fn modelForOwnedColumnItem(opt: Options, block: Block, parent: BoxModel, start: bool) LayoutError!BoxModel {
    if (parent.inline_px64 != null or block.percent_padding.any() or !std.meta.eql(block.percent_margin, Margins{}) or
        block.auto_margin.left or block.auto_margin.right or block.rtl_containing or block.aspect_ratio != null or
        block.flow_root or block.fractional_width != null or block.relative_width != null or block.stretch.any() or
        block.min_width != null or block.max_width != null or block.intrinsic_width != null)
        return error.UnsupportedNestedFlex;
    const left = @as(i64, parent.content_inset.left) + block.margin.left;
    const right = @as(i64, parent.content_inset.right) + block.margin.right;
    // A signed margin may overlap the parent's border, but cannot place
    // the item outside the parent's border space in this bounded model.
    if (left < 0 or right < 0 or @max(left, right) > max_viewport_axis)
        return error.UnsupportedNestedFlex;
    var local = opt;
    local.width += parent.content_inset.horizontal();
    if (local.width > max_viewport_axis) return error.UnsupportedNestedFlex;
    var projected = block;
    projected.margin.left = @intCast(left);
    projected.margin.right = @intCast(right);
    var result = try modelFor(local, projected);
    if (start and block.content_width == null) {
        if (!block.owned_column_text or block.owned_auto_column_gap != null or block.text.len == 0)
            return error.UnsupportedNestedFlex;
        const measured = try intrinsicInlineSize(block);
        const available = result.content_width * subpixels_per_px;
        if (measured.min_64 > available) return error.UnsupportedNestedFlex;
        const used = @min(measured.max_64, available);
        result.content_width = used / subpixels_per_px;
        if (used % subpixels_per_px != 0) result.inline_px64 = used;
    }
    return result;
}

/// Measure the auto-width flex carrier in the bounded ordinary lane.
fn modelForNestedFlex(opt: Options, block: Block, parent: BoxModel) LayoutError!BoxModel {
    // In this logical-axis subset, a zero-margin border-box at width:100%
    // has the same used inline size as auto. Refuse fractional parent bases
    // and all content-box cases; the cascade retains the authored percentage.
    const whole_parent_border_box = block.relative_width == 100 and block.box_sizing == .border_box and
        block.margin.left == 0 and block.margin.right == 0 and parent.inline_px64 == null;
    // Reciprocal contained-column ownership was checked before this
    // helper. A true 100% border box has no remaining inline space:
    // the used pair of CSS auto margins is exactly zero, not an assumed
    // start alignment and not authority for ordinary one-sided margins.
    const exact_auto_pair = whole_parent_border_box and block.owned_contained_parent != null and
        block.auto_margin.left and block.auto_margin.right;
    if (block.content_width != null or (block.relative_width != null and !whole_parent_border_box) or block.fractional_width != null or
        block.intrinsic_width != null or block.min_width != null or block.max_width != null or block.stretch.any() or
        ((block.auto_margin.left or block.auto_margin.right) and !exact_auto_pair) or block.rtl_containing or block.aspect_ratio != null or
        block.flow_root or block.percent_padding.any() or block.percent_margin.left != 0 or block.percent_margin.right != 0)
        return nestedFlexExactHold(30, block.id, 0);
    const left = @as(i64, parent.content_inset.left) + block.margin.left;
    const right = @as(i64, parent.content_inset.right) + block.margin.right;
    // The validated parent insets include borders. See prepare's independent
    // padding check below; the outer border does not count as borrowable ink.
    if (left < 0 or right < 0 or @max(left, right) > max_viewport_axis)
        return nestedFlexExactHold(31, block.id, 0);
    var local = opt;
    local.width += parent.content_inset.horizontal();
    if (local.width > max_viewport_axis) return nestedFlexExactHold(32, block.id, 0);
    var projected = block;
    if (whole_parent_border_box) projected.relative_width = null;
    if (exact_auto_pair) {
        projected.auto_margin.left = false;
        projected.auto_margin.right = false;
    }
    projected.margin.left = @intCast(left);
    projected.margin.right = @intCast(right);
    var result = try modelFor(local, projected);
    if (parent.inline_px64) |exact| {
        if (!block.fit_auto_scroll or block.flex_row == null or block.flex_row.?.direction != .column or
            block.margin.left < 0 or block.margin.right < 0)
            return nestedFlexExactHold(33, block.id, 0);
        const used_inset = (@as(u32, @intCast(block.margin.left + block.margin.right)) +
            result.content_inset.horizontal()) * subpixels_per_px;
        if (used_inset >= exact) return nestedFlexExactHold(34, block.id, 0);
        result.inline_px64 = exact - used_inset;
        result.content_width = result.inline_px64.? / subpixels_per_px;
    }
    return result;
}

/// Only ordinary in-flow boxes can resolve an automatic inline size
/// from a definite used block size here. Grid, flex and positioned flow
/// have distinct rules for choosing the determining axis.
fn definiteRatioInline(block: Block, opt: Options) bool {
    return block.aspect_ratio != null and !block.flex_item and block.flex_row == null and
        block.grid_template == null and block.grid_item == null and
        block.content_width == null and block.relative_width == null and block.fractional_width == null and
        (block.content_height != null or (block.relative_height != null and opt.containing_height != null));
}

/// A direct independently definite normal-flow child contributes its
/// actual outer min-content width. Every child remains a real layout box;
/// never rewrite its width, hide it, or use a viewport-derived fallback.
/// More complex flow and percentage or recursive contributions stay out.
fn ratioChildMinimum(blocks: []const Block, owner: usize) LayoutError!u32 {
    var minimum: u32 = 0;
    for (blocks[owner + 1 ..], owner + 1..) |child, i| {
        const parent = child.flow_parent orelse continue;
        if (parent < owner or parent >= i) continue;
        if (parent != owner) {
            // Children of this owner's direct children need recursive
            // intrinsic sizing, which this proof does not provide.
            var cursor = parent;
            while (blocks[cursor].flow_parent) |higher| {
                if (higher >= cursor or higher < owner) break;
                if (higher == owner) return error.UnsupportedAspectRatio;
                cursor = higher;
            }
            continue;
        }
        if (child.kind != .text or child.text.len != 0 or child.flex_item or child.flex_row != null or
            child.grid_template != null or child.columns != null or child.floating != null or
            child.clear_float != .none or child.aspect_ratio != null or child.stretch.any() or
            child.min_width != null or child.max_width != null or child.intrinsic_width != null or
            child.relative_width != null or child.fractional_width != null or child.percent_padding.any() or
            child.percent_margin.left != 0 or child.percent_margin.right != 0 or child.auto_margin.left or
            child.auto_margin.right or child.margin.left < 0 or child.margin.right < 0)
            return error.UnsupportedAspectRatio;
        const fixed = child.content_width orelse return error.UnsupportedAspectRatio;
        const pad = child.padding orelse Insets{};
        const edges = child.border_edges orelse Insets.uniform(child.border_width);
        if (!pad.bounded() or !edges.bounded() or !child.margin.bounded()) return error.InvalidMetrics;
        const inset = pad.horizontal() + edges.horizontal();
        const outer = (if (child.box_sizing == .border_box) @as(u64, @max(fixed, inset)) else @as(u64, fixed) + inset) +
            @as(u32, @intCast(child.margin.left)) + @as(u32, @intCast(child.margin.right));
        if (outer > max_viewport_axis) return error.UnsupportedAspectRatio;
        minimum = @max(minimum, @as(u32, @intCast(outer)));
    }
    return minimum;
}

/// Direct ordinary block children contribute the greatest outer min-content
/// and max-content widths independently. Percent max widths on non-replaced
/// children are cyclic in this intrinsic pass, and return to the ordinary
/// used-width solver once the containing box is known. Do not extrapolate to
/// replaced children, floats, flex/grid contributions, or recursive trees.
fn fitContentChildren(blocks: []const Block, owner: usize) LayoutError!?InlineIntrinsic {
    var result: ?InlineIntrinsic = null;
    for (blocks[owner + 1 ..], owner + 1..) |child, i| {
        const parent = child.flow_parent orelse continue;
        if (parent < owner or parent >= i) continue;
        if (parent != owner) {
            var cursor = parent;
            while (blocks[cursor].flow_parent) |higher| {
                if (higher >= cursor or higher < owner) break;
                if (higher == owner) return error.UnsupportedIntrinsicInlineSize;
                cursor = higher;
            }
            continue;
        }
        const host = blocks[owner];
        if (host.text.len != 0 or host.flow_root or host.columns != null or
            host.floating != null or host.clear_float != .none or host.aspect_ratio != null or
            host.rtl_containing or host.stretch.any() or
            !child.ordinary_fit_child or child.ordinary_inline_math != null or child.kind != .text or child.flex_item or child.flex_row != null or
            child.grid_template != null or child.grid_item != null or child.columns != null or
            child.floating != null or child.clear_float != .none or child.flow_root or
            child.replaced_line != null or child.aspect_ratio != null or child.stretch.any() or
            child.intrinsic_width != null or child.relative_width != null or child.fractional_width != null or
            child.percent_padding.any() or child.percent_margin.left != 0 or child.percent_margin.right != 0 or
            child.auto_margin.left or child.auto_margin.right or child.margin.left < 0 or child.margin.right < 0)
            return error.UnsupportedIntrinsicInlineSize;
        const pads = child.padding orelse Insets{};
        const border = child.border_edges orelse Insets.uniform(child.border_width);
        if (!pads.bounded() or !border.bounded() or !child.margin.bounded()) return error.InvalidMetrics;
        const edges = pads.horizontal() + border.horizontal();
        const margin: u32 = @intCast(child.margin.left + child.margin.right);
        const base = if (child.content_width) |fixed| size: {
            const content = (try innerSize(fixed, child.box_sizing, edges)).? * subpixels_per_px;
            break :size InlineIntrinsic{ .min_64 = content, .max_64 = content };
        } else try intrinsicInlineSize(child);
        const min_content: u32 = if (child.min_width) |bound| switch (bound) {
            .px => |px| (try innerSize(px, child.box_sizing, edges)).? * subpixels_per_px,
            .percent => return error.UnsupportedIntrinsicInlineSize,
        } else 0;
        const max_content: u32 = if (child.max_width) |bound| switch (bound) {
            .px => |px| (try innerSize(px, child.box_sizing, edges)).? * subpixels_per_px,
            .percent => std.math.maxInt(u32),
        } else std.math.maxInt(u32);
        const inset = (edges + margin) * subpixels_per_px;
        var merged = result orelse InlineIntrinsic{ .min_64 = 0, .max_64 = 0 };
        merged.min_64 = @max(merged.min_64, @max(min_content, @min(base.min_64, max_content)) + inset);
        merged.max_64 = @max(merged.max_64, @max(min_content, @min(base.max_64, max_content)) + inset);
        result = merged;
    }
    return result;
}

fn usesExactTextInline(block: Block) bool {
    return block.owned_intrinsic_action or block.owned_column_flex_text != null or block.flex_precise_text or
        block.precise_ordinary_text or block.owned_column_text or block.owned_grid_flow_leaf or block.grid_card_text != null or
        measuredGridEndText(block);
}

fn modelFor(opt: Options, block: Block) LayoutError!BoxModel {
    return modelForBlock(opt, block, 0, null);
}

fn modelForBlock(opt: Options, block: Block, child_minimum: u32, child_intrinsic: ?InlineIntrinsic) LayoutError!BoxModel {
    return modelForBlockWithPassiveLimit(opt, block, child_minimum, child_intrinsic, null);
}

fn modelForBlockWithPassiveLimit(opt: Options, block: Block, child_minimum: u32, child_intrinsic: ?InlineIntrinsic, passive_limit: ?u32) LayoutError!BoxModel {
    if (block.fractional_width != null) return error.UnsupportedFractionalWidthScope;
    const pads = block.padding orelse Insets.uniform(opt.padding);
    const edges = block.border_edges orelse Insets.uniform(block.border_width);
    if (!pads.bounded() or !block.margin.bounded() or !edges.bounded()) return error.InvalidMetrics;
    const inset: Insets = .{
        .top = pads.top + edges.top,
        .right = pads.right + edges.right,
        .bottom = pads.bottom + edges.bottom,
        .left = pads.left + edges.left,
    };
    const edge = @as(i64, 2 * opt.outer + inset.horizontal()) + block.margin.left + block.margin.right;
    const available_signed = @as(i64, opt.width) - edge;
    if ((block.auto_margin.left and block.margin.left != 0) or (block.auto_margin.right and block.margin.right != 0))
        return error.InvalidMetrics;
    if (available_signed < 0) return error.InvalidMetrics;
    const available: u32 = @intCast(available_signed);
    const containing_width = opt.width - 2 * opt.outer;
    const authored = if (block.relative_width) |percent| size: {
        if (block.content_width != null) return error.InvalidMetrics;
        break :size try percentageWidth(percent, containing_width);
    } else block.content_width;
    if (block.content_height != null and block.relative_height != null) return error.InvalidMetrics;
    const inline_ratio = definiteRatioInline(block, opt);
    const height_bounds = try HeightBounds.resolve(block.min_height, block.max_height, opt.containing_height, block.box_sizing, inset.vertical());
    const inline_min = if (block.min_width) |min| try widthBound(min, block.box_sizing, containing_width, inset.horizontal()) else 0;
    const inline_max = if (block.max_width) |max| try widthBound(max, block.box_sizing, containing_width, inset.horizontal()) else null;
    var intrinsic_exact: ?u32 = null;
    var width = if (inline_ratio) want: {
        if (block.kind != .text or block.columns != null or block.floating != null or block.stretch.any() or
            block.rtl_containing or block.flow_root or block.flex_overflow != .visible or opt.margin_collapse == null)
            return error.UnsupportedAspectRatio;
        const preferred_height: Width = if (block.content_height) |px| .{ .px = px } else .{ .percent = block.relative_height.? };
        const used_height = height_bounds.definite(try resolveHeightBound(preferred_height, opt.containing_height, block.box_sizing, inset.vertical())).?;
        var content_minimum = child_minimum;
        if (block.text.len != 0) {
            if (child_minimum != 0 or block.intrinsic_width != null) return error.UnsupportedAspectRatio;
            const measures = try intrinsicInlineSize(block);
            if (measures.min_64 % subpixels_per_px != 0) return error.UnsupportedAspectRatio;
            content_minimum = measures.min_64 / subpixels_per_px;
        }
        // An automatic inline minimum is the content minimum, capped by
        // the authored inline maximum, not the transferred block maximum.
        // The remaining explicit inline bounds apply independently.
        const auto_min = if (block.min_width == null) @min(content_minimum, inline_max orelse content_minimum) else 0;
        break :want try ratioTransfer(block.aspect_ratio.?, used_height, inset.vertical(), inset.horizontal(), block.box_sizing, true, .{
            .min = @max(inline_min, auto_min),
            .max = inline_max,
        });
    } else if (block.intrinsic_width) |mode| want: {
        if (block.owned_intrinsic_action) {
            if (mode != .max_content or authored != null or block.kind != .link or block.font == null or
                block.text.len == 0 or child_intrinsic != null or block.flow_parent != null or
                block.flex_row != null or block.flex_item or block.grid_template != null or block.rtl_containing or
                block.auto_margin.left or block.auto_margin.right or block.percent_padding.any() or
                block.min_width != null or block.max_width != null or inset.horizontal() != 0 or
                block.floating != null or block.columns != null or block.inline_metric_runs.len != 0 or block.forced_break)
                return error.UnsupportedIntrinsicInlineSize;
            const width_64 = (try intrinsicInlineSize(block)).max_64;
            if (width_64 < subpixels_per_px or width_64 > available * subpixels_per_px)
                return error.UnsupportedIntrinsicInlineSize;
            intrinsic_exact = width_64;
            break :want width_64 / subpixels_per_px;
        }
        if (authored != null or block.kind != .text or block.flex_row != null or block.flex_item or block.grid_template != null)
            return error.UnsupportedIntrinsicInlineSize;
        // Intrinsic contributions here describe the content; both CSS
        // box-sizing modes add padding/border to this content's used size.
        const contributions = child_intrinsic orelse try intrinsicInlineSize(block);
        break :want try contributions.used(mode, available);
    } else (try innerSize(authored, block.box_sizing, inset.horizontal())) orelse available;
    if (inline_max) |max| width = @min(width, max);
    // CSS applies the minimum last, including when it exceeds the maximum.
    width = @max(width, inline_min);
    // CSS2 block width constraint: with two non-auto margins, the
    // direction of the containing block determines the sacrificed side.
    const x = @as(i64, opt.outer) + block.margin.left +
        if (block.flex_item)
            @as(i64, 0) // Auto edges are resolved after flexing and line formation.
        else if (block.rtl_containing and !block.auto_margin.left and !block.auto_margin.right)
            available_signed - width
        else
            try block.auto_margin.leftOffset(available_signed - width);
    const is_owned_card = block.owned_grid_card_role == .card;
    if (x < 0 and !is_owned_card) return error.InvalidMetrics;
    // An explicit full-width spanner can itself overflow the multicol
    // inline axis. Its actual width is not truncated to either area. The
    // source scope proved a visible ordinary box with no auto margins.
    const spanner_overflow = block.column_spanner and block.content_width != null and block.relative_width == null and
        !block.auto_margin.left and !block.auto_margin.right and !block.rtl_containing and
        block.min_width == null and block.max_width == null;
    const independently_bounded = if (passive_limit) |limit|
        width <= limit and x + width + inset.horizontal() <= @as(i64, limit)
    else
        false;
    const enforce_parent_fit = !spanner_overflow and (!block.flex_item or block.text.len != 0) and !independently_bounded;
    if ((enforce_parent_fit and width > available) or (block.text.len != 0 and width < if (block.font == null) opt.cell_width else @as(u32, 1)) or
        (enforce_parent_fit and x + width + inset.horizontal() > @as(i64, opt.width) - if (is_owned_card) block.margin.right else @as(i64, 0)))
        return error.InvalidMetrics;
    if (((block.flex_item and block.grid_item == null and block.aspect_ratio == null) or block.flex_row != null) and (block.relative_height != null or block.min_height != null or block.max_height != null))
        return error.InvalidFlex;
    const effective_ratio = block.aspect_ratio;
    if (effective_ratio != null and (block.kind != .text or block.flex_row != null or
        block.grid_item != null or block.grid_template != null or
        (!block.flex_item and !inline_ratio and authored == null and
            (block.content_height != null or block.min_height != null or block.max_height != null))))
        return error.UnsupportedAspectRatio;
    const ratio_dependent = effective_ratio != null and !block.flex_item and block.content_height == null and
        (block.relative_height == null or opt.containing_height == null);
    const authored_height = if (ratio_dependent)
        try ratioHeight(effective_ratio.?, width, inset, block.box_sizing, height_bounds)
    else if (block.relative_height) |relative|
        try resolveHeightBound(.{ .percent = relative }, opt.containing_height, block.box_sizing, inset.vertical())
    else if (opt.margin_collapse != null and block.flex_row == null and !block.flex_item)
        try resolveHeightBound(if (block.content_height) |px| .{ .px = px } else null, opt.containing_height, block.box_sizing, inset.vertical())
    else
        try innerSize(block.content_height, block.box_sizing, inset.vertical());
    return .{
        // Owned card origins stay relative to their carrier until the
        // carrier's actual document x is known and range-checked.
        .x = @intCast(@max(0, x)),
        .content_inset = inset,
        .content_width = width,
        .content_height = height_bounds.definite(authored_height),
        .height_bounds = height_bounds,
        .ratio_auto_min = ratio_dependent and block.min_height == null,
        .inline_px64 = intrinsic_exact,
    };
}

/// Resolve the ratio on the authored box-sizing basis. The definite
/// width has already been clamped. No inference runs in the reverse axis.
fn ratioHeight(ratio: AspectRatio, width: u32, inset: Insets, sizing: BoxSizing, bounds: HeightBounds) LayoutError!u32 {
    return ratioTransfer(ratio, width, inset.horizontal(), inset.vertical(), sizing, false, bounds);
}

pub fn ratioTransfer(ratio: AspectRatio, from: u32, from_inset: u32, to_inset: u32, sizing: BoxSizing, to_inline: bool, bounds: HeightBounds) LayoutError!u32 {
    if (ratio.wide == 0 or ratio.tall == 0) return error.UnsupportedAspectRatio;
    const border_basis = sizing == .border_box and !ratio.content_basis;
    const basis = from + if (border_basis) from_inset else 0;
    const denominator: u64 = if (to_inline) ratio.tall else ratio.wide;
    var numerator = @as(u64, basis) * if (to_inline) ratio.wide else ratio.tall;
    if (border_basis) numerator -|= @as(u64, to_inset) * denominator;
    if (bounds.max) |max| numerator = @min(numerator, @as(u64, max) * denominator);
    numerator = @max(numerator, @as(u64, bounds.min) * denominator);
    if (numerator % denominator != 0 or numerator / denominator > max_viewport_axis)
        return error.UnsupportedAspectRatio;
    return @intCast(numerator / denominator);
}

fn lineHeight64(block: Block, opt: Options) u32 {
    return if (block.font) |font| font.advanceY() else opt.line_height * subpixels_per_px;
}

fn spansFor(block: Block, model: BoxModel, opt: Options) SpanCursor {
    if (block.font) |font| return .{ .trusted = .{
        .text = block.text,
        .font = font,
        .width_64 = if (usesExactTextInline(block)) model.exactWidth() else model.content_width * subpixels_per_px,
        .white_space = block.white_space,
        .overflow_wrap = block.overflow_wrap,
        .simple_wrap = simpleWrapForBlock(block),
        .forced_break = block.forced_break,
        .inline_advances_64 = block.inline_advances_64,
        .inline_metric_runs = block.inline_metric_runs,
    } };
    return .{ .legacy = .{
        .text = block.text,
        .done = block.text.len == 0 and block.kind != .control,
        .columns = switch (block.white_space) {
            .normal, .pre_wrap, .pre_line, .break_spaces => model.content_width / opt.cell_width,
            .nowrap, .pre => max_text_bytes,
        },
        .wrap_at_spaces = block.white_space == .pre_wrap,
    } };
}

const SpanCursor = union(enum) {
    legacy: Spans,
    trusted: TrustedSpans,

    fn next(self: *SpanCursor) LayoutError!?Span {
        return switch (self.*) {
            .legacy => |*cursor| cursor.next(),
            .trusted => |*cursor| cursor.next(),
        };
    }
};

const measured_line_balance = @import("measured_line_balance.zig");
pub const OrdinaryMeasuredBalancePlan = measured_line_balance.Plan;
pub const OrdinaryMeasuredBalanceError = LayoutError || error{UnprovedOrdinaryMeasuredBalance};
const measured_balance_text_cap = 1024;

/// Read-only successor proposal over the initial native greedy layout of
/// a plain immutable principal text leaf. Nothing inserts it into a frame.
/// Both measurements must identify the same owner and style generation;
/// any missing witness keeps the current rendering admission refusal.
pub noinline fn inspectOrdinaryMeasuredBalance(
    block: *const Block,
    scope: IndependentInlineScope,
    settled: InlineMeasurement,
    box: Box,
    frame_lines: []const Line,
) OrdinaryMeasuredBalanceError!?OrdinaryMeasuredBalancePlan {
    const fail = error.UnprovedOrdinaryMeasuredBalance;
    const font = block.font orelse return fail;
    if (block.id == 0 or settled.owner_id != block.id or box.id != block.id or box.actionable or
        block.kind != .text or block.text.len == 0 or block.text.len > measured_balance_text_cap or
        block.content_width == null or block.fractional_width != null or block.flow_parent != null or
        block.content_height != null or block.min_height != null or block.max_height != null or block.ordinary_inline_math != null or
        block.flow_root or block.rtl_containing or block.percent_padding.any() or
        block.initial_size_containment != null or block.clip_contained_child_overflow or block.owned_contained_parent != null or
        block.flex_item or block.flex_row != null or block.grid_item != null or block.grid_template != null or block.columns != null or
        block.floating != null or block.clear_float != .none or block.replaced_line != null or
        block.white_space != .normal or block.overflow_wrap != .normal or block.forced_break or
        block.inline_metric_runs.len != 0 or block.inline_advances_64.len != 0 or block.owned_intrinsic_action or
        block.clipped_initial_indent != null or block.owned_clipped_scrollport or
        font.trim != null or font.calibrated_baseline_64 != null or font.alignment == .justify or
        font.alignment_last == .justify or font.strutExtents() == null or !font.canFitInkInLine() or
        box.continuations != null or box.visible_text_overflow or box.horizontal != null or box.precise != null or
        box.line_count == 0 or box.first_line > frame_lines.len or box.line_count > frame_lines.len - box.first_line)
        return fail;
    const independent = (try measureIndependentInline(block.*, scope)) orelse return fail;
    if (!independent.confirms(settled) or settled.content_px64 == 0 or settled.content_px64 % subpixels_per_px != 0 or
        settled.border_box_px64 != @as(u64, box.rect.width) * subpixels_per_px)
        return fail;

    // Verify the same simple ASCII space opportunities before the cursor or
    // scoring step. Rule-specific wrapping, offsets and substitute fonts
    // are not silently relabeled as ordinary text.
    var advances: [measured_balance_text_cap]u32 = undefined;
    if (block.text[0] == ' ' or block.text[block.text.len - 1] == ' ') return fail;
    for (block.text, 0..) |ch, i| {
        if (!std.ascii.isAlphanumeric(ch) and (ch != ' ' or block.text[i - 1] == ' ')) return fail;
        const glyph = block.clusterAt(i) orelse return fail;
        if (glyph.byte_len != 1 or glyph.advance_64 == 0) return fail;
        advances[i] = glyph.advance_64;
    }
    const edges = block.border_edges orelse Insets.uniform(block.border_width);
    const padding = block.padding orelse return fail;
    const x0_64 = (@as(u64, box.rect.x) + padding.left + edges.left) * subpixels_per_px;
    // This is the same cursor, text and width consumed by normal native
    // layout. Compare each span to the captured physical line before the
    // alternative partition can see any metrics.
    var greedy: TrustedSpans = .{
        .text = block.text,
        .font = font,
        .width_64 = settled.content_px64,
        .white_space = .normal,
        .overflow_wrap = .normal,
        .simple_wrap = simpleWrapForBlock(block.*),
        .forced_break = false,
        .inline_advances_64 = &.{},
        .inline_metric_runs = &.{},
    };
    var ends: [measured_line_balance.max_lines]u16 = undefined;
    var last_top: ?u32 = null;
    for (frame_lines[box.first_line..][0..box.line_count], 0..) |line, i| {
        const span = (try greedy.next()) orelse return fail;
        const f = line.font orelse return fail;
        const free = settled.content_px64 - span.advance_64;
        const native_alignment = if (span.end == block.text.len) (font.alignment_last orelse font.alignment) else font.alignment;
        const native_shift: u32 = switch (native_alignment) {
            .left => 0,
            .center => free / 2,
            .right => free,
            .justify => return fail,
        };
        if (x0_64 + native_shift != f.x_64 or
            (last_top == null and f.top_64 != @as(u64, box.rect.y + padding.top + edges.top) * subpixels_per_px))
            return fail;
        if (line.node_id != block.id or line.byte_start != span.start or line.byte_end != span.end or
            f.face_id != font.face.face_id or f.font_px != font.font_px or f.advance_64 != span.advance_64 or
            f.baseline_64 != @as(i64, f.top_64) + font.baseline(0) or f.justification_64 != 0 or f.justification_slots != 0 or f.line_height_64 != font.advanceY() or
            (if (last_top) |top| @as(u64, top) + font.advanceY() != f.top_64 else false))
            return fail;
        last_top = f.top_64;
        if (i < ends.len) ends[i] = @intCast(span.end);
    }
    if (try greedy.next() != null) return fail;
    // Match the complete occupied line tape to the actual block extent.
    // Last ordinary leaves can carry permission to overflow, but using
    // that permission would break this equality or the actual box flag.
    const last = last_top orelse return fail;
    if (@as(u64, last) + font.advanceY() + (@as(u64, padding.bottom) + edges.bottom) * subpixels_per_px !=
        (@as(u64, box.rect.y) + box.rect.height) * subpixels_per_px)
        return fail;
    if (box.line_count > ends.len) return null;
    return measured_line_balance.fromAsciiAdvances(block.text, advances[0..block.text.len], settled.content_px64, ends[0..box.line_count]) catch return fail;
}

test "ordinary measured balance inspects real greedy lines without changing native geometry" {
    var font = fixtureProportionalFont();
    font.face.advances_64 = @splat(16 * subpixels_per_px);
    font.face.advances_64[0] = 4 * subpixels_per_px;
    const block: Block = .{ .id = 4, .text = "A B C D E F", .content_width = 76, .padding = .{ .left = 3, .right = 5 }, .font = &font };
    const opt: Options = .{ .width = 100, .height = 60, .outer = 0, .padding = 0, .gap = 0, .margin_collapse = .{} };
    const scope: IndependentInlineScope = .{
        .generation = 17,
        .flow_index = 0,
        .containing = .{ .initial_containing_block_px = opt.width },
        .ordinary_unfragmented_no_scrollbar = true,
    };
    var boxes: [1]Box = undefined;
    var lines: [2]Line = undefined;
    var measured: [1]InlineMeasurement = undefined;
    const laid_out = try layoutWithInlineMeasurements(&.{block}, opt, &boxes, &lines, scope.generation, &measured);
    try std.testing.expectEqual(@as(usize, 2), laid_out.lines_written);
    try std.testing.expectEqualStrings("A B C D", block.text[lines[0].byte_start..lines[0].byte_end]);
    try std.testing.expectEqual(@as(u32, 84), boxes[0].rect.width);
    const before_boxes = boxes;
    const before_lines = lines;
    const proposal = (try inspectOrdinaryMeasuredBalance(&block, scope, measured[0], boxes[0], &lines)).?;
    try std.testing.expectEqual(@as(u8, 2), proposal.count);
    try std.testing.expectEqualStrings("A B C", block.text[proposal.lines[0].begin..proposal.lines[0].end]);
    try std.testing.expectEqualStrings("D E F", block.text[proposal.lines[1].begin..proposal.lines[1].end]);
    try std.testing.expectEqual(@as(u32, 56 * subpixels_per_px), proposal.lines[0].used_64);
    try std.testing.expectEqualDeep(before_boxes, boxes);
    try std.testing.expectEqualDeep(before_lines, lines);

    var invalid = measured[0];
    invalid.generation += 1;
    try std.testing.expectError(error.UnprovedOrdinaryMeasuredBalance,
        inspectOrdinaryMeasuredBalance(&block, scope, invalid, boxes[0], &lines));
    invalid = measured[0];
    invalid.content_px64 -= subpixels_per_px;
    try std.testing.expectError(error.UnprovedOrdinaryMeasuredBalance,
        inspectOrdinaryMeasuredBalance(&block, scope, invalid, boxes[0], &lines));
    var other = block;
    other.forced_break = true;
    try std.testing.expectError(error.UnprovedOrdinaryMeasuredBalance,
        inspectOrdinaryMeasuredBalance(&other, scope, measured[0], boxes[0], &lines));
    other = block;
    other.overflow_wrap = .anywhere;
    try std.testing.expectError(error.UnprovedOrdinaryMeasuredBalance,
        inspectOrdinaryMeasuredBalance(&other, scope, measured[0], boxes[0], &lines));
    var shifted = lines;
    shifted[0].byte_end -= 1;
    try std.testing.expectError(error.UnprovedOrdinaryMeasuredBalance,
        inspectOrdinaryMeasuredBalance(&block, scope, measured[0], boxes[0], &shifted));
    shifted = lines;
    shifted[1].font.?.top_64 += 1;
    try std.testing.expectError(error.UnprovedOrdinaryMeasuredBalance,
        inspectOrdinaryMeasuredBalance(&block, scope, measured[0], boxes[0], &shifted));
}

/// Commit new soft break ranges to the already-owned line slots. Horizontal
/// alignment still uses the original used width. Vertical flow, baselines,
/// boxes, sibling slots and the immutable text are not modified.
pub noinline fn balanceOrdinaryMeasuredLines(
    block: *const Block,
    scope: IndependentInlineScope,
    settled: InlineMeasurement,
    box: Box,
    frame_lines: []Line,
) OrdinaryMeasuredBalanceError!void {
    const fail = error.UnprovedOrdinaryMeasuredBalance;
    if (box.line_count < 2 or box.line_count > measured_line_balance.max_lines or
        box.visible == null or !std.meta.eql(box.visible.?, box.rect))
        return fail;
    const plan = (try inspectOrdinaryMeasuredBalance(block, scope, settled, box, frame_lines)) orelse return;
    if (plan.count != box.line_count) return fail;
    const metrics = block.font orelse return fail;
    const padding = block.padding orelse return fail;
    const edges = block.border_edges orelse Insets.uniform(block.border_width);
    const origin_64 = (@as(u64, box.rect.x) + padding.left + edges.left) * subpixels_per_px;
    var staged: [measured_line_balance.max_lines]Line = undefined;
    const owned = frame_lines[box.first_line..][0..box.line_count];
    for (plan.lines[0..plan.count], owned, 0..) |chosen, old_line, row| {
        var line = old_line;
        const last = row + 1 == plan.count;
        if (chosen.begin >= chosen.end or chosen.end > block.text.len or
            (last != (chosen.end == block.text.len)) or chosen.used_64 > settled.content_px64)
            return fail;
        const free = settled.content_px64 - chosen.used_64;
        const shift = switch (if (last) metrics.alignment_last orelse metrics.alignment else metrics.alignment) {
            .left => 0,
            .center => free / 2,
            .right => free,
            .justify => return fail,
        };
        const x_64 = std.math.cast(u32, origin_64 + shift) orelse return fail;
        line.byte_start = chosen.begin;
        line.byte_end = chosen.end;
        line.font.?.x_64 = x_64;
        line.font.?.advance_64 = chosen.used_64;
        line.rect.x = x_64 / subpixels_per_px;
        line.rect.width = ceilPx(x_64 % subpixels_per_px + chosen.used_64);
        if (@as(u64, line.rect.x) + line.rect.width > @as(u64, box.rect.x) + box.rect.width)
            return fail;
        staged[row] = line;
    }
    @memcpy(owned, staged[0..plan.count]);
}

test "ordinary production balance rebinds measured ranges without moving a centered leaf or sibling" {
    var metrics = fixtureProportionalFont();
    metrics.face.advances_64 = @splat(16 * subpixels_per_px);
    metrics.face.advances_64[0] = 4 * subpixels_per_px;
    metrics.alignment = .center;
    const root: Block = .{
        .id = 4, .text = "A B C D E F", .content_width = 76,
        .padding = .{ .top = 2, .left = 3, .right = 5 }, .font = &metrics,
    };
    const sibling: Block = .{ .id = 5, .text = "", .content_width = 20, .content_height = 4, .padding = .{} };
    const options: Options = .{ .width = 100, .height = 150, .outer = 0, .padding = 0, .gap = 0, .margin_collapse = .{} };
    const generation = 17;
    const scope: IndependentInlineScope = .{
        .generation = generation, .flow_index = 0,
        .containing = .{ .initial_containing_block_px = options.width },
        .ordinary_unfragmented_no_scrollbar = true,
    };
    var boxes: [2]Box = undefined;
    var lines: [2]Line = undefined;
    var measurements: [2]InlineMeasurement = undefined;
    const result = try layoutWithAllocatedInlineMeasurements(std.testing.allocator, &.{ root, sibling }, options, &boxes, &lines, generation, &measurements);
    try std.testing.expectEqual(@as(usize, 2), result.lines_written);
    const before_boxes = boxes;
    const before = lines;
    var stale = measurements[0];
    stale.generation += 1;
    try std.testing.expectError(error.UnprovedOrdinaryMeasuredBalance,
        balanceOrdinaryMeasuredLines(&root, scope, stale, boxes[0], &lines));
    try std.testing.expectEqualDeep(before, lines);
    var overflowing = boxes[0];
    overflowing.visible_text_overflow = true;
    try std.testing.expectError(error.UnprovedOrdinaryMeasuredBalance,
        balanceOrdinaryMeasuredLines(&root, scope, measurements[0], overflowing, &lines));
    overflowing = boxes[0];
    overflowing.rect.height -= 1;
    overflowing.visible = overflowing.rect;
    try std.testing.expectError(error.UnprovedOrdinaryMeasuredBalance,
        balanceOrdinaryMeasuredLines(&root, scope, measurements[0], overflowing, &lines));
    try std.testing.expectEqualDeep(before, lines);
    // The last-leaf capability is not exercised: the measured ink rows
    // remain fully contained in a real unchanged auto block.
    var terminal = root;
    terminal.allow_visible_text_overflow = true;
    try balanceOrdinaryMeasuredLines(&terminal, scope, measurements[0], boxes[0], &lines);
    try std.testing.expectEqualDeep(before_boxes, boxes);
    try std.testing.expectEqualStrings("A B C", root.text[lines[0].byte_start..lines[0].byte_end]);
    try std.testing.expectEqualStrings("D E F", root.text[lines[1].byte_start..lines[1].byte_end]);
    try std.testing.expectEqual(@as(u32, (3 + 10) * subpixels_per_px), lines[0].font.?.x_64);
    for (before, lines) |normal, balanced| {
        try std.testing.expectEqual(normal.font.?.baseline_64, balanced.font.?.baseline_64);
        try std.testing.expectEqual(normal.rect.y, balanced.rect.y);
        try std.testing.expectEqual(normal.rect.height, balanced.rect.height);
    }
}

fn simpleLetterHyphen(text: []const u8, at: usize) bool {
    return at != 0 and at + 1 < text.len and text[at] == '-' and
        std.ascii.isAlphabetic(text[at - 1]) and std.ascii.isAlphabetic(text[at + 1]);
}

fn simpleWrap(text: []const u8, forced_break: bool) bool {
    if (forced_break) {
        var segments = std.mem.splitScalar(u8, text, '\n');
        while (segments.next()) |segment| if (segment.len != 0 and !simpleWrap(segment, false)) return false;
        return true;
    }
    if (text.len == 0 or text[0] == ' ' or text[text.len - 1] == ' ') return false;
    var previous_space = false;
    for (text, 0..) |byte, at| {
        if (byte == ' ') {
            if (previous_space) return false;
            previous_space = true;
        } else {
            if (!std.ascii.isAlphanumeric(byte) and !simpleLetterHyphen(text, at)) return false;
            previous_space = false;
        }
    }
    return true;
}

/// UAX #14 LB13 prevents a break before terminal infix separators
/// in the authored ASCII Latin word. Existing space/hyphen handling
/// remains the only discretionary break inside this bounded stratum.
pub fn plainCommaPeriodWords(text: []const u8) bool {
    if (text.len < 3 or text.len > 256) return false;
    for (text, 0..) |byte, at| {
        if (std.ascii.isAlphanumeric(byte)) continue;
        if (at == 0 or !std.ascii.isAlphanumeric(text[at - 1]) and text[at - 1] != ',') return false;
        switch (byte) {
            ' ' => if (at + 1 == text.len or !std.ascii.isAlphanumeric(text[at + 1])) return false,
            ',' => if (!std.ascii.isAlphabetic(text[at - 1]) or at + 1 == text.len or text[at + 1] != ' ') return false,
            '.' => if (!std.ascii.isAlphabetic(text[at - 1]) or at + 1 != text.len) return false,
            else => return false,
        }
    }
    return true;
}

fn simpleWrapForBlock(block: Block) bool {
    if (block.capped_paragraph_text and !block.forced_break and block.white_space == .normal)
        return plainCommaPeriodWords(block.text);
    if ((block.grid_card_weighted_suffix or block.ordered_grid_summary_paragraph) and
        !block.forced_break and block.white_space == .normal and block.text.len > 1)
    {
        const end = block.text.len - 1;
        const tail = block.text[end];
        if ((tail == '.' or (block.grid_card_weighted_suffix and (tail == ':' or tail == ';' or tail == ','))) and
            std.ascii.isAlphabetic(block.text[end - 1]))
            return simpleWrap(block.text[0..end], false);
    }
    return simpleWrap(block.text, block.forced_break or block.white_space == .pre_line);
}

fn simplePreserved(text: []const u8) bool {
    for (text) |c| {
        if (c != ' ' and c != '\n' and !std.ascii.isAlphanumeric(c)) return false;
    }
    return true;
}

fn knownAsciiWordBreak(block: *const Block) bool {
    return block.kind == .text and block.font != null and !block.forced_break and
        block.inline_metric_runs.len == 0 and block.inline_advances_64.len == 0 and
        switch (block.white_space) {
            .normal => AsciiWordBreak.independent(block.text),
            .pre_wrap, .break_spaces => AsciiWordBreak.independentPreserved(block.text),
            else => false,
        };
}

/// Measure the same glyph advances and soft opportunities used by the
/// trusted line layout. Nothing about enclosing Grid/Flex constraints is
/// assumed, so their later content contributions can reuse this primitive.
pub fn intrinsicInlineSize(block: Block) LayoutError!InlineIntrinsic {
    if (block.initial_size_containment) |size| {
        if (size.inline_px > max_viewport_axis or block.kind != .text or block.flow_root or block.flex_item or
            block.flex_row != null or block.grid_template != null or block.grid_item != null or block.aspect_ratio != null)
            return error.UnsupportedIntrinsicInlineSize;
        const px64 = size.inline_px * subpixels_per_px;
        return .{ .min_64 = px64, .max_64 = px64 };
    }
    if (block.text.len == 0) return .{ .min_64 = 0, .max_64 = 0 };
    if (block.overflow_wrap == .break_all and !knownAsciiWordBreak(&block)) return error.UnsupportedIntrinsicInlineSize;
    const font = block.font orelse return error.UnsupportedIntrinsicInlineSize;
    if (!font.valid() or block.text.len > max_text_bytes) return error.UnsupportedIntrinsicInlineSize;
    const preserved_opportunities = block.white_space == .pre_wrap or block.white_space == .break_spaces;
    if (preserved_opportunities and (!simplePreserved(block.text) or (block.overflow_wrap != .normal and block.overflow_wrap != .break_all) or block.inline_metric_runs.len != 0))
        return error.UnsupportedIntrinsicInlineSize;
    if (block.white_space.collapsedSoftWrap() and !simpleWrapForBlock(block))
        return error.UnsupportedIntrinsicInlineSize;
    var cursor: usize = 0;
    var line: u32 = 0;
    var word: u32 = 0;
    var result: InlineIntrinsic = .{ .min_64 = 0, .max_64 = 0 };
    while (cursor < block.text.len) {
        const c = block.text[cursor];
        if ((block.white_space.segmentBreaks() or block.forced_break) and c == '\n') {
            result.max_64 = @max(result.max_64, line);
            result.min_64 = @max(result.min_64, word);
            word = 0;
            line = 0;
            cursor += 1;
            continue;
        }
        const cluster = block.clusterAt(cursor) orelse return error.UnsupportedText;
        line = std.math.add(u32, line, cluster.advance_64) catch return error.InputLimit;
        if (block.white_space == .break_spaces) {
            word = std.math.add(u32, word, cluster.advance_64) catch return error.InputLimit;
            if (c == ' ' or (block.overflow_wrap == .break_all and AsciiWordBreak.after(c))) {
                result.min_64 = @max(result.min_64, word);
                word = 0;
            }
        } else if (block.white_space.collapsedSoftWrap() or block.white_space == .pre_wrap) {
            if (c == ' ') {
                result.min_64 = @max(result.min_64, word);
                word = 0;
            } else if (block.overflow_wrap == .anywhere or block.overflow_wrap == .break_all) {
                result.min_64 = @max(result.min_64, cluster.advance_64);
            } else {
                // break-word uses the same emergency layout as anywhere,
                // but unlike anywhere those breaks are not intrinsic.
                word = std.math.add(u32, word, cluster.advance_64) catch return error.InputLimit;
                if (block.white_space.collapsedSoftWrap() and simpleLetterHyphen(block.text, cursor)) {
                    result.min_64 = @max(result.min_64, word);
                    word = 0;
                }
            }
        }
        cursor += cluster.byte_len;
    }
    result.max_64 = @max(result.max_64, line);
    result.min_64 = if (block.white_space.collapsedSoftWrap() or preserved_opportunities) @max(result.min_64, word) else result.max_64;
    return result;
}

const TrustedSpans = struct {
    text: []const u8,
    font: *const TextMetrics,
    width_64: u32,
    white_space: WhiteSpace,
    overflow_wrap: OverflowWrap,
    simple_wrap: bool,
    forced_break: bool,
    inline_advances_64: []const u32,
    inline_metric_runs: []const InlineMetricRun,
    offset: usize = 0,

    fn next(self: *TrustedSpans) LayoutError!?Span {
        if (self.offset == self.text.len) return null;
        if (self.white_space == .pre_wrap and
            (self.overflow_wrap == .normal or self.overflow_wrap == .break_all) and
            self.inline_metric_runs.len == 0 and simplePreserved(self.text)) return try self.nextHanging();
        const preserve = self.white_space.segmentBreaks();
        const breaks_after_space = self.white_space == .break_spaces;
        const start = self.offset;
        var end = start;
        var width: u32 = 0;
        var last_break: ?struct { span: Span, resume_at: usize } = null;
        while (end < self.text.len) {
            const ch = self.text[end];
            if ((preserve or self.forced_break) and ch == '\n') {
                if (self.white_space == .pre_wrap and end > start and self.text[end - 1] == ' ')
                    return error.UnsupportedTextWrapping; // Hanging preserved spaces not represented.
                self.offset = end + 1;
                // A final segment break ends this line, without adding a
                // second empty line after it.
                return .{ .start = start, .end = end, .advance_64 = width };
            }
            const cluster = clusterInRuns(self.font, self.text, self.inline_advances_64, self.inline_metric_runs, end) orelse return error.UnsupportedText;
            if (!breaks_after_space and ch == ' ' and end > start) {
                last_break = .{ .span = .{ .start = start, .end = end, .advance_64 = width }, .resume_at = end + 1 };
            }
            if (cluster.advance_64 > self.width_64 - width) {
                if (breaks_after_space) {
                    if ((self.overflow_wrap != .normal and self.overflow_wrap != .break_all) or !simplePreserved(self.text))
                        return error.UnsupportedTextWrapping;
                    const chosen = last_break orelse return error.UnsupportedTextWrapping;
                    self.offset = chosen.resume_at;
                    return chosen.span;
                }
                if (!self.white_space.collapsedSoftWrap()) return error.UnsupportedTextWrapping;
                // Prefer ordinary soft opportunities. Emergency splitting
                // is only proven for the existing simple collapsed-word profile.
                if (!self.simple_wrap) return error.UnsupportedTextWrapping;
                if (last_break) |chosen| {
                    self.offset = chosen.resume_at;
                    return chosen.span;
                }
                // Do not split a glyph or emit a non-advancing line when
                // even its first glyph would protrude from the content box.
                if (self.overflow_wrap == .normal or end == start) return error.UnsupportedTextWrapping;
                self.offset = end;
                return .{ .start = start, .end = end, .advance_64 = width };
            }
            const ordinary_hyphen = self.simple_wrap and self.white_space.collapsedSoftWrap() and simpleLetterHyphen(self.text, end);
            const opportunity = ordinary_hyphen or (self.overflow_wrap == .break_all and AsciiWordBreak.after(ch));
            width += cluster.advance_64;
            end += cluster.byte_len;
            if ((breaks_after_space and ch == ' ') or opportunity)
                last_break = .{ .span = .{ .start = start, .end = end, .advance_64 = width }, .resume_at = end };
        }
        if (self.white_space == .pre_wrap and end > start and self.text[end - 1] == ' ')
            return error.UnsupportedTextWrapping;
        self.offset = end;
        return .{ .start = start, .end = end, .advance_64 = width };
    }

    /// Preserve internal spaces and keep their advance while scanning the
    /// next word. If the line ends at the opportunity after their run,
    /// hanging spaces no longer contribute to alignment or painted extent.
    fn nextHanging(self: *TrustedSpans) LayoutError!Span {
        const start = self.offset;
        var end = start;
        var width: u32 = 0;
        var hanging: ?struct { cut: Span, resume_at: usize } = null;
        var edge: ?Span = null;
        while (end < self.text.len and self.text[end] != '\n') {
            const c = self.text[end];
            const cluster = clusterInRuns(self.font, self.text, self.inline_advances_64, self.inline_metric_runs, end) orelse return error.UnsupportedText;
            if (c == ' ') {
                if (edge == null) edge = .{ .start = start, .end = end, .advance_64 = width };
                width = std.math.add(u32, width, cluster.advance_64) catch return error.InputLimit;
                end += cluster.byte_len;
                hanging = .{ .cut = edge.?, .resume_at = end };
            } else {
                if (width > self.width_64 or cluster.advance_64 > self.width_64 - width) {
                    const cut = hanging orelse return error.UnsupportedTextWrapping;
                    // Leading hanging spaces must not alone force an extra
                    // soft line; that profile needs richer break selection.
                    if (cut.cut.end == start) return error.UnsupportedTextWrapping;
                    self.offset = cut.resume_at;
                    return cut.cut;
                }
                edge = null;
                width += cluster.advance_64;
                end += cluster.byte_len;
                if (self.overflow_wrap == .break_all and AsciiWordBreak.after(c))
                    hanging = .{ .cut = .{ .start = start, .end = end, .advance_64 = width }, .resume_at = end };
            }
        }
        self.offset = end + @as(usize, @intFromBool(end < self.text.len));
        if (edge) |cut| return cut;
        return .{ .start = start, .end = end, .advance_64 = width };
    }
};

pub fn ceilPx(value_64: u32) u32 {
    return value_64 / subpixels_per_px + @intFromBool(value_64 % subpixels_per_px != 0);
}

pub const ClippedRect = struct { rect: Rect, precise: ?VerticalGeometry };

pub fn clipVertical(rect: Rect, precise: ?VerticalGeometry, viewport_height: u32, scroll: u32) ?ClippedRect {
    const vertical = precise orelse VerticalGeometry.fromRect(rect);
    const scroll_64 = scroll * subpixels_per_px;
    const viewport_64 = viewport_height * subpixels_per_px;
    const top = @max(vertical.y_64, scroll_64);
    const bottom = @min(vertical.y_64 + vertical.height_64, scroll_64 + viewport_64);
    if (top >= bottom or rect.width == 0) return null;
    const clipped: VerticalGeometry = .{ .y_64 = top - scroll_64, .height_64 = bottom - top };
    return .{ .rect = clipped.toRect(rect.x, rect.width), .precise = clipped.optional() };
}

const Span = struct { start: usize, end: usize, advance_64: u32 = 0 };
const Spans = struct {
    text: []const u8,
    columns: usize,
    wrap_at_spaces: bool,
    offset: usize = 0,
    done: bool = false,

    inline fn next(self: *Spans) ?Span {
        if (self.done) return null;
        const start = self.offset;
        var end = start;
        const stop = @min(self.text.len, start + self.columns);
        while (end < stop and self.text[end] != '\n') : (end += 1) {}
        if (self.wrap_at_spaces and end == stop and end < self.text.len and self.text[end] != '\n' and self.text[end] != ' ') {
            // Break after the last fitting space when possible. Preserve every
            // byte; oversized unbroken runs use the engine's fixed-cell fallback.
            if (std.mem.lastIndexOfScalar(u8, self.text[start..end], ' ')) |space| end = start + space + 1;
        }
        if (end == self.text.len) {
            self.done = true;
        } else {
            self.offset = end + @as(usize, @intFromBool(self.text[end] == '\n'));
        }
        return .{ .start = start, .end = end };
    }
};

test "ordered vertical flow produces stable document and interaction geometry" {
    const blocks = [_]Block{
        .{ .id = 9, .text = "Title" },
        .{ .id = 2, .text = "Confirm", .kind = .control },
    };
    var boxes: [2]Box = undefined;
    var lines: [2]Line = undefined;
    const opt: Options = .{ .width = 140, .height = 100 };
    const result = try layout(&blocks, opt, &boxes, &lines);
    try std.testing.expectEqual(Result{ .boxes_written = 2, .lines_written = 2, .document_height = 70 }, result);
    try std.testing.expectEqual(Rect{ .x = 8, .y = 8, .width = 124, .height = 24 }, boxes[0].rect);
    try std.testing.expectEqual(Rect{ .x = 8, .y = 38, .width = 124, .height = 24 }, boxes[1].rect);
    try std.testing.expectEqual(@as(?u32, 2), hitAction(&boxes, 12, 38));
    try std.testing.expectEqual(@as(?u32, null), hitAction(&boxes, 12, 37));
    try std.testing.expectEqual(@as(?u32, null), hitAction(&boxes, 12, 62));
    const expected_boxes = boxes;
    const expected_lines = lines;
    _ = try layout(&blocks, opt, &boxes, &lines);
    try std.testing.expectEqualDeep(expected_boxes, boxes);
    try std.testing.expectEqualDeep(expected_lines, lines);
}

test "exact-column wrap and empty lines reflow on resize without changing node identity" {
    const blocks = [_]Block{.{ .id = 4, .text = "abcde\n\nf\n", .kind = .control }};
    var boxes: [1]Box = undefined;
    var lines: [5]Line = undefined;
    const narrow = try layout(&blocks, .{ .width = 4, .height = 100, .outer = 0, .padding = 0, .cell_width = 1 }, &boxes, &lines);
    try std.testing.expectEqual(@as(usize, 5), narrow.lines_written);
    try std.testing.expectEqual(@as(usize, 4), lines[0].byte_end);
    try std.testing.expectEqual(@as(usize, 4), lines[1].byte_start);
    try std.testing.expectEqual(@as(usize, 6), lines[2].byte_start);
    try std.testing.expectEqual(@as(usize, 6), lines[2].byte_end);
    const wide = try layout(&blocks, .{ .width = 5, .height = 100, .outer = 0, .padding = 0, .cell_width = 1 }, &boxes, &lines);
    try std.testing.expectEqual(@as(usize, 4), wide.lines_written);
    try std.testing.expectEqual(@as(u32, 4), boxes[0].id);
    try std.testing.expectEqual(@as(u32, 64), boxes[0].rect.height);
    try std.testing.expectEqual(@as(u32, 5), lines[0].rect.width);
}

test "scroll clips boxes into viewport coordinates and disabled keeps geometry" {
    const blocks = [_]Block{
        .{ .id = 5, .text = "Disabled", .kind = .control, .disabled = true },
        .{ .id = 6, .text = "Enabled", .kind = .control },
    };
    var boxes: [2]Box = undefined;
    var lines: [2]Line = undefined;
    _ = try layout(&blocks, .{ .width = 100, .height = 25, .scroll_y = 25 }, &boxes, &lines);
    try std.testing.expectEqual(Rect{ .x = 8, .y = 0, .width = 84, .height = 7 }, boxes[0].visible.?);
    try std.testing.expect(!boxes[0].actionable);
    try std.testing.expectEqual(@as(?u32, null), hitAction(&boxes, 10, 3));
    try std.testing.expectEqual(Rect{ .x = 8, .y = 13, .width = 84, .height = 12 }, boxes[1].visible.?);
    try std.testing.expectEqual(@as(?u32, 6), hitAction(&boxes, 10, 24));
    try std.testing.expectEqual(@as(?u32, null), hitAction(&boxes, 10, 25));
    _ = try layout(&blocks, .{ .width = 100, .height = 25, .scroll_y = 62 }, &boxes, &lines);
    try std.testing.expectEqual(@as(?Rect, null), boxes[1].visible);
    try std.testing.expect(!boxes[1].actionable);
}

test "capacity and invalid later input leave all caller buffers untouched" {
    const r: Rect = .{ .x = 3, .y = 2, .width = 1, .height = 0 };
    const initial_box: Box = .{
        .id = 77,
        .rect = r,
        .visible = null,
        .first_line = 19,
        .line_count = 2,
        .actionable = false,
    };
    const initial_line: Line = .{ .node_id = 70, .byte_start = 5, .byte_end = 10, .rect = r };
    var boxes: [2]Box = @splat(initial_box);
    var lines: [2]Line = @splat(initial_line);
    const opt: Options = .{ .width = 100, .height = 100 };
    const blocks = [_]Block{ .{ .id = 5, .text = "Valid" }, .{ .id = 6, .text = "Also valid" } };
    try std.testing.expectError(error.BufferCapacity, layout(&blocks, opt, &boxes, lines[0..1]));
    try std.testing.expectError(error.BufferCapacity, layout(&blocks, opt, boxes[0..1], &lines));
    const bad = [_]Block{ blocks[0], .{ .id = 6, .text = "caf\xc3\xa9" } };
    try std.testing.expectError(error.UnsupportedText, layout(&bad, opt, &boxes, &lines));
    const duplicate = [_]Block{ blocks[0], blocks[0] };
    try std.testing.expectError(error.DuplicateNode, layout(&duplicate, opt, &boxes, &lines));
    try std.testing.expectEqualDeep(@as([2]Box, @splat(initial_box)), boxes);
    try std.testing.expectEqualDeep(@as([2]Line, @splat(initial_line)), lines);
}

test "bounds and empty document are explicit" {
    const opt: Options = .{ .width = 100, .height = 100 };
    var boxes: [0]Box = undefined;
    var lines: [0]Line = undefined;
    try std.testing.expectEqual(Result{ .boxes_written = 0, .lines_written = 0, .document_height = 0 }, try layout(&.{}, opt, &boxes, &lines));
    try std.testing.expectError(error.InvalidViewport, measure(&.{}, .{ .width = 0, .height = 100 }));
    try std.testing.expectError(error.InvalidMetrics, measure(&.{}, .{ .width = 24, .height = 100 }));
    const many: [max_blocks + 1]Block = @splat(.{ .id = 1, .text = "" });
    try std.testing.expectError(error.InputLimit, measure(&many, opt));
    const too_long: [max_text_bytes + 1]u8 = @splat(120);
    try std.testing.expectError(error.InputLimit, measure(&.{.{ .id = 1, .text = &too_long }}, opt));
}

test "per-side padding moves text while the actionable border box includes the padding" {
    const block: Block = .{
        .id = 1,
        .text = "Go",
        .kind = .control,
        .content_width = 20,
        .content_height = 20,
        .padding = .{ .left = 3, .top = 5, .right = 7, .bottom = 11 },
    };
    var boxes: [1]Box = undefined;
    var lines: [1]Line = undefined;
    const result = try layout(&.{block}, .{ .width = 100, .height = 100 }, &boxes, &lines);
    try std.testing.expectEqual(Rect{ .x = 8, .y = 8, .width = 30, .height = 36 }, boxes[0].rect);
    try std.testing.expectEqual(Rect{ .x = 11, .y = 13, .width = 16, .height = 16 }, lines[0].rect);
    try std.testing.expectEqual(@as(u32, 52), result.document_height);
    try std.testing.expectEqual(@as(?u32, 1), hitAction(&boxes, 8, 8));
    try std.testing.expectEqual(@as(?u32, null), hitAction(&boxes, 38, 8));
}

test "margins shrink automatic width, advance flow, and never create hit targets" {
    const blocks = [_]Block{
        .{ .id = 1, .text = "Go", .kind = .control, .margin = .{ .left = 10, .right = 20, .top = 2, .bottom = 4 } },
        .{ .id = 2, .text = "Next", .kind = .control, .margin = .{ .top = 3, .bottom = 7 } },
    };
    var boxes: [2]Box = undefined;
    var lines: [2]Line = undefined;
    const result = try layout(&blocks, .{ .width = 100, .height = 30, .scroll_y = 8 }, &boxes, &lines);
    try std.testing.expectEqual(Rect{ .x = 18, .y = 10, .width = 54, .height = 24 }, boxes[0].rect);
    try std.testing.expectEqual(Rect{ .x = 18, .y = 2, .width = 54, .height = 24 }, boxes[0].visible.?);
    try std.testing.expectEqual(Rect{ .x = 8, .y = 47, .width = 84, .height = 24 }, boxes[1].rect);
    try std.testing.expectEqual(@as(u32, 86), result.document_height);
    try std.testing.expectEqual(@as(?u32, null), hitAction(&boxes, 17, 2));
    try std.testing.expectEqual(@as(?u32, 1), hitAction(&boxes, 18, 2));
    try std.testing.expectEqual(@as(?u32, null), hitAction(&boxes, 72, 2));
    try std.testing.expectEqual(@as(?u32, null), hitAction(&boxes, 18, 26));
}

test "the same authored dimensions produce different content and border boxes" {
    const blocks = [_]Block{
        .{ .id = 1, .text = "abc", .content_width = 24, .content_height = 40 },
        .{ .id = 2, .text = "abc", .content_width = 24, .content_height = 40, .box_sizing = .border_box },
    };
    var boxes: [2]Box = undefined;
    var lines: [3]Line = undefined;
    _ = try layout(&blocks, .{ .width = 100, .height = 100 }, &boxes, &lines);
    try std.testing.expectEqual(Rect{ .x = 8, .y = 8, .width = 32, .height = 48 }, boxes[0].rect);
    try std.testing.expectEqual(Rect{ .x = 8, .y = 62, .width = 24, .height = 40 }, boxes[1].rect);
    try std.testing.expectEqual(@as(usize, 1), boxes[0].line_count);
    try std.testing.expectEqual(@as(usize, 2), boxes[1].line_count);
    try std.testing.expectEqual(@as(usize, 2), lines[1].byte_end);
    try std.testing.expectEqual(@as(usize, 2), lines[2].byte_start);
}

test "pre-wrap word breaks preserve source offsets, indentation, and blank lines" {
    const block: Block = .{ .id = 1, .text = " a bc\n\n    xx", .white_space = .pre_wrap };
    var boxes: [1]Box = undefined;
    var lines: [5]Line = undefined;
    const result = try layout(&.{block}, .{ .width = 4, .height = 100, .outer = 0, .padding = 0, .cell_width = 1 }, &boxes, &lines);
    try std.testing.expectEqual(@as(usize, 5), result.lines_written);
    for (&lines, [_][]const u8{ " a ", "bc", "", "    ", "xx" }) |line, bytes| {
        try std.testing.expectEqualStrings(bytes, block.text[line.byte_start..line.byte_end]);
        try std.testing.expectEqual(bytes.len, line.rect.width);
    }
}

test "pre and nowrap keep lines unwrapped or reject actual overrun atomically" {
    const opt: Options = .{ .width = 4, .height = 100, .outer = 0, .padding = 0, .cell_width = 1 };
    var boxes: [1]Box = undefined;
    var lines: [2]Line = undefined;
    const pre_result = try layout(&.{.{ .id = 1, .text = "ab\n cd", .white_space = .pre }}, opt, &boxes, &lines);
    try std.testing.expectEqual(@as(usize, 2), pre_result.lines_written);
    try std.testing.expectEqual(@as(u32, 3), lines[1].rect.width);
    const before_boxes = boxes;
    const before_lines = lines;
    for ([_]WhiteSpace{ .pre, .nowrap }) |ws| {
        try std.testing.expectError(error.InvalidMetrics, layout(&.{.{ .id = 1, .text = "abcde", .white_space = ws }}, opt, &boxes, &lines));
    }
    try std.testing.expectEqualDeep(before_boxes, boxes);
    try std.testing.expectEqualDeep(before_lines, lines);
    const nowrap_result = try layout(&.{.{ .id = 1, .text = "a bc", .white_space = .nowrap }}, opt, &boxes, &lines);
    try std.testing.expectEqual(@as(usize, 1), nowrap_result.lines_written);
}

test "invalid custom metrics do not leave a partial frame" {
    const opt: Options = .{ .width = 100, .height = 100 };
    const good: Block = .{ .id = 1, .text = "ok" };
    const other: Block = .{ .id = 2, .text = "xy" };
    var boxes: [2]Box = undefined;
    var lines: [2]Line = undefined;
    _ = try layout(&.{ good, other }, opt, &boxes, &lines);
    const good_boxes = boxes;
    const good_lines = lines;
    const bad = [_]Block{
        .{ .id = 2, .text = "xy", .margin = .{ .left = std.math.maxInt(u32) } },
        .{ .id = 2, .text = "xy", .padding = .{ .left = 50, .right = 50 } },
        .{ .id = 2, .text = "xy", .content_width = 6, .box_sizing = .border_box },
        .{ .id = 2, .text = "xy", .content_height = 20, .box_sizing = .border_box },
    };
    for (bad) |later| try std.testing.expectError(error.InvalidMetrics, layout(&.{ good, later }, opt, &boxes, &lines));
    try std.testing.expectEqualDeep(good_boxes, boxes);
    try std.testing.expectEqualDeep(good_lines, lines);
}

test "uniform border participates in the box model and text positioning" {
    const blocks = [_]Block{
        .{ .id = 1, .text = "ab", .content_width = 32, .content_height = 28, .border_width = 2 },
        .{ .id = 2, .text = "ab", .content_width = 32, .content_height = 28, .border_width = 2, .box_sizing = .border_box },
    };
    const opt: Options = .{ .width = 100, .height = 100 };
    var boxes: [2]Box = undefined;
    var lines: [2]Line = undefined;
    _ = try layout(&blocks, opt, &boxes, &lines);
    try std.testing.expectEqual(Rect{ .x = 8, .y = 8, .width = 44, .height = 40 }, boxes[0].rect);
    try std.testing.expectEqual(Rect{ .x = 14, .y = 14, .width = 16, .height = 16 }, lines[0].rect);
    try std.testing.expectEqual(Rect{ .x = 8, .y = 54, .width = 32, .height = 28 }, boxes[1].rect);
    try std.testing.expectEqual(Rect{ .x = 14, .y = 60, .width = 16, .height = 16 }, lines[1].rect);
    try std.testing.expectError(error.InvalidMetrics, measure(&.{.{ .id = 1, .text = "ab", .border_width = std.math.maxInt(u32) }}, opt));
}

test "flat width clamps preserve the containing width and reject unsupported fractions" {
    const opt: Options = .{ .width = 416, .height = 90 };
    const block: Block = .{
        .id = 1,
        .text = "x",
        .relative_width = 75,
        .min_width = .{ .percent = 50 },
        .max_width = .{ .px = 100 },
        .box_sizing = .border_box,
        .margin = .{ .left = 7, .right = 11 },
        .border_width = 3,
    };
    var boxes: [1]Box = undefined;
    var lines: [1]Line = undefined;
    _ = try layout(&.{block}, opt, &boxes, &lines);
    try std.testing.expectEqual(Rect{ .x = 15, .y = 8, .width = 200, .height = 30 }, boxes[0].rect);
    try std.testing.expectEqual(@as(u32, 22), lines[0].rect.x);
    var fractional = opt;
    fractional.width = 417;
    const previous = boxes[0];
    try std.testing.expectError(error.InvalidMetrics, layout(&.{block}, fractional, &boxes, &lines));
    try std.testing.expectEqual(previous, boxes[0]);
}

test "empty boxes do not create a line, and sub-cell widths still paint" {
    const blocks = [_]Block{
        .{ .id = 1, .text = "", .content_width = 5, .content_height = 3 },
        .{ .id = 2, .text = "", .content_width = 0, .content_height = 0 },
        .{ .id = 3, .text = "", .content_width = 12 },
        .{ .id = 4, .text = "\n", .content_width = 12, .white_space = .pre },
    };
    var boxes: [4]Box = undefined;
    var lines: [2]Line = undefined;
    const result = try layout(&blocks, .{ .width = 100, .height = 100, .padding = 0, .gap = 0 }, &boxes, &lines);
    try std.testing.expectEqual(@as(usize, 2), result.lines_written);
    try std.testing.expectEqual(Rect{ .x = 8, .y = 8, .width = 5, .height = 3 }, boxes[0].rect);
    try std.testing.expect(boxes[0].visible != null);
    try std.testing.expect(boxes[1].visible == null and boxes[2].visible == null);
    try std.testing.expectEqual(@as(u32, 32), boxes[3].rect.height);
}

fn fixtureProportionalFont() TextMetrics {
    var advances: [ascii_printable_count]u32 = @splat(5 * subpixels_per_px);
    advances['W' - ' '] = 9 * subpixels_per_px;
    advances['i' - ' '] = 3 * subpixels_per_px + 32;
    advances[' ' - ' '] = 2 * subpixels_per_px;
    return .{
        .face = .{
            .face_id = 71,
            .ascent_64 = 10 * subpixels_per_px,
            .descent_64 = 3 * subpixels_per_px,
            .normal_line_height = 14,
            .advances_64 = advances,
        },
        .font_px = 12,
        .line_height = 16,
        .alignment = .center,
    };
}

test "trusted proportional line wrapping owns exact subpixel origins and baselines" {
    const font = fixtureProportionalFont();
    const blocks = [_]Block{.{ .id = 4, .text = "Wi Wi", .content_width = 22, .font = &font }};
    const opt: Options = .{ .width = 40, .height = 40, .outer = 0, .padding = 0, .gap = 0 };
    var boxes: [1]Box = undefined;
    var lines: [2]Line = undefined;
    const result = try layout(&blocks, opt, &boxes, &lines);
    try std.testing.expectEqual(@as(usize, 2), result.lines_written);
    try std.testing.expectEqual(@as(u32, 32), result.document_height);
    try std.testing.expectEqual(@as(u32, 4), lines[0].rect.x);
    try std.testing.expectEqual(@as(u32, 304), lines[0].font.?.x_64);
    try std.testing.expectEqual(@as(u32, 800), lines[0].font.?.advance_64);
    try std.testing.expectEqual(@as(i64, 736), lines[0].font.?.baseline_64);
    try std.testing.expectEqual(@as(i64, 1760), lines[1].font.?.baseline_64);
    try std.testing.expectEqual(@as(usize, 2), lines[0].byte_end);
    try std.testing.expectEqual(@as(usize, 3), lines[1].byte_start);
    try std.testing.expectEqual(@as(usize, 5), lines[1].byte_end);
}

test "trusted metrics preflight atomically rejects unavailable glyphs overflow and non-word wraps" {
    var font = fixtureProportionalFont();
    const opt: Options = .{ .width = 40, .height = 40, .outer = 0, .padding = 0, .gap = 0 };
    var boxes: [1]Box = undefined;
    var lines: [2]Line = undefined;
    const blocks = [_]Block{.{ .id = 4, .text = "Wi Wi", .content_width = 22, .font = &font }};
    _ = try layout(&blocks, opt, &boxes, &lines);
    const prev_boxes = boxes;
    const prev_lines = lines;
    try std.testing.expectError(error.UnsupportedTextWrapping, layout(&.{.{ .id = 5, .text = "Wi--Wi", .content_width = 22, .font = &font }}, opt, &boxes, &lines));
    try std.testing.expectError(error.UnsupportedTextWrapping, layout(&.{.{ .id = 5, .text = "Wi Wi", .content_width = 22, .white_space = .nowrap, .font = &font }}, opt, &boxes, &lines));
    try std.testing.expectError(error.UnsupportedTextWrapping, layout(&.{.{ .id = 5, .text = "WiWi", .content_width = 22, .font = &font }}, opt, &boxes, &lines));
    font.face.advances_64['W' - ' '] = 0;
    try std.testing.expectError(error.UnsupportedText, layout(&blocks, opt, &boxes, &lines));
    try std.testing.expectEqualDeep(prev_boxes, boxes);
    try std.testing.expectEqualDeep(prev_lines, lines);
}

test "nonnegative margins collapse adjoining siblings and eligible empty self margins" {
    const blocks = [_]Block{
        .{ .id = 1, .text = "", .content_height = 10, .margin = .{ .top = 20, .bottom = 10 } },
        .{ .id = 2, .text = "", .margin = .{ .top = 30, .bottom = 35 } },
        .{ .id = 3, .text = "", .content_height = 10, .margin = .{ .top = 25, .bottom = 40 } },
    };
    const opt: Options = .{ .width = 128, .height = 128, .outer = 0, .padding = 0, .gap = 0, .margin_collapse = .{ .before = true, .after = true } };
    var boxes: [3]Box = undefined;
    const result = try layout(&blocks, opt, &boxes, &.{});
    try std.testing.expectEqual(@as(i32, 20), result.collapsed_before.value());
    try std.testing.expectEqual(@as(i32, 40), result.collapsed_after.value());
    try std.testing.expectEqual(@as(u32, 55), result.document_height);
    try std.testing.expect(!result.collapses_through);
    try std.testing.expectEqual(@as(u32, 0), boxes[0].rect.y);
    try std.testing.expectEqual(@as(u32, 40), boxes[1].rect.y);
    try std.testing.expectEqual(@as(u32, 45), boxes[2].rect.y);
    try std.testing.expect(boxes[1].visible == null);
}

test "edge widths participate independently and prevent self collapse" {
    const blocks = [_]Block{
        .{ .id = 1, .text = "x", .content_width = 20, .content_height = 20, .box_sizing = .border_box, .border_edges = .{ .top = 2, .right = 4, .bottom = 1, .left = 3 } },
        .{ .id = 2, .text = "", .margin = .{ .top = 3, .bottom = 9 }, .border_edges = .{ .top = 1 } },
        .{ .id = 3, .text = "", .content_height = 5, .margin = .{ .top = 4, .bottom = 2 } },
    };
    const opt: Options = .{ .width = 128, .height = 128, .outer = 0, .padding = 0, .gap = 0, .margin_collapse = .{} };
    var boxes: [3]Box = undefined;
    var lines: [1]Line = undefined;
    const result = try layout(&blocks, opt, &boxes, &lines);
    try std.testing.expectEqualDeep(Rect{ .x = 0, .y = 0, .width = 20, .height = 20 }, boxes[0].rect);
    try std.testing.expectEqualDeep(Rect{ .x = 3, .y = 2, .width = 8, .height = 16 }, lines[0].rect);
    try std.testing.expectEqual(@as(u32, 23), boxes[1].rect.y);
    try std.testing.expectEqual(@as(u32, 1), boxes[1].rect.height);
    try std.testing.expectEqual(@as(u32, 33), boxes[2].rect.y);
    try std.testing.expectEqual(@as(u32, 40), result.document_height);
}

test "fractional line height changes following block, baseline and hit without rounding accumulation" {
    var font = fixtureProportionalFont();
    font.line_height_64 = 16 * subpixels_per_px + 17;
    const opt: Options = .{ .width = 40, .height = 40, .outer = 0, .padding = 0, .gap = 0 };
    const blocks = [_]Block{
        .{ .id = 1, .text = "Wi Wi", .content_width = 22, .font = &font },
        .{ .id = 2, .text = "x", .kind = .control, .content_height = 20 },
    };
    var boxes: [2]Box = undefined;
    var lines: [3]Line = undefined;
    const result = try layout(&blocks, opt, &boxes, &lines);
    try std.testing.expectEqual(@as(u32, 1041), lines[1].font.?.top_64);
    try std.testing.expectEqual(@as(i64, 1785), lines[1].font.?.baseline_64);
    try std.testing.expectEqualDeep(VerticalGeometry{ .y_64 = 2082, .height_64 = 1280 }, boxes[1].precise.?);
    try std.testing.expectEqualDeep(VerticalGeometry{ .y_64 = 2082, .height_64 = 478 }, boxes[1].visible_precise.?);
    try std.testing.expect(hitAction(&boxes, 0, 32) == null);
    try std.testing.expectEqual(@as(?u32, 2), hitAction(&boxes, 0, 33));
    try std.testing.expectEqual(@as(?u32, 3362), result.document_height_64);
}

test "mixed flow places flex container and children before following leaf and keeps actions exact" {
    const blocks = [_]Block{
        .{ .id = 1, .text = "", .content_height = 3 },
        .{ .id = 2, .text = "", .padding = .{ .top = 2, .right = 2, .bottom = 2, .left = 2 }, .flex_row = .{ .wrap = true, .column_gap = 4, .row_gap = 5 } },
        .{ .id = 3, .text = "Go", .kind = .link, .content_width = 36, .content_height = 20, .flex_item = true },
        .{ .id = 4, .text = "", .content_width = 38, .content_height = 11, .flex_item = true },
        .{ .id = 5, .text = "", .content_width = 30, .content_height = 10, .flex_item = true },
        .{ .id = 6, .text = "", .content_height = 2 },
    };
    const opt: Options = .{ .width = 82, .height = 80, .outer = 0, .padding = 0, .gap = 0, .margin_collapse = .{} };
    var boxes: [6]Box = undefined;
    var lines: [2]Line = undefined;
    const result = try layout(&blocks, opt, &boxes, &lines);
    try std.testing.expectEqual(@as(usize, 1), result.lines_written);
    try std.testing.expectEqualDeep(Rect{ .x = 0, .y = 3, .width = 82, .height = 39 }, boxes[1].rect);
    try std.testing.expectEqualDeep(Rect{ .x = 2, .y = 5, .width = 36, .height = 20 }, boxes[2].rect);
    try std.testing.expectEqualDeep(Rect{ .x = 42, .y = 5, .width = 38, .height = 11 }, boxes[3].rect);
    try std.testing.expectEqualDeep(Rect{ .x = 2, .y = 30, .width = 30, .height = 10 }, boxes[4].rect);
    try std.testing.expectEqualDeep(Rect{ .x = 0, .y = 42, .width = 82, .height = 2 }, boxes[5].rect);
    try std.testing.expectEqual(@as(?u32, 3), hitAction(&boxes, 3, 6));
    try std.testing.expect(hitAction(&boxes, 40, 6) == null);
    try std.testing.expectEqual(@as(u32, 3), lines[0].node_id);
    const preserve = boxes;
    var bad = blocks;
    bad[1].flex_row.?.wrap = false;
    try std.testing.expectError(error.UnsupportedFlexOverflow, layout(&bad, opt, &boxes, &lines));
    try std.testing.expectEqualDeep(preserve, boxes);
}

test "trusted Unicode bank measures verified scalars once and never admits continuation bytes" {
    var face: FaceMetrics = .{ .face_id = 1, .ascent_64 = 640, .descent_64 = 192, .normal_line_height = 14, .advances_64 = @splat(320) };
    face.unicode[0] = .{ .byte_start = 1, .byte_len = 2, .glyph_id = 171, .advance_64 = 400 };
    face.unicode[1] = .{ .byte_start = 4, .byte_len = 3, .glyph_id = 1973, .advance_64 = 650 };
    face.unicode_count = 2;
    const font: TextMetrics = .{ .face = face, .font_px = 14, .line_height = 14 };
    const options: Options = .{ .width = 120, .height = 100 };
    const blocks = [_]Block{.{ .id = 1, .text = "Aé ẞ", .font = &font }};
    var geom: [1]Box = undefined;
    var lines: [2]Line = undefined;
    const result = try layout(&blocks, options, &geom, &lines);
    try std.testing.expectEqual(@as(usize, 1), result.lines_written);
    try std.testing.expectEqual(@as(usize, 7), lines[0].byte_end);
    try std.testing.expectEqual(@as(u32, 1690), lines[0].font.?.advance_64);
    try std.testing.expectEqual(null, font.face.clusterAt(blocks[0].text, 2));
    try std.testing.expectEqual(null, font.face.clusterAt(blocks[0].text, 6));
    try std.testing.expectError(error.UnsupportedText, layout(&.{.{ .id = 3, .text = "A\xc3\x20 ẞ", .font = &font }}, options, &geom, &lines));
    try std.testing.expectError(error.UnsupportedTextWrapping, layout(&.{.{ .id = 4, .text = "Aé ẞ", .font = &font, .content_width = 11 }}, options, &geom, &lines));
}

test "flex lengths clamp and refreeze, preserving CSS order independent of node identity" {
    const blocks = [_]Block{
        .{ .id = 1, .text = "", .content_width = 125, .content_height = 30, .flex_row = .{} },
        .{ .id = 2, .text = "", .flex_item = true, .content_height = 10, .max_width = .{ .px = 25 }, .flex_sizing = .{ .basis = .{ .px = 20 }, .grow = 1 } },
        .{ .id = 3, .text = "", .flex_item = true, .content_height = 10, .flex_sizing = .{ .basis = .{ .px = 20 }, .grow = 1, .order = -1 } },
        .{ .id = 4, .text = "", .flex_item = true, .content_height = 10, .flex_sizing = .{ .basis = .{ .px = 20 }, .grow = 1 } },
    };
    const opt: Options = .{ .width = 160, .height = 160, .outer = 0, .padding = 0, .gap = 0 };
    var boxes: [4]Box = undefined;
    var lines: [0]Line = .{};
    _ = try layout(&blocks, opt, &boxes, &lines);
    try std.testing.expectEqualDeep(Rect{ .x = 50, .y = 0, .width = 25, .height = 10 }, boxes[1].rect);
    try std.testing.expectEqualDeep(Rect{ .x = 0, .y = 0, .width = 50, .height = 10 }, boxes[2].rect);
    try std.testing.expectEqualDeep(Rect{ .x = 75, .y = 0, .width = 50, .height = 10 }, boxes[3].rect);
}

test "column reverse uses actual cross alignment and flexes definite heights" {
    const blocks = [_]Block{
        .{ .id = 1, .text = "", .content_width = 80, .content_height = 120, .flex_row = .{ .direction = .column_reverse, .alignment = .center } },
        .{ .id = 2, .text = "", .flex_item = true, .content_width = 30, .flex_sizing = .{ .basis = .{ .px = 30 }, .grow = 1 } },
        .{ .id = 3, .text = "", .flex_item = true, .content_width = 50, .flex_sizing = .{ .basis = .{ .px = 40 }, .grow = 1 } },
    };
    const opt: Options = .{ .width = 160, .height = 160, .outer = 0, .padding = 0, .gap = 0 };
    var boxes: [3]Box = undefined;
    var lines: [0]Line = .{};
    _ = try layout(&blocks, opt, &boxes, &lines);
    try std.testing.expectEqualDeep(Rect{ .x = 25, .y = 65, .width = 30, .height = 55 }, boxes[1].rect);
    try std.testing.expectEqualDeep(Rect{ .x = 15, .y = 0, .width = 50, .height = 65 }, boxes[2].rect);
}

test "trusted preserved segment breaks keep empty rows without creating a final extra row" {
    const font = fixtureProportionalFont();
    const opt: Options = .{ .width = 40, .height = 80, .outer = 0, .padding = 0, .gap = 0 };
    var boxes: [1]Box = undefined;
    var lines: [3]Line = undefined;
    for ([_]WhiteSpace{ .pre, .pre_wrap }) |ws| {
        const block: Block = .{ .id = 4, .text = " W\n\ni X\n", .content_width = 22, .font = &font, .white_space = ws };
        const result = try layout(&.{block}, opt, &boxes, &lines);
        try std.testing.expectEqual(@as(usize, 3), result.lines_written);
        try std.testing.expectEqual(@as(u32, 48), result.document_height);
        try std.testing.expectEqual(@as(u32, 704), lines[0].font.?.advance_64);
        try std.testing.expectEqual(@as(usize, 3), lines[1].byte_start);
        try std.testing.expectEqual(lines[1].byte_start, lines[1].byte_end);
        try std.testing.expectEqual(@as(usize, 4), lines[2].byte_start);
        try std.testing.expectEqual(@as(u32, 672), lines[2].font.?.advance_64);
        var overflow = block;
        overflow.content_width = 8;
        const before = lines;
        try std.testing.expectError(error.UnsupportedTextWrapping, layout(&.{overflow}, opt, &boxes, &lines));
        try std.testing.expectEqualDeep(before, lines);
    }
}

test "Grid area is shared by prepared paint and hit geometry, with asymmetric insets" {
    const columns = [_]grid.Track{
        .{ .fixed = .{ .percent = 250_000 } },
        .{ .flex = .{ .minimum = .{ .px_64 = 0 }, .factor = 1_000_000 } },
    };
    const rows = [_]grid.Track{ .{ .fixed = .{ .px_64 = 20 * 64 } }, .{ .fixed = .{ .px_64 = 30 * 64 } } };
    const inputs = [_]Block{
        .{ .id = 1, .text = "", .padding = .{ .left = 5, .right = 7, .top = 8, .bottom = 6 }, .border_width = 4, .grid_template = .{ .columns = &columns, .rows = &rows, .column_gap = 4, .row_gap = 6 } },
        .{ .id = 2, .text = "", .kind = .control, .content_width = 30, .content_height = 20, .flex_item = true, .grid_item = .{ .column_start = 1, .row_start = 1 } },
        .{ .id = 3, .text = "", .flex_item = true, .grid_item = .{} },
        .{ .id = 4, .text = "", .flex_item = true, .grid_item = .{} },
    };
    var boxes: [4]Box = undefined;
    var lines: [4]Line = undefined;
    const options: Options = .{ .width = 400, .height = 120, .padding = 0, .outer = 0, .gap = 0 };
    const result = try layout(&inputs, options, &boxes, &lines);
    try std.testing.expectEqual(@as(u32, 78), result.document_height);
    try std.testing.expectEqualDeep(Rect{ .x = 108, .y = 38, .width = 30, .height = 20 }, boxes[1].rect);
    try std.testing.expectEqualDeep(Rect{ .x = 9, .y = 12, .width = 95, .height = 20 }, boxes[2].rect);
    try std.testing.expectEqual(@as(?u32, 2), hitAction(&boxes, 108, 38));
    try std.testing.expectEqual(@as(?u32, null), hitAction(&boxes, 107, 38));

    var overlap = inputs;
    overlap[3].grid_item = overlap[1].grid_item;
    const before = boxes;
    try std.testing.expectError(error.UnsupportedGridScope, layout(&overlap, options, &boxes, &lines));
    try std.testing.expectEqualDeep(before, boxes);
}

test "text intrinsic contributions share measured advances and soft line opportunities" {
    const font = fixtureProportionalFont();
    var block: Block = .{ .id = 9, .text = "Wi WWW", .font = &font };
    const w = subpixels_per_px;
    try std.testing.expectEqual(InlineIntrinsic{ .min_64 = 27 * w, .max_64 = 41 * w + 32 }, try intrinsicInlineSize(block));
    block.inline_advances_64 = &.{ 0, 0, 0, 0, 10 * w, 0 };
    try std.testing.expectEqual(InlineIntrinsic{ .min_64 = 28 * w, .max_64 = 42 * w + 32 }, try intrinsicInlineSize(block));
    block.white_space = .nowrap;
    try std.testing.expectEqual(InlineIntrinsic{ .min_64 = 42 * w + 32, .max_64 = 42 * w + 32 }, try intrinsicInlineSize(block));
    block = .{ .id = 9, .text = "WW\nWWW\n", .font = &font, .white_space = .pre, .intrinsic_width = .min_content };
    try std.testing.expectEqual(InlineIntrinsic{ .min_64 = 27 * w, .max_64 = 27 * w }, try intrinsicInlineSize(block));
    block.white_space = .pre_wrap;
    try std.testing.expectEqual(InlineIntrinsic{ .min_64 = 27 * w, .max_64 = 27 * w }, try intrinsicInlineSize(block));
    block.text = "WW   ";
    try std.testing.expectEqual(InlineIntrinsic{ .min_64 = 18 * w, .max_64 = 24 * w }, try intrinsicInlineSize(block));
}

test "fit-content clamps available content without dropping border-box padding" {
    const font = fixtureProportionalFont();
    var block: Block = .{ .id = 10, .text = "WW WWW", .font = &font, .padding = Insets.uniform(3), .border_width = 1, .box_sizing = .border_box, .intrinsic_width = .fit_content };
    var boxes: [1]Box = undefined;
    var lines: [3]Line = undefined;
    var opt: Options = .{ .width = 42, .height = 80, .outer = 0, .padding = 0, .gap = 0 };
    try std.testing.expectEqual(@as(usize, 2), (try layout(&.{block}, opt, &boxes, &lines)).lines_written);
    try std.testing.expectEqual(@as(u32, 42), boxes[0].rect.width);
    block.intrinsic_width = .min_content;
    try std.testing.expectEqual(@as(usize, 2), (try layout(&.{block}, opt, &boxes, &lines)).lines_written);
    try std.testing.expectEqual(@as(u32, 35), boxes[0].rect.width);
    opt.width = 80;
    block.intrinsic_width = .max_content;
    try std.testing.expectEqual(@as(usize, 1), (try layout(&.{block}, opt, &boxes, &lines)).lines_written);
    try std.testing.expectEqual(@as(u32, 55), boxes[0].rect.width);
}

test "overflow wrap emergency breaks preserve ordinary breaks and differ at min-content" {
    const font = fixtureProportionalFont();
    const options: Options = .{ .width = 60, .height = 100, .outer = 0, .padding = 0, .gap = 0 };
    var boxes: [1]Box = undefined;
    var lines: [6]Line = undefined;
    var block: Block = .{ .id = 1, .text = "Wi WWW", .font = &font, .content_width = 18 };
    try std.testing.expectError(error.UnsupportedTextWrapping, layout(&.{block}, options, &boxes, &lines));
    for ([_]OverflowWrap{ .anywhere, .break_word }) |wrap| {
        block.overflow_wrap = wrap;
        const intrinsic = try intrinsicInlineSize(block);
        try std.testing.expectEqual(@as(u32, if (wrap == .anywhere) 9 * 64 else 27 * 64), intrinsic.min_64);
        try std.testing.expectEqual(@as(u32, 41 * 64 + 32), intrinsic.max_64);
        const result = try layout(&.{block}, options, &boxes, &lines);
        try std.testing.expectEqual(@as(usize, 3), result.lines_written);
        try std.testing.expectEqualStrings("Wi", block.text[lines[0].byte_start..lines[0].byte_end]);
        try std.testing.expectEqualStrings("WW", block.text[lines[1].byte_start..lines[1].byte_end]);
        try std.testing.expectEqualStrings("W", block.text[lines[2].byte_start..lines[2].byte_end]);
    }
    block.content_width = 42;
    block.white_space = .nowrap;
    block.overflow_wrap = .anywhere;
    try std.testing.expectEqual(@as(u32, 41 * 64 + 32), (try intrinsicInlineSize(block)).min_64);
    try std.testing.expectEqual(@as(usize, 1), (try layout(&.{block}, options, &boxes, &lines)).lines_written);
    const box_before = boxes[0];
    const line_before = lines[0];
    block.white_space = .normal;
    block.content_width = 8;
    try std.testing.expectError(error.UnsupportedTextWrapping, layout(&.{block}, options, &boxes, &lines));
    try std.testing.expectEqualDeep(box_before, boxes[0]);
    try std.testing.expectEqualDeep(line_before, lines[0]);
}

test "forced break markers split trusted normalized text but are never painted" {
    const font = fixtureProportionalFont();
    const options: Options = .{ .width = 60, .height = 100, .outer = 0, .padding = 0, .gap = 0 };
    var boxes: [1]Box = undefined;
    var lines: [6]Line = undefined;
    var block: Block = .{ .id = 1, .text = "Wi\n\nWWW\n", .font = &font, .content_width = 42 };
    try std.testing.expectError(error.UnsupportedText, layout(&.{block}, options, &boxes, &lines));
    block.forced_break = true;
    const result = try layout(&.{block}, options, &boxes, &lines);
    try std.testing.expectEqual(@as(usize, 3), result.lines_written);
    try std.testing.expectEqual(@as(u32, 48), result.document_height);
    try std.testing.expectEqualStrings("Wi", block.text[lines[0].byte_start..lines[0].byte_end]);
    try std.testing.expectEqualStrings("", block.text[lines[1].byte_start..lines[1].byte_end]);
    try std.testing.expectEqualStrings("WWW", block.text[lines[2].byte_start..lines[2].byte_end]);
    try std.testing.expectEqual(InlineIntrinsic{ .min_64 = 27 * 64, .max_64 = 27 * 64 }, try intrinsicInlineSize(block));
}

test "ordinary flexible Grid spans measure outer edges separately from the item's automatic content minimum" {
    const opt: Options = .{ .width = 430, .height = 160, .outer = 0, .padding = 0, .gap = 0 };
    const source = [_]grid.Track{
        .{ .flex = .{ .minimum = .{ .px_64 = 0 }, .factor = grid.scale, .minimum_is_auto = true } },
        .{ .flex = .{ .minimum = .{ .px_64 = 0 }, .factor = grid.scale, .minimum_is_auto = true } },
        .{ .flex = .{ .minimum = .{ .px_64 = 0 }, .factor = grid.scale, .minimum_is_auto = true } },
    };
    const items = [_]grid.Item{ .{ .column_span = 2 }, .{} };
    const cells = [_]grid.Cell{ .{ .row = 0, .column = 0 }, .{ .row = 1, .column = 0 } };
    const font = fixtureProportionalFont();
    var child = [_]Block{
        .{ .id = 2, .text = "WWWWWWWWWWWW", .font = &font, .padding = Insets.uniform(2), .content_width = 32, .box_sizing = .border_box, .flex_item = true, .grid_item = items[0] },
        .{ .id = 3, .text = "", .content_width = 20, .flex_item = true, .grid_item = items[1] },
    };
    var slots: [grid.max_tracks]grid.Track = undefined;
    try std.testing.expectError(error.UnsupportedGridScope, resolveDefiniteOrdinaryGridFlexMinimum(&source, &cells, &items, &child, &slots, false, 0, &.{}, opt, true));
    var solved = try resolveDefiniteOrdinaryGridFlexMinimum(&source, &cells, &items, &child, &slots, true, 0, &.{}, opt, true);
    try std.testing.expectEqual(@as(u32, 20 * 64), solved[0].flex.minimum.px_64);
    try std.testing.expectEqual(@as(u32, 16 * 64), solved[1].flex.minimum.px_64);
    child[0].content_width = null;
    try std.testing.expectEqual(@as(u32, 4 * 64), try ordinaryFlexibleGridMinimum(child[0], 2, null, opt, true));
    solved = try resolveDefiniteOrdinaryGridFlexMinimum(&source, &cells, &items, &child, &slots, true, 10 * 64, &.{}, opt, true);
    try std.testing.expectEqual(@as(u32, 20 * 64), solved[0].flex.minimum.px_64);
    try std.testing.expectEqual(@as(u32, 0), solved[1].flex.minimum.px_64);
    child[0].relative_width = 500_000;
    try std.testing.expectError(error.UnsupportedGridScope, resolveDefiniteOrdinaryGridFlexMinimum(&source, &cells, &items, &child, &slots, true, 0, &.{}, opt, true));
}

test "Grid computes singleton fractional auto minima before sharing remaining space" {
    const columns = [_]grid.Track{
        .{ .flex = .{ .minimum = .{ .px_64 = 0 }, .factor = grid.scale, .minimum_is_auto = true } },
        .{ .flex = .{ .minimum = .{ .px_64 = 0 }, .factor = grid.scale, .minimum_is_auto = true } },
    };
    const rows = [_]grid.Track{.{ .fixed = .{ .px_64 = 24 * subpixels_per_px } }};
    const font = fixtureProportionalFont();
    var inputs = [_]Block{
        .{ .id = 1, .text = "", .content_width = 160, .grid_template = .{ .columns = &columns, .rows = &rows } },
        .{ .id = 2, .text = "WWWWWWWWWWWW", .font = &font, .padding = .{ .left = 3, .right = 1 }, .flex_item = true, .grid_item = .{} },
        .{ .id = 3, .text = "", .kind = .control, .content_width = 48, .content_height = 20, .flex_item = true, .grid_item = .{} },
    };
    var boxes: [3]Box = undefined;
    var lines: [4]Line = undefined;
    const opt: Options = .{ .width = 400, .height = 120, .padding = 0, .outer = 0, .gap = 0 };
    const result = try layout(&inputs, opt, &boxes, &lines);
    try std.testing.expectEqual(@as(usize, 2), result.lines_written);
    try std.testing.expectEqual(@as(u32, 108 * subpixels_per_px), lines[0].font.?.advance_64);
    try std.testing.expectEqualDeep(Rect{ .x = 0, .y = 0, .width = 112, .height = 24 }, boxes[1].rect);
    try std.testing.expectEqualDeep(Rect{ .x = 112, .y = 0, .width = 48, .height = 20 }, boxes[2].rect);
    try std.testing.expectEqual(@as(?u32, 3), hitAction(&boxes, 112, 0));

    // The same text spanning two flexible tracks has no automatic
    // minimum, independently of the measured singleton contribution.
    inputs[1].padding = null;
    inputs[1].grid_item = .{ .column_span = 2 };
    try std.testing.expectEqual(@as(u32, 0), try gridAutoMinimumContribution(inputs[1], true, 2));
    inputs[1].content_width = 150;
    try std.testing.expectError(error.UnsupportedGridScope, gridAutoMinimumContribution(inputs[1], true, 2));

    // Explicit minimum width contributes independently of text sizing.
    inputs[1].text = "";
    inputs[1].content_width = null;
    inputs[1].font = null;
    inputs[1].grid_item = .{};
    inputs[1].min_width = .{ .px = 100 };
    _ = try layout(&inputs, opt, &boxes, &lines);
    try std.testing.expectEqual(@as(u32, 100), boxes[2].rect.x);
}

test "flex auto minimum freezes at measured word width and reflows before cross sizing" {
    var font = fixtureProportionalFont();
    font.face.advances_64 = @splat(10 * subpixels_per_px);
    font.face.tight_cell_ink = true;
    var blocks = [_]Block{
        .{ .id = 1, .text = "", .content_width = 100, .flex_row = .{} },
        .{ .id = 2, .text = "AAAAAAAA BBBB", .font = &font, .flex_item = true, .flex_sizing = .{ .basis = .{ .px = 90 } } },
        .{ .id = 3, .text = "", .flex_item = true, .flex_sizing = .{ .basis = .{ .px = 90 } } },
        .{ .id = 4, .text = "", .content_width = 10, .content_height = 5 },
    };
    const opt: Options = .{ .width = 160, .height = 120, .outer = 0, .padding = 0, .gap = 0 };
    var boxes: [4]Box = undefined;
    var lines: [3]Line = undefined;
    const result = try layout(&blocks, opt, &boxes, &lines);
    try std.testing.expectEqual(@as(usize, 2), result.lines_written);
    try std.testing.expectEqual(@as(u32, 80), boxes[1].rect.width);
    try std.testing.expectEqual(@as(u32, 20), boxes[2].rect.width);
    try std.testing.expectEqual(@as(u32, 80), boxes[2].rect.x);
    try std.testing.expectEqual(@as(u32, 32), boxes[3].rect.y);
    try std.testing.expectEqual(@as(usize, 8), lines[0].byte_end);
    try std.testing.expectEqual(@as(usize, 9), lines[1].byte_start);
    blocks[1].flex_overflow = .clip;
    _ = try layout(&blocks, opt, &boxes, &lines);
    try std.testing.expectEqual(@as(u32, 80), boxes[1].rect.width);
    const prior_boxes = boxes;
    const prior_lines = lines[0..2].*;
    blocks[1].flex_overflow = .scrollable;
    // A scrollable cross axis doesn't zero the main-axis min-content size.
    blocks[1].flex_main_scrollable = false;
    _ = try layout(&blocks, opt, &boxes, &lines);
    try std.testing.expectEqual(@as(u32, 80), boxes[1].rect.width);
    blocks[1].flex_main_scrollable = true;
    // Scrollable computed overflow permits the item to shrink to 50px,
    // but this fixture would then need real horizontal clipping.
    try std.testing.expectError(error.UnsupportedTextWrapping, layout(&blocks, opt, &boxes, &lines));
    try std.testing.expectEqualDeep(prior_boxes, boxes);
    try std.testing.expectEqualDeep(prior_lines, lines[0..2].*);
}

test "continued column boxes publish each physical paint rect without creating actions or IDs" {
    const blocks = [_]Block{
        .{ .id = 1, .text = "", .content_width = 210, .content_height = 60, .columns = .{ .count = 2, .gap = 10, .fill = .auto } },
        .{ .id = 2, .text = "", .content_height = 20, .flow_parent = 0 },
        .{ .id = 3, .text = "", .content_height = 75, .flow_parent = 0, .plain_column_slice = true },
        .{ .id = 4, .text = "", .content_height = 10, .flow_parent = 0 },
    };
    const options: Options = .{ .width = 250, .height = 120, .outer = 0, .padding = 0, .gap = 0, .margin_collapse = .{} };
    var boxes: [blocks.len]Box = undefined;
    var lines: [0]Line = .{};
    const result = try layout(&blocks, options, &boxes, &lines);
    try std.testing.expectEqual(@as(usize, 4), result.boxes_written);
    try std.testing.expectEqual(@as(u32, 60), result.document_height);
    try std.testing.expectEqual(@as(u32, 3), boxes[2].id);
    try std.testing.expectEqualDeep(Rect{ .x = 0, .y = 20, .width = 100, .height = 40 }, boxes[2].rect);
    var fragments = boxes[2].continuations.?.iterator(boxes[2].rect, boxes[2].precise);
    try std.testing.expectEqualDeep(Rect{ .x = 110, .y = 0, .width = 100, .height = 35 }, fragments.next().?.rect);
    try std.testing.expect(fragments.next() == null);
    try std.testing.expectEqualDeep(Rect{ .x = 110, .y = 35, .width = 100, .height = 10 }, boxes[3].rect);
    try std.testing.expectEqual(@as(?u32, null), hitAction(&boxes, 105, 20));
    try std.testing.expectEqual(@as(?u32, null), hitAction(&boxes, 115, 20));

    const old_boxes = boxes;
    var refused = blocks;
    refused[2].plain_column_slice = false;
    try std.testing.expectError(error.UnsupportedColumnGeometry, layout(&refused, options, &boxes, &lines));
    try std.testing.expectEqualDeep(old_boxes, boxes);
}

test "mixed inline Unicode cluster uses its own font, contributes line ascent and descender, and reflows next line" {
    const unit = subpixels_per_px;
    const base: TextMetrics = .{
        .face = .{ .face_id = 1, .ascent_64 = 8 * unit, .descent_64 = 2 * unit, .normal_line_height = 10, .advances_64 = @splat(5 * unit) },
        .font_px = 10,
        .line_height = 10,
    };
    var large: TextMetrics = .{
        .face = .{ .face_id = 1, .ascent_64 = 18 * unit, .descent_64 = 8 * unit, .normal_line_height = 26, .advances_64 = @splat(10 * unit) },
        .font_px = 20,
        .line_height = 28,
    };
    large.face.unicode[0] = .{ .byte_start = 1, .byte_len = 2, .advance_64 = 9 * unit, .glyph_id = 123 };
    large.face.unicode_count = 1;
    const blocks = [_]Block{
        .{ .id = 1, .text = "AéB\nC", .font = &base, .inline_metric_runs = &.{.{ .start = 0, .end = 3, .metrics = &large }}, .forced_break = true },
        .{ .id = 2, .text = "E", .font = &base },
    };
    const o: Options = .{ .width = 120, .height = 200, .outer = 0, .padding = 0, .gap = 0 };
    var boxes: [2]Box = undefined;
    var lines: [3]Line = undefined;
    const r = try layout(&blocks, o, &boxes, &lines);
    try std.testing.expectEqual(@as(usize, 3), r.lines_written);
    try std.testing.expectEqual(Cluster{ .byte_len = 2, .advance_64 = 9 * unit }, blocks[0].clusterAt(1).?);
    try std.testing.expectEqual(@as(u32, 24 * unit), lines[0].font.?.advance_64);
    try std.testing.expectEqual(@as(u32, 28 * unit), lines[0].font.?.line_height_64);
    try std.testing.expectEqual(@as(i64, 19 * unit), lines[0].font.?.baseline_64);
    try std.testing.expectEqual(@as(u32, 28 * unit), lines[1].font.?.top_64);
    try std.testing.expectEqual(@as(i64, 36 * unit), lines[1].font.?.baseline_64);
    try std.testing.expectEqual(@as(u32, 38), boxes[1].rect.y);
    const prior = boxes[1].rect;
    var invalid = blocks;
    invalid[0].inline_metric_runs = &.{.{ .start = 2, .end = 3, .metrics = &large }};
    try std.testing.expectError(error.InvalidMetrics, layout(&invalid, o, &boxes, &lines));
    try std.testing.expectEqual(prior, boxes[1].rect);
}

test "flow root avoids the float margin edge without charging the authored margin twice" {
    const blocks = [_]Block{
        .{ .id = 1, .text = "", .content_width = 100, .content_height = 60 },
        .{ .id = 2, .text = "", .flow_parent = 0, .floating = .left, .content_width = 50, .content_height = 30 },
        .{ .id = 3, .text = "", .flow_parent = 0, .flow_root = true, .content_width = 20, .content_height = 20, .margin = .{ .left = 10, .right = 40 } },
    };
    const options: Options = .{ .width = 150, .height = 100, .outer = 0, .padding = 0, .gap = 0, .margin_collapse = .{} };
    var boxes: [blocks.len]Box = undefined;
    var lines: [0]Line = .{};
    _ = try layout(&blocks, options, &boxes, &lines);
    try std.testing.expectEqualDeep(Rect{ .x = 0, .y = 0, .width = 50, .height = 30 }, boxes[1].rect);
    try std.testing.expectEqualDeep(Rect{ .x = 50, .y = 0, .width = 20, .height = 20 }, boxes[2].rect);
    const published = boxes;
    var unsupported = blocks;
    unsupported[2].flow_root = false;
    try std.testing.expectError(error.UnsupportedFloatScope, layout(&unsupported, options, &boxes, &lines));
    try std.testing.expectEqualDeep(published, boxes);
}

test "a flow root contains its own float; an ordinary block cannot hide an escaping float" {
    const blocks = [_]Block{
        .{ .id = 1, .text = "", .content_width = 100, .flow_root = true },
        .{ .id = 2, .text = "", .flow_parent = 0, .floating = .left, .content_width = 50, .content_height = 30 },
        .{ .id = 3, .text = "", .content_width = 20, .content_height = 20 },
    };
    const options: Options = .{ .width = 150, .height = 100, .outer = 0, .padding = 0, .gap = 0, .margin_collapse = .{} };
    var boxes: [blocks.len]Box = undefined;
    var lines: [0]Line = .{};
    _ = try layout(&blocks, options, &boxes, &lines);
    try std.testing.expectEqualDeep(Rect{ .x = 0, .y = 0, .width = 100, .height = 30 }, boxes[0].rect);
    try std.testing.expectEqualDeep(Rect{ .x = 0, .y = 30, .width = 20, .height = 20 }, boxes[2].rect);
    const published = boxes;
    var unsupported = blocks;
    unsupported[0].flow_root = false;
    try std.testing.expectError(error.UnsupportedFloatScope, layout(&unsupported, options, &boxes, &lines));
    try std.testing.expectEqualDeep(published, boxes);
}

test "cleared empty carrier resolves same-context descendants after the outer float and margin are known" {
    const options: Options = .{ .width = 220, .height = 170, .outer = 0, .padding = 0, .gap = 0, .margin_collapse = .{} };
    var lines: [0]Line = .{};
    const trials = [_]struct {
        margin: i32,
        side: floats.Clear,
        wrapper_y: u32,
        wrapper_height: u32,
        clearer_y: u32,
        floated_x: u32,
        tail_y: u32,
    }{
        .{ .margin = 20, .side = .left, .wrapper_y = 21, .wrapper_height = 29, .clearer_y = 50, .floated_x = 0, .tail_y = 100 },
        .{ .margin = 70, .side = .left, .wrapper_y = 71, .wrapper_height = 0, .clearer_y = 71, .floated_x = 0, .tail_y = 121 },
        .{ .margin = 20, .side = .right, .wrapper_y = 21, .wrapper_height = 0, .clearer_y = 21, .floated_x = 100, .tail_y = 71 },
    };
    for (trials) |trial| {
        var blocks = [_]Block{
            .{ .id = 1, .text = "", .floating = .left, .content_width = 100, .content_height = 50 },
            .{ .id = 2, .text = "", .content_height = 1, .neutral_float_flow = true },
            .{ .id = 3, .text = "", .neutral_float_flow = true, .margin = .{ .top = trial.margin } },
            .{ .id = 4, .text = "", .neutral_float_flow = true, .flow_parent = 2 },
            .{ .id = 5, .text = "", .neutral_float_flow = true, .flow_parent = 3, .clear_float = trial.side },
            .{ .id = 6, .text = "", .flow_parent = 4, .floating = .left, .content_width = 100, .content_height = 50 },
            .{ .id = 7, .text = "", .clear_float = .both, .content_height = 5 },
        };
        var boxes: [blocks.len]Box = undefined;
        _ = try layout(&blocks, options, &boxes, &lines);
        const wrapper: Rect = .{ .x = 0, .y = trial.wrapper_y, .width = 220, .height = trial.wrapper_height };
        try std.testing.expectEqualDeep(wrapper, boxes[2].rect);
        try std.testing.expectEqualDeep(wrapper, boxes[3].rect);
        try std.testing.expectEqualDeep(Rect{ .x = 0, .y = trial.clearer_y, .width = 220, .height = 0 }, boxes[4].rect);
        try std.testing.expectEqualDeep(Rect{ .x = trial.floated_x, .y = trial.clearer_y, .width = 100, .height = 50 }, boxes[5].rect);
        try std.testing.expectEqualDeep(Rect{ .x = 0, .y = trial.tail_y, .width = 220, .height = 5 }, boxes[6].rect);
        try std.testing.expectEqual(@as(u32, 6), boxes[5].id);
        const snapshot = boxes;
        blocks[1].neutral_float_flow = false;
        try std.testing.expectError(error.UnsupportedFloatScope, layout(&blocks, options, &boxes, &lines));
        try std.testing.expectEqualDeep(snapshot, boxes);
    }
}

test "normal cleared parent uses the actual float floor and preserves its child's placed box" {
    const cases = [_]struct { parent_margin: i32, child_margin: i32, padded: bool, y: u32 }{
        .{ .parent_margin = 100, .child_margin = -1000, .padded = false, .y = 50 },
        .{ .parent_margin = 25, .child_margin = 150, .padded = false, .y = 50 },
        .{ .parent_margin = 25, .child_margin = 150, .padded = true, .y = 151 },
        .{ .parent_margin = 12, .child_margin = 18, .padded = true, .y = 51 },
    };
    for (cases) |case| {
        const blocks = [_]Block{
            .{ .id = 1, .text = "", .content_width = 220, .content_height = 250, .padding = .{ .top = if (case.padded) 1 else 0 } },
            .{ .id = 2, .text = "", .flow_parent = 0, .floating = .left, .content_width = 100, .content_height = 50 },
            .{ .id = 3, .text = "", .flow_parent = 0, .clear_float = .left, .margin = .{ .top = case.parent_margin }, .allow_nested_leading_margin = true },
            .{ .id = 4, .text = "", .flow_parent = 2, .content_height = 30, .margin = .{ .top = case.child_margin }, .allow_nested_leading_margin = true },
            .{ .id = 5, .text = "", .flow_parent = 0, .content_height = 10 },
        };
        var boxes: [5]Box = undefined;
        var lines: [2]Line = undefined;
        _ = try layout(&blocks, .{ .width = 280, .height = 300, .outer = 0, .padding = 0, .gap = 0, .margin_collapse = .{} }, &boxes, &lines);
        try std.testing.expectEqual(case.y, boxes[2].rect.y);
        try std.testing.expectEqual(case.y, boxes[3].rect.y);
        try std.testing.expectEqual(case.y + 30, boxes[4].rect.y);
    }
}

test "stretch targets the margin box independent of the authored sizing basis" {
    try std.testing.expectEqual(@as(u32, 75), try stretchValue(100, 5, 8, 12, .content_box));
    try std.testing.expectEqual(@as(u32, 87), try stretchValue(100, 5, 8, 12, .border_box));
    try std.testing.expectEqual(@as(u32, 0), try stretchValue(10, 5, 8, 12, .content_box));
    try std.testing.expectEqual(@as(u32, 12), try stretchValue(10, 5, 8, 12, .border_box));
}

test "independent inline witness requires actual same-generation parent and rejects unknown widths atomically" {
    const opt: Options = .{ .width = 180, .height = 100, .outer = 0, .padding = 0, .gap = 0, .margin_collapse = .{} };
    const root = Block{ .id = 10, .text = "", .content_width = 130, .box_sizing = .border_box, .padding = .{ .left = 12, .right = 12 }, .border_width = 3 };
    const nested = Block{ .id = 11, .text = "", .content_width = 25, .flow_parent = 0, .padding = .{} };
    const root_scope: IndependentInlineScope = .{ .generation = 17, .flow_index = 0, .containing = .{ .initial_containing_block_px = opt.width }, .ordinary_unfragmented_no_scrollbar = true };
    const early = (try measureIndependentInline(root, root_scope)).?;
    try std.testing.expectEqual(@as(u32, 100 * 64), early.content_px64);
    try std.testing.expectEqual(@as(u32, 130 * 64), early.border_box_px64);
    try std.testing.expect((try measureIndependentInline(nested, root_scope)) == null);
    var nested_scope = root_scope;
    nested_scope.flow_index = 1;
    nested_scope.containing = .{ .solved_parent = early };
    const child_early = (try measureIndependentInline(nested, nested_scope)).?;
    try std.testing.expectEqual(@as(u32, 25 * 64), child_early.content_px64);
    nested_scope.containing.solved_parent.flow_index = 3;
    try std.testing.expect((try measureIndependentInline(nested, nested_scope)) == null);
    nested_scope.containing = .{ .solved_parent = early };
    nested_scope.generation += 1;
    try std.testing.expect((try measureIndependentInline(nested, nested_scope)) == null);
    var auto = root;
    auto.content_width = null;
    try std.testing.expect((try measureIndependentInline(auto, root_scope)) == null);
    auto.relative_width = 50;
    try std.testing.expect((try measureIndependentInline(auto, root_scope)) == null);

    var boxes: [2]Box = undefined;
    var final: [2]InlineMeasurement = undefined;
    _ = try layoutWithInlineMeasurements(&.{ root, nested }, opt, &boxes, &.{}, 17, &final);
    try std.testing.expect(early.confirms(final[0]));
    try std.testing.expect(child_early.confirms(final[1]));
    const before = final;
    var impossible = nested;
    impossible.content_width = 181;
    try std.testing.expectError(error.InvalidMetrics, layoutWithInlineMeasurements(&.{ root, impossible }, opt, &boxes, &.{}, 17, &final));
    try std.testing.expectEqualDeep(before, final);
}

test "fractional inline sizes preserve content geometry and snap shared action edges" {
    const width: FractionalWidth = .{ .significand = 1666666667, .scale = 8, .unit = .percent };
    const opts: Options = .{ .width = 1280, .height = 160, .outer = 0, .padding = 0, .gap = 0, .margin_collapse = .{} };
    const items = [_]Block{
        .{ .id = 1, .text = "", .flex_row = .{} },
        .{ .id = 2, .text = "", .kind = .link, .flex_item = true, .flex_sizing = .{ .shrink = 0 }, .fractional_width = width, .content_height = 20 },
        .{ .id = 3, .text = "", .kind = .link, .flex_item = true, .flex_sizing = .{ .shrink = 0 }, .fractional_width = width, .content_height = 20 },
        .{ .id = 4, .text = "", .kind = .link, .flex_item = true, .flex_sizing = .{ .shrink = 0 }, .fractional_width = width, .content_height = 20 },
    };
    var boxes: [items.len]Box = undefined;
    var witnesses: [items.len]InlineMeasurement = undefined;
    var lines: [0]Line = .{};
    _ = try layoutWithInlineMeasurements(&items, opts, &boxes, &lines, 17, &witnesses);
    const expected_x = [_]u32{ 0, 213, 427 };
    const expected_width = [_]u32{ 213, 214, 213 };
    for (boxes[1..], witnesses[1..], expected_x, expected_width, 0..) |box, witness, x, w, i| {
        try std.testing.expectEqual(@as(u32, 13653), witness.content_px64);
        try std.testing.expectEqual(@as(u32, 13653), witness.border_box_px64);
        try std.testing.expectEqual(@as(u32, @intCast(i)) * 13653, box.horizontal.?.x_px64);
        try std.testing.expectEqual(x, box.rect.x);
        try std.testing.expectEqual(w, box.rect.width);
        try std.testing.expectEqual(box.id, hitAction(&boxes, x, 10));
        try std.testing.expectEqual(box.id, hitAction(&boxes, x + w - 1, 10));
    }
    try std.testing.expectEqual(@as(?u32, null), hitAction(&boxes, 640, 10));
}

test "fractional flex basis and content-box witness do not round the query threshold" {
    const opts: Options = .{ .width = 400, .height = 160, .outer = 0, .padding = 0, .gap = 0, .margin_collapse = .{} };
    for ([_]bool{ false, true }) |padded| {
        for ([_]bool{ false, true, false }) |wide| {
            const width_px64: u64 = (if (padded) @as(u64, 18700) else @as(u64, 16700)) + if (wide) @as(u64, 25) else 0;
            var items = [_]Block{
                .{ .id = 1, .text = "", .flex_row = .{}, .fractional_width = .{ .significand = width_px64, .scale = 2, .unit = .px } },
                .{ .id = 2, .text = "", .kind = .link, .flex_item = true, .flex_sizing = .{ .shrink = 0 }, .relative_width = 60, .content_height = 20, .box_sizing = .border_box },
                .{ .id = 3, .text = "", .kind = .link, .flex_item = true, .flex_sizing = .{ .shrink = 0 }, .content_width = 30, .content_height = 20 },
            };
            if (padded) {
                items[1].padding = .{ .left = 4, .right = 4 };
                items[1].border_edges = .{ .left = 2, .right = 2 };
            }
            var boxes: [items.len]Box = undefined;
            var witnesses: [items.len]InlineMeasurement = undefined;
            var lines: [0]Line = .{};
            _ = try layoutWithInlineMeasurements(&items, opts, &boxes, &lines, 18, &witnesses);
            const expected: u32 = if (wide) 6422 else 6412;
            try std.testing.expectEqual(expected, witnesses[1].content_px64);
            try std.testing.expectEqual(expected + @as(u32, if (padded) 768 else 0), witnesses[1].border_box_px64);
            try std.testing.expectEqual(wide, witnesses[1].content_px64 >= 6416);
            try std.testing.expectEqual(boxes[1].rect.x + boxes[1].rect.width, boxes[2].rect.x);
            try std.testing.expectEqual(@as(?u32, 3), hitAction(&boxes, boxes[2].rect.x, 10));
        }
    }
}

test "column flow places and measures implicit columns independently of ICB width" {
    const options: Options = .{ .width = 320, .height = 180, .outer = 0, .gap = 0, .padding = 0, .margin_collapse = .{} };
    const blocks = [_]Block{
        .{ .id = 1, .text = "", .content_width = 90, .content_height = 80, .grid_template = .{
            .columns = &.{},
            .rows = &.{ .{ .fixed = .{ .px_64 = 40 * 64 } }, .{ .fixed = .{ .px_64 = 40 * 64 } } },
            .auto_columns = &.{ .{ .fixed = .{ .px_64 = 20 * 64 } }, .{ .fixed = .{ .px_64 = 25 * 64 } } },
            .mode = .column_sparse,
        } },
        .{ .id = 2, .text = "", .grid_item = .{}, .flex_item = true },
        .{ .id = 3, .text = "", .grid_item = .{}, .flex_item = true },
        .{ .id = 4, .text = "", .grid_item = .{}, .flex_item = true },
    };
    var boxes: [blocks.len]Box = undefined;
    _ = try layout(&blocks, options, &boxes, &.{});
    try std.testing.expectEqual(Rect{ .x = 0, .y = 0, .width = 20, .height = 40 }, boxes[1].rect);
    try std.testing.expectEqual(Rect{ .x = 0, .y = 40, .width = 20, .height = 40 }, boxes[2].rect);
    try std.testing.expectEqual(Rect{ .x = 20, .y = 0, .width = 25, .height = 40 }, boxes[3].rect);
}

test "normal lines justify with a shared fractional remainder, final and forced lines use text-align-last" {
    const unit = subpixels_per_px;
    const face: FaceMetrics = .{
        .face_id = 1,
        .ascent_64 = 8 * unit,
        .descent_64 = 2 * unit,
        .normal_line_height = 10,
        .advances_64 = @splat(10 * unit),
    };
    var font: TextMetrics = .{ .face = face, .font_px = 10, .line_height = 10, .alignment = .justify, .alignment_last = .right };
    const block: Block = .{ .id = 1, .text = "AA AA AA AA AA\nAA AA", .font = &font, .forced_break = true };
    const options: Options = .{ .width = 91, .height = 90, .outer = 0, .padding = 0 };
    var box: [1]Box = undefined;
    var lines: [4]Line = undefined;
    const result = try layout(&.{block}, options, &box, &lines);
    try std.testing.expectEqual(@as(usize, 3), result.lines_written);
    try std.testing.expectEqualStrings("AA AA AA", block.text[lines[0].byte_start..lines[0].byte_end]);
    try std.testing.expectEqual(@as(u32, 91 * unit), lines[0].font.?.advance_64);
    try std.testing.expectEqual(@as(u32, 2), lines[0].font.?.justification_slots);
    try std.testing.expectEqual(@as(u32, 11 * unit / 2), lines[0].font.?.afterWordSpaces(1));
    for (lines[1..3]) |line| {
        try std.testing.expectEqual(@as(u32, 41 * unit), line.font.?.x_64);
        try std.testing.expectEqual(@as(u32, 0), line.font.?.justification_slots);
    }
    font.alignment_last = null;
    _ = try layout(&.{block}, options, &box, &lines);
    for (lines[1..3]) |line| try std.testing.expectEqual(@as(u32, 0), line.font.?.x_64);
}

test "sole transparent multicol child lays out real line continuations and preserves one final-line alignment" {
    const unit = subpixels_per_px;
    const font: TextMetrics = .{
        .face = .{
            .face_id = 1,
            .ascent_64 = 8 * unit,
            .descent_64 = 2 * unit,
            .normal_line_height = 10,
            .advances_64 = @splat(10 * unit),
            .tight_cell_ink = true,
        },
        .font_px = 10,
        .line_height = 10,
        .alignment_last = .right,
    };
    var blocks = [_]Block{
        .{ .id = 1, .text = "", .content_width = 110, .columns = .{ .count = 2, .gap = 10 } },
        .{ .id = 2, .text = "AA AA AA AA AA AA AA AA AA AA AA", .flow_parent = 0, .font = &font, .transparent_column_text = .{ .widows = 2, .orphans = 2 } },
    };
    const options: Options = .{ .width = 150, .height = 90, .outer = 0, .padding = 0, .gap = 0, .margin_collapse = .{} };
    var boxes: [2]Box = undefined;
    var lines: [6]Line = undefined;
    const result = try layout(&blocks, options, &boxes, &lines);
    try std.testing.expectEqual(@as(usize, 6), result.lines_written);
    try std.testing.expectEqual(@as(u32, 30), boxes[0].rect.height);
    try std.testing.expectEqual(@as(u32, 0), lines[2].rect.x);
    try std.testing.expectEqual(@as(u32, 60), lines[3].rect.x);
    try std.testing.expectEqual(@as(u32, 90), lines[5].rect.x);
    blocks[1].transparent_column_text.?.widows = 4;
    try std.testing.expectError(error.UnsupportedColumnGeometry, layout(&blocks, options, &boxes, &lines));
}

test "proved visible grid leaf overflow preserves the grid's flow block height" {
    const css = grid.Length{ .px_64 = 40 * subpixels_per_px };
    const tracks = [_]grid.Track{ .{ .fixed = css }, .{ .fixed = css } };
    const opts: Options = .{ .width = 160, .height = 200, .outer = 0, .padding = 0, .gap = 0, .margin_collapse = .{} };
    const blocks = [_]Block{
        .{ .id = 1, .text = "", .content_width = 0, .content_height = 0, .grid_template = .{
            .rows = &tracks,
            .columns = &tracks,
            .allow_visible_overflow = true,
        } },
        .{ .id = 2, .text = "", .grid_item = .{ .row_start = 1, .column_start = 1 }, .grid_overflow_leaf = true, .flex_item = true, .content_width = 100, .content_height = 100 },
        .{ .id = 3, .text = "", .content_width = 20, .content_height = 20 },
    };
    var boxes: [blocks.len]Box = undefined;
    const result = try layout(&blocks, opts, &boxes, &.{});
    try std.testing.expectEqual(Rect{ .x = 0, .y = 0, .width = 0, .height = 0 }, boxes[0].rect);
    try std.testing.expectEqual(Rect{ .x = 40, .y = 40, .width = 100, .height = 100 }, boxes[1].rect);
    try std.testing.expectEqual(@as(u32, 0), boxes[2].rect.y);
    try std.testing.expectEqual(@as(u32, 20), result.document_height);
    try std.testing.expectEqual(@as(?u32, 140 * subpixels_per_px), result.visible_child_overflow_end_64);
}

test "RTL containing block resolves physically specified normal-flow margin from the right" {
    var child: Block = .{ .id = 1, .text = "", .content_width = 100, .content_height = 10, .margin = .{ .left = 8, .right = 12 } };
    const opt: Options = .{ .width = 154, .height = 90, .outer = 0, .padding = 0, .gap = 0, .margin_collapse = .{} };
    var boxes: [1]Box = undefined;
    var lines: [0]Line = .{};
    _ = try layout(&.{child}, opt, &boxes, &lines);
    try std.testing.expectEqual(@as(u32, 8), boxes[0].rect.x);
    child.rtl_containing = true;
    _ = try layout(&.{child}, opt, &boxes, &lines);
    try std.testing.expectEqual(@as(u32, 42), boxes[0].rect.x);
    child.auto_margin.right = true;
    child.margin.right = 0;
    _ = try layout(&.{child}, opt, &boxes, &lines);
    try std.testing.expectEqual(@as(u32, 8), boxes[0].rect.x);
}

test "column spanners close balanced sets and adjacent margins collapse only between spanners" {
    const blocks = [_]Block{
        .{ .id = 1, .text = "", .content_width = 132, .columns = .{ .count = 2, .gap = 12 } },
        .{ .id = 2, .text = "", .flow_parent = 0, .content_height = 60, .plain_column_slice = true },
        .{ .id = 3, .text = "", .flow_parent = 0, .content_height = 18, .column_spanner = true, .margin = .{ .top = 7, .bottom = 3 } },
        .{ .id = 4, .text = "", .flow_parent = 0, .content_height = 18, .column_spanner = true, .margin = .{ .top = 11, .bottom = 5 } },
        .{ .id = 5, .text = "", .flow_parent = 0, .content_height = 42, .plain_column_slice = true },
    };
    const opt: Options = .{ .width = 160, .height = 140, .outer = 0, .padding = 0, .gap = 0, .margin_collapse = .{} };
    var boxes: [blocks.len]Box = undefined;
    var lines: [0]Line = .{};
    _ = try layout(&blocks, opt, &boxes, &lines);
    try std.testing.expectEqual(@as(u32, 110), boxes[0].rect.height);
    try std.testing.expectEqual(@as(u32, 37), boxes[2].rect.y);
    try std.testing.expectEqual(@as(u32, 132), boxes[2].rect.width);
    try std.testing.expectEqual(@as(u32, 66), boxes[3].rect.y);
    try std.testing.expectEqual(@as(u32, 89), boxes[4].rect.y);
    try std.testing.expectEqual(@as(u8, 2), boxes[0].column_bands.?.len);
    try std.testing.expectEqual(@as(u32, 89 * subpixels_per_px), boxes[0].column_bands.?.items[1].set_offset_64);
    try std.testing.expectEqual(@as(u32, 21 * subpixels_per_px), boxes[0].column_bands.?.items[1].height_64);
}

test "a fixed multicol balances the prefix and gives the trailing sequential set its residual height" {
    var blocks = [_]Block{
        .{ .id = 1, .text = "", .content_width = 132, .content_height = 80, .columns = .{ .count = 2, .gap = 12, .fill = .auto } },
        .{ .id = 2, .text = "", .flow_parent = 0, .content_height = 60, .plain_column_slice = true },
        .{ .id = 3, .text = "", .flow_parent = 0, .content_height = 18, .column_spanner = true },
        .{ .id = 4, .text = "", .flow_parent = 0, .content_height = 42, .plain_column_slice = true },
    };
    const opt: Options = .{ .width = 160, .height = 140, .outer = 0, .padding = 0, .gap = 0, .margin_collapse = .{} };
    var boxes: [blocks.len]Box = undefined;
    var lines: [0]Line = .{};
    _ = try layout(&blocks, opt, &boxes, &lines);
    try std.testing.expectEqual(@as(u32, 80), boxes[0].rect.height);
    try std.testing.expectEqual(@as(u32, 30), boxes[2].rect.y);
    try std.testing.expectEqual(@as(u32, 48), boxes[3].rect.y);
    try std.testing.expectEqual(@as(u32, 32), boxes[3].rect.height);
    var second = boxes[3].continuations.?.iterator(boxes[3].rect, boxes[3].precise);
    const continuation = second.next().?;
    try std.testing.expectEqual(Rect{ .x = 72, .y = 48, .width = 60, .height = 10 }, continuation.rect);
    try std.testing.expectEqual(@as(u32, 32 * subpixels_per_px), boxes[0].column_bands.?.items[1].height_64);
    blocks[0].content_height = 30;
    try std.testing.expectError(error.UnsupportedMulticolScope, layout(&blocks, opt, &boxes, &lines));
}

test "ordinary ratio uses definite block bounds before independent inline bounds" {
    const opt: Options = .{ .width = 240, .height = 250, .outer = 0, .padding = 0, .gap = 0, .margin_collapse = .{} };
    const b = Block{
        .id = 1,
        .text = "",
        .content_height = 35,
        .min_height = .{ .px = 50 },
        .max_width = .{ .px = 80 },
        .aspect_ratio = .{ .wide = 2, .tall = 1 },
        .box_sizing = .border_box,
        .padding = .{ .top = 5, .bottom = 5, .left = 3, .right = 3 },
    };
    var boxes: [1]Box = undefined;
    _ = try layout(&.{b}, opt, &boxes, &.{});
    try std.testing.expectEqual(@as(u32, 80), boxes[0].rect.width);
    try std.testing.expectEqual(@as(u32, 50), boxes[0].rect.height);
}

test "ratio automatic inline minimum uses direct child outer contribution without resizing it" {
    const opt: Options = .{ .width = 240, .height = 250, .outer = 0, .padding = 0, .gap = 0, .margin_collapse = .{} };
    const owner = Block{ .id = 1, .text = "", .content_height = 70, .aspect_ratio = .{ .wide = 1, .tall = 2 } };
    var child = Block{ .id = 2, .text = "", .content_width = 70, .flow_parent = 0, .margin = .{ .left = 5, .right = 7 } };
    var boxes: [2]Box = undefined;
    _ = try layout(&.{ owner, child }, opt, &boxes, &.{});
    try std.testing.expectEqual(@as(u32, 82), boxes[0].rect.width);
    try std.testing.expectEqual(@as(u32, 70), boxes[1].rect.width);
    child.content_width = null;
    child.relative_width = 100;
    const before = boxes;
    try std.testing.expectError(error.UnsupportedAspectRatio, layout(&.{ owner, child }, opt, &boxes, &.{}));
    try std.testing.expectEqualDeep(before, boxes);
}

test "ordinary flex-item subtree height participates in row and original slots are transactional" {
    var blocks = [_]Block{
        .{ .id = 1, .text = "", .flex_row = .{} },
        .{ .id = 2, .text = "", .content_width = 80, .flex_item = true, .flex_sizing = .{ .shrink = 0 }, .padding = .{ .left = 3, .right = 7, .top = 5, .bottom = 4 } },
        .{ .id = 3, .text = "", .flow_parent = 1, .relative_width = 50, .content_height = 11, .margin = .{ .bottom = 3 } },
        .{ .id = 4, .text = "", .flow_parent = 1, .content_height = 7, .margin = .{ .top = 6 } },
        .{ .id = 5, .text = "", .flex_item = true, .content_width = 20, .content_height = 7 },
        .{ .id = 6, .text = "", .content_height = 9 },
    };
    const opt: Options = .{ .width = 160, .height = 120, .outer = 0, .padding = 0, .gap = 0, .margin_collapse = .{ .before = false, .after = false } };
    var boxes: [6]Box = undefined;
    var lines: [1]Line = undefined;
    _ = try layout(&blocks, opt, &boxes, &lines);
    for (boxes, blocks) |box, block| try std.testing.expectEqual(block.id, box.id);
    try std.testing.expectEqual(Rect{ .x = 3, .y = 5, .width = 40, .height = 11 }, boxes[2].rect);
    try std.testing.expectEqual(Rect{ .x = 3, .y = 22, .width = 80, .height = 7 }, boxes[3].rect);
    try std.testing.expectEqual(@as(u32, 33), boxes[0].rect.height);
    try std.testing.expectEqual(@as(u32, 33), boxes[5].rect.y);
    const saved = boxes;
    blocks[1].flex_sizing.?.shrink = 1;
    try std.testing.expectError(error.UnsupportedFlexDescendantFlow, layout(&blocks, opt, &boxes, &lines));
    try std.testing.expectEqualDeep(saved, boxes);
}

test "sole fractional text flex item keeps its used inline width at space-between" {
    const font = fixtureProportionalFont();
    const blocks = [_]Block{
        .{ .id = 1, .text = "", .content_height = 48, .flex_row = .{ .justify = .space_between, .alignment = .center } },
        .{ .id = 2, .text = "ABC", .font = &font, .flex_item = true, .flex_precise_text = true, .fractional_width = .{ .significand = 1666666667, .scale = 8, .unit = .percent }, .flex_sizing = .{ .shrink = 0 } },
    };
    const opt: Options = .{ .width = 1280, .height = 140, .outer = 0, .padding = 0, .gap = 0, .margin_collapse = .{ .before = false, .after = false } };
    var boxes: [2]Box = undefined;
    var lines: [4]Line = undefined;
    _ = try layout(&blocks, opt, &boxes, &lines);
    try std.testing.expectEqual(@as(u32, 13653), boxes[1].horizontal.?.width_px64);
    try std.testing.expectEqual(@as(u32, 0), boxes[1].horizontal.?.x_px64);
    try std.testing.expectEqual(@as(usize, 1), boxes[1].line_count);
}

test "measured compound toolbar child retains exact owned geometry" {
    var b: [6]Block = .{
        .{ .id = 1, .text = "", .flex_row = .{} },
        .{ .id = 2, .text = "", .flex_item = true, .admitted_flex_owner = 0, .content_width = 250, .flex_sizing = .{ .shrink = 0 } },
        .{ .id = 3, .text = "", .flow_parent = 1, .precise_ordinary_row = true, .flex_row = .{ .justify = .space_between, .alignment = .center } },
        .{ .id = 4, .text = "", .flex_item = true, .admitted_flex_owner = 2, .nested_max_row = true, .flex_row = .{ .column_gap = 8 } },
        .{ .id = 5, .text = "", .flex_item = true, .admitted_flex_owner = 3, .measured_compound_row = .{ .width_64 = 7405, .height_64 = 1984 } },
        .{ .id = 6, .text = "", .flex_item = true, .admitted_flex_owner = 3, .content_width = 17, .content_height = 31 },
    };
    const opt: Options = .{ .width = 300, .height = 140, .outer = 0, .padding = 0, .gap = 0, .margin_collapse = .{ .before = false, .after = false } };
    var boxes: [6]Box = undefined;
    var lines: [4]Line = undefined;
    _ = try layout(&b, opt, &boxes, &lines);
    try std.testing.expectEqual(@as(u32, 7405), boxes[4].horizontal.?.width_px64);
    try std.testing.expectEqual(@as(u32, 7405 + 512), boxes[5].horizontal.?.x_px64);
    try std.testing.expectEqual(@as(u32, 31), boxes[4].rect.height);
    const old = boxes;
    b[5].content_height = 39;
    try std.testing.expectError(error.UnsupportedFlexDescendantFlow, layout(&b, opt, &boxes, &lines));
    try std.testing.expectEqualDeep(old, boxes);
}

test "fractional border-box tracks keep one subpixel of actual positive auto margin" {
    const width = 1280;
    const scale = subpixels_per_px;
    const blocks: [4]Block = .{
        .{ .id = 1, .text = "", .padding = .{ .left = 12, .right = 12 } },
        .{ .id = 2, .text = "", .flow_parent = 0, .flex_row = .{ .wrap = true }, .margin = .{ .left = -12, .right = -12 } },
        .{ .id = 3, .text = "", .flex_item = true, .admitted_flex_owner = 1, .fractional_track_leaf = true, .fractional_width = .{ .significand = 1666666667, .scale = 8, .unit = .percent }, .content_height = 31, .box_sizing = .border_box, .max_width = .{ .percent = 100 }, .flex_sizing = .{ .shrink = 0 }, .padding = .{ .left = 6, .right = 6 } },
        .{ .id = 4, .text = "", .flex_item = true, .admitted_flex_owner = 1, .fractional_track_leaf = true, .fractional_width = .{ .significand = 8333333333, .scale = 8, .unit = .percent }, .content_height = 31, .box_sizing = .border_box, .max_width = .{ .percent = 100 }, .flex_sizing = .{ .shrink = 0 }, .padding = .{ .left = 6, .right = 6 }, .auto_margin = .{ .left = true } },
    };
    const opt: Options = .{ .width = width, .height = 90, .outer = 0, .gap = 0, .padding = 0, .margin_collapse = .{ .before = false, .after = false } };
    var boxes: [blocks.len]Box = undefined;
    var lines: [1]Line = undefined;
    _ = try layout(&blocks, opt, &boxes, &lines);
    try std.testing.expectEqual(@as(u32, 13653), boxes[2].horizontal.?.width_px64);
    try std.testing.expectEqual(@as(u32, 13654), boxes[3].horizontal.?.x_px64);
    try std.testing.expectEqual(@as(u32, 68266), boxes[3].horizontal.?.width_px64);
    try std.testing.expectEqual(@as(u32, width * scale), boxes[3].horizontal.?.x_px64 + boxes[3].horizontal.?.width_px64);
}

test "ordinary auto-width child uses fractional containing inline basis and inherits the host origin" {
    const width = 1280;
    const blocks: [6]Block = .{
        .{ .id = 1, .text = "", .padding = .{ .left = 12, .right = 12 } },
        .{ .id = 2, .text = "", .flow_parent = 0, .flex_row = .{ .wrap = true }, .margin = .{ .left = -12, .right = -12 } },
        .{ .id = 3, .text = "", .flex_item = true, .admitted_flex_owner = 1, .fractional_track_leaf = true, .fractional_width = .{ .significand = 1666666667, .scale = 8, .unit = .percent }, .content_height = 31, .box_sizing = .border_box, .max_width = .{ .percent = 100 }, .flex_sizing = .{ .shrink = 0 }, .padding = .{ .left = 6, .right = 6 } },
        .{ .id = 4, .text = "", .flex_item = true, .admitted_flex_owner = 1, .fractional_track_leaf = true, .fractional_track_body = true, .fractional_width = .{ .significand = 8333333333, .scale = 8, .unit = .percent }, .box_sizing = .border_box, .max_width = .{ .percent = 100 }, .flex_sizing = .{ .shrink = 0 }, .padding = .{ .left = 6, .right = 6 }, .auto_margin = .{ .left = true } },
        .{ .id = 5, .text = "", .flow_parent = 3, .content_height = 31 },
        .{ .id = 6, .text = "", .content_height = 8 },
    };
    const opt: Options = .{ .width = width, .height = 90, .outer = 0, .gap = 0, .padding = 0, .margin_collapse = .{ .before = false, .after = false } };
    var boxes: [blocks.len]Box = undefined;
    var lines: [1]Line = undefined;
    _ = try layout(&blocks, opt, &boxes, &lines);
    try std.testing.expectEqual(@as(u32, 14038), boxes[4].horizontal.?.x_px64);
    try std.testing.expectEqual(@as(u32, 67498), boxes[4].horizontal.?.width_px64);
    try std.testing.expectEqual(@as(u32, 31), boxes[5].rect.y);
}

test "fractional width reaches primary row far-edge placement before paint projection" {
    const width = 1280;
    const blocks: [7]Block = .{
        .{ .id = 1, .text = "", .padding = .{ .left = 12, .right = 12 } },
        .{ .id = 2, .text = "", .flow_parent = 0, .flex_row = .{ .wrap = true }, .margin = .{ .left = -12, .right = -12 } },
        .{ .id = 3, .text = "", .flex_item = true, .admitted_flex_owner = 1, .fractional_track_leaf = true, .fractional_width = .{ .significand = 1666666667, .scale = 8, .unit = .percent }, .content_height = 31, .box_sizing = .border_box, .max_width = .{ .percent = 100 }, .flex_sizing = .{ .shrink = 0 }, .padding = .{ .left = 6, .right = 6 } },
        .{ .id = 4, .text = "", .flex_item = true, .admitted_flex_owner = 1, .fractional_track_leaf = true, .fractional_track_body = true, .fractional_width = .{ .significand = 8333333333, .scale = 8, .unit = .percent }, .box_sizing = .border_box, .max_width = .{ .percent = 100 }, .flex_sizing = .{ .shrink = 0 }, .padding = .{ .left = 6, .right = 6 }, .auto_margin = .{ .left = true } },
        .{ .id = 5, .text = "", .flow_parent = 3, .precise_ordinary_row = true, .flex_row = .{ .justify = .space_between, .alignment = .center } },
        .{ .id = 6, .text = "", .flex_item = true, .admitted_flex_owner = 4, .content_height = 31, .content_width = 32 },
        .{ .id = 7, .text = "", .flex_item = true, .admitted_flex_owner = 4, .content_height = 15, .content_width = 9 },
    };
    const opt: Options = .{ .width = width, .height = 90, .outer = 0, .gap = 0, .padding = 0, .margin_collapse = .{ .before = false, .after = false } };
    var boxes: [blocks.len]Box = undefined;
    var lines: [1]Line = undefined;
    _ = try layout(&blocks, opt, &boxes, &lines);
    try std.testing.expectEqual(@as(u32, 14038), boxes[4].horizontal.?.x_px64);
    try std.testing.expectEqual(@as(u32, 67498), boxes[4].horizontal.?.width_px64);
    try std.testing.expectEqual(@as(u32, 80960), boxes[6].horizontal.?.x_px64);
    try std.testing.expectEqual(@as(u32, 8), boxes[6].rect.y);
}

test "fractional sidebar width travels through auto-width shell and auto overflow stretch" {
    const b: [8]Block = .{
        .{ .id = 1, .text = "", .padding = .{ .left = 12, .right = 12 } },
        .{ .id = 2, .text = "", .flow_parent = 0, .flex_row = .{ .wrap = true }, .margin = .{ .left = -12, .right = -12 } },
        .{ .id = 3, .text = "", .flex_item = true, .admitted_flex_owner = 1, .fractional_track_leaf = true, .fractional_width = .{ .significand = 1666666667, .scale = 8, .unit = .percent }, .content_height = 31, .box_sizing = .border_box, .max_width = .{ .percent = 100 }, .flex_sizing = .{ .shrink = 0 }, .padding = .{ .left = 6, .right = 6 } },
        .{ .id = 4, .text = "", .flex_item = true, .admitted_flex_owner = 1, .fractional_track_leaf = true, .fractional_track_body = true, .fractional_width = .{ .significand = 8333333333, .scale = 8, .unit = .percent }, .box_sizing = .border_box, .max_width = .{ .percent = 100 }, .flex_sizing = .{ .shrink = 0 }, .padding = .{ .left = 6, .right = 6 }, .auto_margin = .{ .left = true } },
        .{ .id = 5, .text = "", .flow_parent = 3, .padding = .{ .left = 2, .right = 2, .top = 1, .bottom = 1 } },
        .{ .id = 6, .text = "", .flow_parent = 4, .fit_auto_scroll = true, .flex_overflow = .scrollable, .padding = .{ .left = 4, .right = 4, .top = 3, .bottom = 3 }, .flex_row = .{ .direction = .column, .row_gap = 3 } },
        .{ .id = 7, .text = "", .flex_item = true, .admitted_flex_owner = 5, .content_height = 31 },
        .{ .id = 8, .text = "", .flex_item = true, .admitted_flex_owner = 5, .content_height = 13, .content_width = 21 },
    };
    const opt: Options = .{ .width = 1280, .height = 90, .outer = 0, .gap = 0, .padding = 0, .margin_collapse = .{ .before = false, .after = false } };
    var boxes: [b.len]Box = undefined;
    var lines: [1]Line = undefined;
    _ = try layout(&b, opt, &boxes, &lines);
    try std.testing.expectEqual(@as(u32, 14166), boxes[5].horizontal.?.x_px64);
    try std.testing.expectEqual(@as(u32, 67242), boxes[5].horizontal.?.width_px64);
    try std.testing.expectEqual(@as(u32, 14422), boxes[6].horizontal.?.x_px64);
    try std.testing.expectEqual(@as(u32, 66730), boxes[6].horizontal.?.width_px64);
}

test "two fractional sidebar flex contexts own their nested rows and preserve exact right edges" {
    const b: [12]Block = .{
        .{ .id = 1, .text = "", .padding = .{ .left = 12, .right = 12 } },
        .{ .id = 2, .text = "", .flow_parent = 0, .flex_row = .{ .wrap = true }, .margin = .{ .left = -12, .right = -12 } },
        .{ .id = 3, .text = "", .flex_item = true, .admitted_flex_owner = 1, .fractional_track_leaf = true, .fractional_width = .{ .significand = 1666666667, .scale = 8, .unit = .percent }, .content_height = 31, .box_sizing = .border_box, .max_width = .{ .percent = 100 }, .flex_sizing = .{ .shrink = 0 }, .padding = .{ .left = 6, .right = 6 } },
        .{ .id = 4, .text = "", .flex_item = true, .admitted_flex_owner = 1, .fractional_track_leaf = true, .fractional_track_body = true, .fractional_width = .{ .significand = 8333333333, .scale = 8, .unit = .percent }, .box_sizing = .border_box, .max_width = .{ .percent = 100 }, .flex_sizing = .{ .shrink = 0 }, .padding = .{ .left = 6, .right = 6 }, .auto_margin = .{ .left = true } },
        .{ .id = 5, .text = "", .flow_parent = 3, .padding = .{ .left = 2, .right = 2, .top = 1, .bottom = 1 } },
        .{ .id = 6, .text = "", .flow_parent = 4, .fit_auto_scroll = true, .flex_overflow = .scrollable, .padding = .{ .left = 4, .right = 4, .top = 3, .bottom = 3 }, .flex_row = .{ .direction = .column, .row_gap = 3 } },
        .{ .id = 7, .text = "", .flex_item = true, .admitted_flex_owner = 5, .padding = .{ .left = 2, .right = 2, .top = 1, .bottom = 1 }, .flex_row = .{ .justify = .space_between, .alignment = .center } },
        .{ .id = 8, .text = "", .flex_item = true, .admitted_flex_owner = 6, .content_height = 14, .content_width = 23 },
        .{ .id = 9, .text = "", .flex_item = true, .admitted_flex_owner = 6, .content_height = 16, .content_width = 10 },
        .{ .id = 10, .text = "", .flex_item = true, .admitted_flex_owner = 5, .flex_row = .{ .direction = .column, .wrap = true, .row_gap = 2 } },
        .{ .id = 11, .text = "", .flex_item = true, .admitted_flex_owner = 9, .content_height = 31 },
        .{ .id = 12, .text = "", .flex_item = true, .admitted_flex_owner = 9, .content_height = 13, .content_width = 21 },
    };
    const opt: Options = .{ .width = 1280, .height = 90, .outer = 0, .gap = 0, .padding = 0, .margin_collapse = .{ .before = false, .after = false } };
    var boxes: [b.len]Box = undefined;
    var lines: [1]Line = undefined;
    _ = try layout(&b, opt, &boxes, &lines);
    try std.testing.expectEqual(@as(u32, 66730), boxes[6].horizontal.?.width_px64);
    try std.testing.expectEqual(@as(u32, 14550), boxes[7].horizontal.?.x_px64);
    try std.testing.expectEqual(@as(u32, 80384), boxes[8].horizontal.?.x_px64);
    try std.testing.expectEqual(@as(u32, 66730), boxes[10].horizontal.?.width_px64);
    try std.testing.expectEqual(@as(u32, 25), boxes[10].rect.y);
}

test "an authored letter-hyphen-letter opportunity keeps the hyphen on its native line" {
    const font = fixtureProportionalFont();
    const block: Block = .{ .id = 1, .text = "AB-CD", .content_width = 16, .font = &font };
    const intrinsic = try intrinsicInlineSize(block);
    try std.testing.expectEqual(@as(u32, 15 * subpixels_per_px), intrinsic.min_64);
    try std.testing.expectEqual(@as(u32, 25 * subpixels_per_px), intrinsic.max_64);
    var boxes: [1]Box = undefined;
    var lines: [3]Line = undefined;
    _ = try layout(&.{block}, .{ .width = 40, .height = 55, .outer = 0, .padding = 0, .gap = 0 }, &boxes, &lines);
    try std.testing.expectEqual(@as(usize, 2), boxes[0].line_count);
    try std.testing.expectEqual(@as(usize, 3), lines[0].byte_end);
    try std.testing.expectEqual(@as(usize, 3), lines[1].byte_start);
    try std.testing.expectEqual(@as(usize, 5), lines[1].byte_end);
}

test "text box metrics transfer signed leading and retain fractional cap" {
    const face: FaceMetrics = .{
        .face_id = 1,
        .ascent_64 = 3867,
        .descent_64 = 1049,
        .cap_height_64 = 2826,
        .normal_line_height = 77,
        .advances_64 = @splat(64),
    };
    var trim: TextBoxTrim = .{ .start = true, .end = true, .cap_start = true, .alphabetic_end = false };
    try std.testing.expectEqual([2]i64{ 2826, 1024 }, trim.extents(face, 4096).?);
    trim.end = false;
    try std.testing.expectEqual([2]i64{ 2826, 640 }, trim.extents(face, 4096).?);
    trim.start = false;
    trim.end = true;
    try std.testing.expectEqual([2]i64{ 3456, 1024 }, trim.extents(face, 4096).?);
    trim.start = true;
    trim.alphabetic_end = true;
    try std.testing.expectEqual([2]i64{ 2826, 0 }, trim.extents(face, 4096).?);
    var absent = face;
    absent.cap_height_64 = null;
    try std.testing.expect(trim.extents(absent, 4096) == null);
}

test "initial size containment separates intrinsic contribution from author block fill, dimensions and borders" {
    const opt: Options = .{ .width = 400, .height = 450, .outer = 0, .padding = 0, .gap = 0, .margin_collapse = .{} };
    var boxes: [2]Box = undefined;
    var lines: [1]Line = undefined;
    var leaf: Block = .{ .id = 1, .text = "", .initial_size_containment = .{ .inline_px = 111, .block_px = 222 } };
    _ = try layout(&.{leaf}, opt, boxes[0..1], &lines);
    try std.testing.expectEqualDeep(Rect{ .x = 0, .y = 0, .width = 400, .height = 222 }, boxes[0].rect);
    for ([_]IntrinsicWidth{ .min_content, .max_content, .fit_content }) |mode| {
        leaf.intrinsic_width = mode;
        _ = try layout(&.{leaf}, opt, boxes[0..1], &lines);
        try std.testing.expectEqualDeep(Rect{ .x = 0, .y = 0, .width = 111, .height = 222 }, boxes[0].rect);
    }
    leaf.intrinsic_width = null;
    leaf.content_width = 55;
    leaf.content_height = 66;
    _ = try layout(&.{leaf}, opt, boxes[0..1], &lines);
    try std.testing.expectEqualDeep(Rect{ .x = 0, .y = 0, .width = 55, .height = 66 }, boxes[0].rect);
    leaf.id = 2;
    leaf.initial_size_containment = .{ .inline_px = 55, .block_px = 66 };
    leaf.content_width = null;
    leaf.content_height = null;
    leaf.flow_parent = 0;
    leaf.ordinary_fit_child = true;
    leaf.border_edges = .{ .top = 2, .right = 3, .bottom = 5, .left = 7 };
    const parent: Block = .{
        .id = 1, .text = "", .intrinsic_width = .max_content, .ordinary_max_content_parent = true,
        .border_width = 1,
    };
    _ = try layout(&.{ parent, leaf }, opt, &boxes, &lines);
    try std.testing.expectEqualDeep(Rect{ .x = 0, .y = 0, .width = 67, .height = 75 }, boxes[0].rect);
    try std.testing.expectEqualDeep(Rect{ .x = 1, .y = 1, .width = 65, .height = 73 }, boxes[1].rect);
}

test "fit-content measures real ordinary child min-max, then resolves percentage max in used layout" {
    const font = fixtureProportionalFont();
    var blocks = [_]Block{
        .{ .id = 1, .text = "", .intrinsic_width = .fit_content, .padding = Insets.uniform(3) },
        .{ .id = 2, .text = "WW WWW", .font = &font, .flow_parent = 0, .ordinary_fit_child = true },
        .{ .id = 3, .text = "", .content_height = 9 },
    };
    const measures = (try fitContentChildren(&blocks, 0)).?;
    try std.testing.expectEqual(InlineIntrinsic{ .min_64 = 27 * 64, .max_64 = 47 * 64 }, measures);
    try std.testing.expectEqual(@as(u32, 27), try measures.used(.fit_content, 20));
    var opt: Options = .{ .width = 42, .height = 120, .outer = 0, .padding = 0, .gap = 0, .margin_collapse = .{} };
    var boxes: [3]Box = undefined;
    var lines: [4]Line = undefined;
    try std.testing.expectEqual(@as(usize, 2), (try layout(&blocks, opt, &boxes, &lines)).lines_written);
    try std.testing.expectEqual(@as(u32, 42), boxes[0].rect.width);
    try std.testing.expectEqual(@as(u32, 36), boxes[1].rect.width);
    opt.width = 90;
    try std.testing.expectEqual(@as(usize, 1), (try layout(&blocks, opt, &boxes, &lines)).lines_written);
    try std.testing.expectEqual(@as(u32, 53), boxes[0].rect.width);
    try std.testing.expectEqual(@as(u32, 47), boxes[1].rect.width);

    blocks[1].text = "";
    blocks[1].font = null;
    blocks[1].content_width = 80;
    blocks[1].max_width = .{ .percent = 100 };
    blocks[0].max_width = .{ .px = 61 };
    _ = try layout(&blocks, opt, &boxes, &lines);
    try std.testing.expectEqual(@as(u32, 67), boxes[0].rect.width);
    try std.testing.expectEqual(@as(u32, 61), boxes[1].rect.width);
    blocks[1].ordinary_fit_child = false;
    try std.testing.expectError(error.UnsupportedIntrinsicInlineSize, layout(&blocks, opt, &boxes, &lines));
    try std.testing.expectEqual(@as(u32, 67), boxes[0].rect.width);
}

test "compact grid's fractional paint leaf preserves all used track coordinates" {
    const cols: [12]grid.Track = @splat(.{ .flex = .{ .minimum = .{ .px_64 = 0 }, .factor = 1_000_000 } });
    const rows: [1]grid.Track = .{.{ .fixed = .{ .px_64 = 12 * subpixels_per_px } }};
    var source: [14]Block = undefined;
    source[0] = .{ .id = 1, .text = "", .content_width = 281, .grid_template = .{ .columns = &cols, .rows = &rows, .column_gap = 4 } };
    for (0..12) |i| source[i + 1] = .{ .id = @intCast(i + 2), .text = "", .flex_item = true, .grid_item = .{}, .grid_fractional_paint_leaf = true };
    source[13] = .{ .id = 14, .text = "", .content_height = 5 };
    var boxes: [14]Box = undefined;
    var lines: [1]Line = undefined;
    const opt: Options = .{ .width = 360, .height = 96, .outer = 0, .padding = 0, .gap = 0, .margin_collapse = .{} };
    _ = try layout(&source, opt, &boxes, &lines);
    for (boxes[1..13], 0..) |box, i| {
        const horizontal = box.horizontal.?;
        try std.testing.expectEqual(@as(u32, @intCast(i * (19 * 64 + 48 + 4 * 64))), horizontal.x_px64);
        try std.testing.expectEqual(@as(u32, 19 * 64 + 48), horizontal.width_px64);
        try std.testing.expectEqual(@as(u32, 12), box.rect.height);
    }
    try std.testing.expectEqual(@as(u32, 12), boxes[13].rect.y);
    const saved = boxes;
    source[3].grid_fractional_paint_leaf = false;
    try std.testing.expectError(error.UnsupportedFractionalTrack, layout(&source, opt, &boxes, &lines));
    try std.testing.expectEqualDeep(saved, boxes);
}

test "measured min-content rows aggregate same-span planned increases and do not stretch" {
    const opt: Options = .{ .width = 240, .height = 120, .padding = 0, .outer = 0, .gap = 0, .margin_collapse = .{} };
    const source: [5]Block = .{
        .{ .id = 1, .text = "", .content_height = 10 },
        .{ .id = 2, .text = "", .content_height = 16 },
        .{ .id = 3, .text = "", .content_height = 18 },
        .{ .id = 4, .text = "", .content_height = 48 },
        .{ .id = 5, .text = "", .content_height = 80 },
    };
    const cells = [_]grid.Cell{ .{ .row = 0, .column = 0 }, .{ .row = 1, .column = 0 }, .{ .row = 2, .column = 0 }, .{ .row = 0, .column = 1 }, .{ .row = 1, .column = 2 } };
    const items = [_]grid.Item{ .{}, .{}, .{}, .{ .row_span = 2 }, .{ .row_span = 2 } };
    var rows: [3]grid.Track = .{ .min_content, .min_content, .auto };
    try solveMeasuredMinContentRows(&rows, null, 4 * 64, true, &cells, &items, &source, &.{}, opt);
    try std.testing.expectEqual(@as(u32, 19 * 64), rows[0].fixed.px_64);
    try std.testing.expectEqual(@as(u32, 37 * 64), rows[1].fixed.px_64);
    try std.testing.expectEqual(@as(u32, 39 * 64), rows[2].fixed.px_64);
    var swapped_cells = cells;
    var swapped_source = source;
    std.mem.swap(grid.Cell, &swapped_cells[3], &swapped_cells[4]);
    std.mem.swap(Block, &swapped_source[3], &swapped_source[4]);
    var reordered: [3]grid.Track = .{ .min_content, .min_content, .auto };
    try solveMeasuredMinContentRows(&reordered, null, 4 * 64, true, &swapped_cells, &items, &swapped_source, &.{}, opt);
    try std.testing.expectEqualDeep(rows, reordered);
    var only_min: [3]grid.Track = @splat(.min_content);
    try solveMeasuredMinContentRows(&only_min, 120 * 64, 4 * 64, true, cells[0..3], items[0..3], source[0..3], &.{}, opt);
    try std.testing.expectEqual(@as(u32, 18 * 64), only_min[2].fixed.px_64);
}

test "a proved inline replacement participates in flex line size and keeps its fractional owner region" {
    const opt: Options = .{ .width = 250, .height = 120, .outer = 0, .padding = 0, .gap = 0, .margin_collapse = .{} };
    var source: [4]Block = .{
        .{ .id = 1, .text = "", .flex_row = .{ .alignment = .start } },
        .{ .id = 2, .text = "", .flex_item = true, .admitted_flex_owner = 0, .replaced_line = .{ .width_64 = 6423, .height_64 = 29 * 64 }, .precise_inline_replaced = true },
        .{ .id = 3, .text = "", .flex_item = true, .admitted_flex_owner = 0, .content_width = 3, .content_height = 5 },
        .{ .id = 4, .text = "", .content_height = 5 },
    };
    var boxes: [4]Box = undefined;
    var lines: [1]Line = undefined;
    _ = try layout(&source, opt, &boxes, &lines);
    try std.testing.expectEqual(@as(u32, 6423), boxes[1].horizontal.?.width_px64);
    try std.testing.expectEqual(@as(u32, 6423), boxes[2].horizontal.?.x_px64);
    try std.testing.expectEqual(@as(u32, 29), boxes[3].rect.y);
    try std.testing.expect(boxes[1].containsVisible(99, 28));
    try std.testing.expect(!boxes[1].containsVisible(101, 28));
    const preserved = boxes;
    source[1].precise_inline_replaced = false;
    try std.testing.expectError(error.UnsupportedFractionalFlexGap, layout(&source, opt, &boxes, &lines));
    try std.testing.expectEqualDeep(preserved, boxes);
}

test "precise replaced width distributes three-item space-between remainders" {
    const opt: Options = .{ .width = 1280, .height = 120, .outer = 0, .padding = 0, .gap = 0, .margin_collapse = .{} };
    var source = [_]Block{
        .{ .id = 1, .text = "", .padding = .{ .left = 24, .right = 24 }, .flex_row = .{ .justify = .space_between, .alignment = .center } },
        .{ .id = 2, .text = "", .flex_item = true, .admitted_flex_owner = 0, .replaced_line = .{ .width_64 = 6423, .height_64 = 1856 }, .precise_inline_replaced = true },
        .{ .id = 3, .text = "", .flex_item = true, .admitted_flex_owner = 0, .content_width = 254, .content_height = 38 },
        .{ .id = 4, .text = "", .flex_item = true, .admitted_flex_owner = 0, .content_width = 100, .content_height = 24 },
    };
    var boxes: [4]Box = undefined;
    var lines: [1]Line = undefined;
    _ = try layout(&source, opt, &boxes, &lines);
    const first_x: u32 = 24 * 64;
    const next_x = first_x + 6423 + 24885;
    const last_x = next_x + 254 * 64 + 24884;
    try std.testing.expectEqual(first_x, if (boxes[1].horizontal) |h| h.x_px64 else boxes[1].rect.x * 64);
    try std.testing.expectEqual(next_x, if (boxes[2].horizontal) |h| h.x_px64 else boxes[2].rect.x * 64);
    try std.testing.expectEqual(last_x, if (boxes[3].horizontal) |h| h.x_px64 else boxes[3].rect.x * 64);
    const preserved = boxes;
    source[0].flex_row.?.wrap = true;
    try std.testing.expectError(error.UnsupportedFractionalFlexGap, layout(&source, opt, &boxes, &lines));
    try std.testing.expectEqualDeep(preserved, boxes);
}

test "programmatic terminal fractional block supplies actual unrounded document extent" {
    var boxes: [3]Box = undefined;
    var lines: [1]Line = undefined;
    var blocks = [_]Block{
        .{ .id = 1, .text = "", .content_height = 187 },
        .{ .id = 2, .text = "", .terminal_block_height_64 = 31 },
        .{ .id = 3, .text = "", .content_height = 1 },
    };
    const viewport: Options = .{ .width = 120, .height = 60, .outer = 0, .padding = 0, .gap = 0 };
    const before = try layout(blocks[0..2], viewport, &boxes, &lines);
    try std.testing.expectEqual(@as(?u32, 187 * 64 + 31), before.document_height_64);
    try std.testing.expectEqual(@as(u32, 127), (try root_scroll_axis.pinnedDpr1(before.document_height_64.?, 60)).max_scroll_y);
    blocks[1].terminal_block_height_64 = 32;
    const after = try layout(blocks[0..2], viewport, &boxes, &lines);
    try std.testing.expectEqual(@as(?u32, 187 * 64 + 32), after.document_height_64);
    try std.testing.expectEqual(@as(u32, 128), (try root_scroll_axis.pinnedDpr1(after.document_height_64.?, 60)).max_scroll_y);
    try std.testing.expectError(error.InvalidMetrics, layout(&blocks, viewport, &boxes, &lines));
}

test "ordinary flex in a proved local fixed flow preserves nested content insets" {
    var blocks = [_]Block{
        .{ .id = 1, .text = "", .flow_root = true },
        .{ .id = 2, .text = "", .flow_parent = 0, .padding = .{ .left = 11, .right = 7, .top = 3, .bottom = 4 } },
        .{ .id = 3, .text = "", .flow_parent = 1, .padding = .{ .left = 5, .right = 5, .top = 2, .bottom = 2 } },
        .{ .id = 4, .text = "", .flow_parent = 2, .fixed_nested_row = true, .content_height = 20, .padding = .{ .left = 9, .right = 9 }, .flex_row = .{ .justify = .space_between, .alignment = .center, .column_gap = 5 } },
        .{ .id = 5, .text = "", .flex_item = true, .admitted_flex_owner = 3, .content_width = 16, .content_height = 10 },
        .{ .id = 6, .text = "", .flex_item = true, .admitted_flex_owner = 3, .content_width = 9, .content_height = 12 },
    };
    const opt: Options = .{ .width = 128, .height = 64, .outer = 0, .padding = 0, .gap = 0, .margin_collapse = .{} };
    var boxes: [blocks.len]Box = undefined;
    var lines: [1]Line = undefined;
    _ = try layout(&blocks, opt, &boxes, &lines);
    try std.testing.expectEqualDeep(Rect{ .x = 0, .y = 0, .width = 128, .height = 31 }, boxes[0].rect);
    try std.testing.expectEqualDeep(Rect{ .x = 16, .y = 5, .width = 100, .height = 20 }, boxes[3].rect);
    try std.testing.expectEqualDeep(Rect{ .x = 25, .y = 10, .width = 16, .height = 10 }, boxes[4].rect);
    try std.testing.expectEqualDeep(Rect{ .x = 98, .y = 9, .width = 9, .height = 12 }, boxes[5].rect);
    const old = boxes;
    blocks[3].fixed_nested_row = false;
    try std.testing.expectError(error.UnsupportedNestedFlex, layout(&blocks, opt, &boxes, &lines));
    try std.testing.expectEqualDeep(old, boxes);
    blocks[3].fixed_nested_row = true;
    blocks[3].flex_row.?.wrap = true;
    try std.testing.expectError(error.UnsupportedNestedFlex, layout(&blocks, opt, &boxes, &lines));
    try std.testing.expectEqualDeep(old, boxes);
}

test "owned intrinsic wrapper row feeds real text and edges into the outer transaction" {
    const font = fixtureProportionalFont();
    var blocks = [_]Block{
        .{ .id = 1, .text = "", .flex_row = .{ .justify = .space_between, .alignment = .start } },
        .{ .id = 2, .text = "", .content_width = 10, .content_height = 8, .admitted_flex_owner = 0, .flex_item = true, .flex_sizing = .{ .shrink = 0 } },
        .{ .id = 3, .text = "", .admitted_flex_owner = 0, .flex_item = true, .owned_intrinsic_row = true },
        .{ .id = 4, .text = "", .flow_parent = 2, .padding = .{ .left = 2, .right = 4, .top = 2, .bottom = 4 } },
        .{ .id = 5, .text = "", .flow_parent = 3, .padding = .{ .left = 3, .right = 1, .top = 1, .bottom = 2 } },
        .{ .id = 6, .text = "", .flow_parent = 4, .flex_row = .{ .justify = .start, .alignment = .center, .column_gap = 3 } },
        .{ .id = 7, .text = "AB CD", .font = &font, .admitted_flex_owner = 5, .flex_item = true, .flex_precise_text = true, .padding = .{ .left = 2, .right = 3 } },
        .{ .id = 8, .text = "EF", .font = &font, .admitted_flex_owner = 5, .flex_item = true, .flex_precise_text = true },
        .{ .id = 9, .text = "", .content_width = 10, .content_height = 10, .admitted_flex_owner = 0, .flex_item = true, .flex_sizing = .{ .shrink = 0 } },
        .{ .id = 10, .text = "", .content_height = 6 },
    };
    var opt: Options = .{ .width = 100, .height = 70, .outer = 0, .padding = 0, .gap = 0, .margin_collapse = .{} };
    var boxes: [blocks.len]Box = undefined;
    var lines: [2]Line = undefined;
    _ = try layout(&blocks, opt, &boxes, &lines);
    for (boxes, blocks) |box, block| try std.testing.expectEqual(block.id, box.id);
    try std.testing.expectEqual(Rect{ .x = 25, .y = 0, .width = 50, .height = 25 }, boxes[2].rect);
    try std.testing.expectEqual(Rect{ .x = 25, .y = 0, .width = 50, .height = 25 }, boxes[3].rect);
    try std.testing.expectEqual(Rect{ .x = 27, .y = 2, .width = 44, .height = 19 }, boxes[4].rect);
    try std.testing.expectEqual(Rect{ .x = 30, .y = 3, .width = 40, .height = 16 }, boxes[5].rect);
    try std.testing.expectEqual(Rect{ .x = 30, .y = 3, .width = 27, .height = 16 }, boxes[6].rect);
    try std.testing.expectEqual(Rect{ .x = 60, .y = 3, .width = 10, .height = 16 }, boxes[7].rect);
    try std.testing.expectEqual(@as(u32, 25), boxes[9].rect.y);
    try std.testing.expectEqual(@as(u32, 7), lines[0].node_id);
    try std.testing.expectEqual(@as(u32, 8), lines[1].node_id);
    opt.width = 101;
    _ = try layout(&blocks, opt, &boxes, &lines);
    try std.testing.expectEqual(@as(u32, 25 * 64 + 32), boxes[2].horizontal.?.x_px64);
    try std.testing.expectEqual(@as(u32, 30 * 64 + 32), boxes[5].horizontal.?.x_px64);
    try std.testing.expectEqual(@as(u32, 32 * 64 + 32), lines[0].font.?.x_64);
    const prev = boxes;
    const previous_lines = lines;
    opt.width = 65; // real shrink, not a fixed-size permit
    try std.testing.expectError(error.UnsupportedFlexDescendantFlow, layout(&blocks, opt, &boxes, &lines));
    try std.testing.expectEqualDeep(prev, boxes);
    try std.testing.expectEqualDeep(previous_lines, lines);
    opt.width = 100;
    blocks[4].flow_parent = 2; // genuine second wrapper sibling
    try std.testing.expectError(error.UnsupportedFlexDescendantFlow, layout(&blocks, opt, &boxes, &lines));
    try std.testing.expectEqualDeep(prev, boxes);
}

test "owned intrinsic relative title restores source boxes and anonymous line ownership" {
    const font = fixtureProportionalFont();
    var blocks = [_]Block{
        .{ .id = 1, .text = "", .flex_row = .{ .justify = .space_between, .alignment = .start } },
        .{ .id = 2, .text = "", .content_width = 10, .content_height = 8, .admitted_flex_owner = 0, .flex_item = true, .flex_sizing = .{ .shrink = 0 } },
        .{ .id = 3, .text = "", .admitted_flex_owner = 0, .flex_item = true, .owned_intrinsic_row = true },
        .{ .id = 4, .text = "", .flow_parent = 2, .padding = .{ .left = 2, .right = 4, .top = 2, .bottom = 4 } },
        .{ .id = 5, .text = "", .flow_parent = 3, .padding = .{ .left = 3, .right = 1, .top = 1, .bottom = 2 } },
        .{ .id = 6, .text = "", .flow_parent = 4, .flex_row = .{ .justify = .start, .alignment = .center, .column_gap = 3 } },
        .{ .id = 7, .text = "", .admitted_flex_owner = 5, .flex_item = true, .padding = .{ .left = 2, .right = 3 } },
        .{ .id = 11, .text = "", .flow_parent = 6, .relative_width = 100, .owned_relative_title = true, .flex_row = .{ .alignment = .center } },
        .{ .id = 12, .text = "AB CD", .font = &font, .admitted_flex_owner = 7, .flex_item = true, .flex_precise_text = true },
        .{ .id = 8, .text = "EF", .font = &font, .admitted_flex_owner = 5, .flex_item = true, .flex_precise_text = true },
        .{ .id = 9, .text = "", .content_width = 10, .content_height = 10, .admitted_flex_owner = 0, .flex_item = true, .flex_sizing = .{ .shrink = 0 } },
        .{ .id = 10, .text = "", .content_height = 6 },
    };
    const opt: Options = .{ .width = 101, .height = 70, .outer = 0, .padding = 0, .gap = 0, .margin_collapse = .{} };
    var boxes: [blocks.len]Box = undefined;
    var lines: [2]Line = undefined;
    _ = try layout(&blocks, opt, &boxes, &lines);
    for (boxes, blocks) |box, block| try std.testing.expectEqual(block.id, box.id);
    try std.testing.expectEqual(@as(u32, 30 * 64 + 32), boxes[6].horizontal.?.x_px64);
    try std.testing.expectEqual(@as(u32, 27 * 64), boxes[6].horizontal.?.width_px64);
    try std.testing.expectEqual(@as(u32, 32 * 64 + 32), boxes[7].horizontal.?.x_px64);
    try std.testing.expectEqual(@as(u32, 22 * 64), boxes[7].horizontal.?.width_px64);
    try std.testing.expectEqual(boxes[7].horizontal, boxes[8].horizontal);
    try std.testing.expectEqual(@as(usize, 0), boxes[6].line_count);
    try std.testing.expectEqual(@as(usize, 0), boxes[7].line_count);
    try std.testing.expectEqual(@as(usize, 1), boxes[8].line_count);
    try std.testing.expectEqual(@as(u32, 12), lines[0].node_id);
    try std.testing.expectEqual(@as(u32, 32 * 64 + 32), lines[0].font.?.x_64);
    try std.testing.expectEqual(@as(u32, 25), boxes[11].rect.y);
    const before = boxes;
    const before_lines = lines;
    blocks[7].relative_width = 95; // real percentage width must not be treated as 100%
    try std.testing.expectError(error.UnsupportedFlexDescendantFlow, layout(&blocks, opt, &boxes, &lines));
    try std.testing.expectEqualDeep(before, boxes);
    try std.testing.expectEqualDeep(before_lines, lines);
    blocks[7].relative_width = 100;
    blocks[7].padding = .{ .left = 1 };
    try std.testing.expectError(error.UnsupportedFlexDescendantFlow, layout(&blocks, opt, &boxes, &lines));
    try std.testing.expectEqualDeep(before, boxes);
}

test "inline END resolves both single-cell nowrap contributions without manufacturing an action" {
    const font = fixtureProportionalFont();
    const col = [_]grid.Track{.auto};
    const place: grid.Item = .{ .authored = .{ .column_start = .{ .positive = 1 }, .row_start = .{ .positive = 1 } } };
    var blocks = [_]Block{
        .{ .id = 1, .text = "", .grid_template = .{ .columns = &col, .rows = &.{}, .justify_items_inline = .end, .stretch_columns = false } },
        .{ .id = 2, .text = "i", .font = &font, .white_space = .nowrap, .flex_item = true, .grid_item = place, .grid_end_text_paint = .ink, .grid_intrinsic_row_leaf = true },
        .{ .id = 3, .text = "Wi", .font = &font, .white_space = .nowrap, .flex_item = true, .grid_item = place, .grid_end_text_paint = .transparent, .grid_intrinsic_row_leaf = true },
    };
    const opt: Options = .{ .width = 80, .height = 48, .outer = 0, .padding = 0, .gap = 0, .margin_collapse = .{} };
    var boxes: [3]Box = undefined;
    var lines: [2]Line = undefined;
    const first = try layout(&blocks, opt, &boxes, &lines);
    try std.testing.expectEqual(@as(usize, 2), first.lines_written);
    try std.testing.expectEqual(@as(u32, 16), first.document_height);
    try std.testing.expectEqual(@as(u32, 9 * 64), boxes[1].horizontal.?.x_px64);
    try std.testing.expectEqual(@as(u32, 224), boxes[1].horizontal.?.width_px64);
    try std.testing.expectEqual(@as(u32, 800), boxes[2].horizontal.?.width_px64);
    try std.testing.expectEqual(@as(u32, 0), boxes[2].horizontal.?.x_px64);
    try std.testing.expectEqual(@as(u32, 2), lines[0].node_id);
    try std.testing.expectEqual(@as(u32, 3), lines[1].node_id);
    try std.testing.expect(!boxes[1].actionable and !boxes[2].actionable);
    blocks[1].text = "WW";
    blocks[2].text = "i";
    _ = try layout(&blocks, opt, &boxes, &lines);
    try std.testing.expectEqual(@as(u32, 928), boxes[2].horizontal.?.x_px64);
    blocks[2].grid_inline_self = .start;
    _ = try layout(&blocks, opt, &boxes, &lines);
    try std.testing.expectEqual(@as(u32, 0), boxes[2].horizontal.?.x_px64);
    const retained = boxes;
    const retained_lines = lines;
    blocks[2].grid_end_text_paint = .ink;
    try std.testing.expectError(error.UnsupportedGridScope, layout(&blocks, opt, &boxes, &lines));
    try std.testing.expectEqualDeep(retained, boxes);
    try std.testing.expectEqualDeep(retained_lines, lines);
    blocks[2].grid_end_text_paint = .transparent;
    blocks[2].kind = .link;
    try std.testing.expectError(error.UnsupportedGridScope, layout(&blocks, opt, &boxes, &lines));
    try std.testing.expectEqualDeep(retained, boxes);
    try std.testing.expectEqualDeep(retained_lines, lines);
}

test "definite justify-self end grid leaf anchors to its actual track end" {
    const tracks = [_]grid.Track{ .{ .fixed = .{ .px_64 = 60 * 64 } }, .{ .fixed = .{ .px_64 = 60 * 64 } } };
    var blocks = [_]Block{
        .{ .id = 1, .text = "", .grid_template = .{ .columns = &tracks, .rows = &.{}, .column_gap = 4 } },
        .{ .id = 2, .text = "", .flex_item = true, .grid_item = .{ .authored = .{ .column_start = .{ .positive = 1 } } }, .content_width = 30, .content_height = 12, .grid_inline_self = .end },
        .{ .id = 3, .text = "", .flex_item = true, .grid_item = .{ .authored = .{ .column_start = .{ .positive = 2 } } }, .content_height = 12 },
    };
    var boxes: [3]Box = undefined;
    const opt: Options = .{ .width = 124, .height = 92, .gap = 0, .outer = 0, .padding = 0, .margin_collapse = .{} };
    _ = try layout(&blocks, opt, &boxes, &.{});
    try std.testing.expectEqual(Rect{ .x = 30, .y = 0, .width = 30, .height = 12 }, boxes[1].rect);
    try std.testing.expectEqual(Rect{ .x = 64, .y = 0, .width = 60, .height = 12 }, boxes[2].rect);
    const before = boxes;
    blocks[1].content_width = null;
    try std.testing.expectError(error.UnsupportedGridScope, layout(&blocks, opt, &boxes, &.{}));
    try std.testing.expectEqualDeep(before, boxes);
}

test "owned grid flow lays out nested text at the solved fractional column span" {
    const base = fixtureProportionalFont();
    var font = base;
    font.line_height_64 = 16 * 64 + 32;
    const track = grid.Track{ .flex = .{ .minimum = .{ .px_64 = 0 }, .factor = grid.scale, .minimum_is_auto = true } };
    const columns = [4]grid.Track{ track, track, track, track };
    var blocks = [_]Block{
        .{ .id = 1, .text = "", .grid_template = .{ .columns = &columns, .rows = &.{} } },
        .{ .id = 2, .text = "", .flex_item = true, .grid_item = .{ .authored = .{
            .column_start = .{ .positive = 2 },
            .column_end = .{ .span = 2 },
        } }, .owned_grid_flow_root = true },
        .{ .id = 3, .text = "", .flow_parent = 1, .owned_grid_flow_leaf = true, .padding = .{ .left = 3, .right = 2 } },
        .{ .id = 4, .text = "AAAA AAAA AAAA", .font = &font, .flow_parent = 2, .owned_grid_flow_leaf = true },
        .{ .id = 5, .text = "", .content_height = 7 },
    };
    var opt: Options = .{ .width = 101, .height = 100, .gap = 0, .padding = 0, .outer = 0, .margin_collapse = .{} };
    var boxes: [blocks.len]Box = undefined;
    var lines: [4]Line = undefined;
    const tight = try layout(&blocks, opt, &boxes, &lines);
    for (blocks, boxes) |block, box| try std.testing.expectEqual(block.id, box.id);
    try std.testing.expectEqual(@as(usize, 2), tight.lines_written);
    try std.testing.expectEqual(@as(usize, 2), boxes[3].line_count);
    const span = boxes[1].horizontal.?;
    try std.testing.expect(span.width_px64 % 64 != 0 and span.x_px64 % 64 != 0);
    try std.testing.expectEqual(span.width_px64, boxes[2].horizontal.?.width_px64);
    try std.testing.expectEqual(span.width_px64 - 5 * 64, boxes[3].horizontal.?.width_px64);
    try std.testing.expectEqual(span.x_px64 + 3 * 64, boxes[3].horizontal.?.x_px64);
    try std.testing.expectEqual(@as(u32, 33), boxes[4].rect.y);
    try std.testing.expect(lines[0].font.?.x_64 >= boxes[3].horizontal.?.x_px64);
    // Counted backing enters the same mixed layout as the compatibility
    // route, with source order and the exact narrow line offsets retained.
    var counted_boxes = boxes;
    var counted_lines: [lines.len]Line = undefined;
    const a = std.testing.allocator;
    const counted = try layoutWithAllocatedScratch(a, &blocks, opt, &counted_boxes, &counted_lines);
    try std.testing.expectEqualDeep(tight, counted);
    try std.testing.expectEqualDeep(boxes, counted_boxes);
    try std.testing.expectEqualDeep(lines[0..tight.lines_written], counted_lines[0..counted.lines_written]);
    for (0..4) |fail_index| {
        var failing = std.testing.FailingAllocator.init(a, .{ .fail_index = fail_index });
        try std.testing.expectError(error.OutOfMemory, layoutWithAllocatedScratch(failing.allocator(), &blocks, opt, &counted_boxes, &counted_lines));
        try std.testing.expectEqualDeep(boxes, counted_boxes);
        try std.testing.expectEqualDeep(lines[0..tight.lines_written], counted_lines[0..counted.lines_written]);
        try std.testing.expectEqual(failing.allocated_bytes, failing.freed_bytes);
    }
    opt.width = 161;
    const wide = try layout(&blocks, opt, &boxes, &lines);
    try std.testing.expectEqual(@as(usize, 1), wide.lines_written);
    try std.testing.expectEqual(@as(u32, 1056), boxes[1].precise.?.height_64);
    try std.testing.expectEqual(@as(u32, 1056), boxes[4].precise.?.y_64);
    const stable = boxes;
    blocks[3].margin.right = -1;
    try std.testing.expectError(error.UnsupportedGridScope, layout(&blocks, opt, &boxes, &lines));
    try std.testing.expectEqualDeep(stable, boxes);
    try std.testing.expectError(error.UnsupportedGridScope, layoutWithAllocatedScratch(a, &blocks, opt, &boxes, &lines));
    try std.testing.expectEqualDeep(stable, boxes);
}

test "owned grid flow keeps a glyph that fits only the fractional inline edge" {
    const font = fixtureProportionalFont();
    const fixed = grid.Track{ .flex = .{ .minimum = .{ .px_64 = 0 }, .factor = grid.scale } };
    const tracks = [4]grid.Track{ fixed, fixed, fixed, fixed };
    const blocks = [_]Block{
        .{ .id = 1, .text = "", .grid_template = .{ .columns = &tracks, .rows = &.{} } },
        .{ .id = 2, .text = "", .flex_item = true, .grid_item = .{ .authored = .{ .column_start = .{ .positive = 2 } } }, .owned_grid_flow_root = true },
        .{ .id = 3, .text = "i", .font = &font, .flow_parent = 1, .owned_grid_flow_leaf = true },
    };
    var boxes: [3]Box = undefined;
    var lines: [1]Line = undefined;
    const opt: Options = .{ .width = 14, .height = 92, .gap = 0, .outer = 0, .padding = 0, .margin_collapse = .{} };
    _ = try layout(&blocks, opt, &boxes, &lines);
    try std.testing.expectEqual(@as(u32, 224), boxes[2].horizontal.?.width_px64);
    try std.testing.expectEqual(@as(u32, 224), lines[0].font.?.advance_64);
    try std.testing.expectEqual(@as(u32, 224), lines[0].font.?.x_64);
}

test "owned Grid flow uses its parent strut and a complete distinct inline font run" {
    var body = fixtureProportionalFont();
    body.line_height_64 = 20 * 64;
    body.calibrated_baseline_64 = 14 * 64;
    var anchor = body;
    anchor.font_px = 24;
    anchor.line_height_64 = 26 * 64 + 25;
    anchor.calibrated_baseline_64 = 20 * 64;
    anchor.face.advances_64['A' - ' '] = 9 * 64;
    const run = [_]InlineMetricRun{.{ .start = 0, .end = 2, .metrics = &anchor, .advances_64 = &.{ 9 * 64 - 16, 9 * 64 + 16 } }};
    const fr: grid.Track = .{ .flex = .{ .minimum = .{ .px_64 = 0 }, .factor = grid.scale } };
    var blocks = [_]Block{
        .{ .id = 1, .text = "", .grid_template = .{ .columns = &.{ fr, fr }, .rows = &.{} } },
        .{ .id = 2, .text = "", .flex_item = true, .grid_item = .{ .authored = .{ .column_start = .{ .positive = 2 } } }, .owned_grid_flow_root = true },
        .{ .id = 3, .text = "AA", .font = &body, .flow_parent = 1, .owned_grid_flow_leaf = true, .inline_metric_runs = &run },
        .{ .id = 4, .text = "", .content_height = 7 },
    };
    const opt: Options = .{ .width = 101, .height = 100, .gap = 0, .outer = 0, .padding = 0, .margin_collapse = .{} };
    var boxes: [blocks.len]Box = undefined;
    var lines: [1]Line = undefined;
    _ = try layout(&blocks, opt, &boxes, &lines);
    const l = lines[0].font.?;
    try std.testing.expectEqual(@as(u32, 18 * 64), l.advance_64);
    try std.testing.expectEqual(@as(i64, 20 * 64), l.baseline_64);
    try std.testing.expectEqual(@as(u32, 26 * 64 + 25), l.line_height_64);
    try std.testing.expectEqual(@as(u32, 26 * 64 + 25), boxes[3].precise.?.y_64);
    body.line_height_64 = 36 * 64;
    body.calibrated_baseline_64 = 24 * 64;
    _ = try layout(&blocks, opt, &boxes, &lines);
    try std.testing.expectEqual(@as(u32, 18 * 64), lines[0].font.?.advance_64);
    try std.testing.expectEqual(@as(i64, 24 * 64), lines[0].font.?.baseline_64);
    try std.testing.expectEqual(@as(u32, 36), boxes[3].rect.y);
    const stable = boxes;
    blocks[2].owned_grid_flow_leaf = false;
    try std.testing.expectError(error.UnsupportedGridScope, layout(&blocks, opt, &boxes, &lines));
    try std.testing.expectEqualDeep(stable, boxes);
}

test "Grid-owned replaced flex auto margin and stretch use the solved area" {
    const cols = [_]grid.Track{ .{ .fixed = .{ .px_64 = 12 * 64 } }, .{ .fixed = .{ .px_64 = 100 * 64 + 32 } } };
    const rows = [_]grid.Track{.{ .fixed = .{ .px_64 = 130 * 64 + 16 } }};
    var blocks = [_]Block{
        .{ .id = 1, .text = "", .grid_template = .{ .columns = &cols, .rows = &rows } },
        .{ .id = 2, .text = "", .flex_item = true, .grid_item = .{ .authored = .{ .column_start = .{ .positive = 2 } } }, .grid_replaced_flex = .{ .max_inline_64 = 80 * 64, .ratio_inline = 8, .ratio_block = 9 } },
    };
    const opt: Options = .{ .width = 150, .height = 200, .gap = 0, .padding = 0, .outer = 0, .margin_collapse = .{} };
    var boxes: [2]Box = undefined;
    _ = try layout(&blocks, opt, &boxes, &.{});
    try std.testing.expectEqual(HorizontalGeometry{ .x_px64 = 32 * 64 + 32, .width_px64 = 80 * 64, .content_px64 = 80 * 64 }, boxes[1].horizontal.?);
    try std.testing.expectEqual(@as(u32, 130 * 64 + 16), boxes[1].precise.?.height_64);
    const before = boxes;
    blocks[1].grid_block_self = .center;
    try std.testing.expectError(error.UnsupportedGridScope, layout(&blocks, opt, &boxes, &.{}));
    try std.testing.expectEqualDeep(before, boxes);
}

test "owned Grid card layout advances ordinary siblings with exact 2px collapsed overlap" {
    const row = [_]grid.Track{.{ .fixed = .{ .px_64 = 12 * 64 } }};
    const columns = [_]grid.Track{.{ .flex = .{ .minimum = .{ .px_64 = 0 }, .factor = grid.scale } }};
    var blocks = [_]Block{
        .{ .id = 1, .text = "", .padding = .{ .top = 1, .left = 24, .right = 24 } },
        .{ .id = 2, .text = "", .flow_parent = 0, .owned_grid_card_role = .list, .margin = .{ .top = 3 } },
        .{ .id = 3, .text = "", .flow_parent = 1, .owned_grid_card_role = .carrier, .border_edges = .{ .top = 2 } },
        .{ .id = 4, .text = "", .flow_parent = 2, .owned_grid_card_role = .card, .grid_template = .{ .columns = &columns, .rows = &row }, .margin = .{ .top = -2, .left = -24, .right = -24 } },
        .{ .id = 5, .text = "", .flow_parent = 1, .owned_grid_card_role = .carrier },
        .{ .id = 6, .text = "", .flow_parent = 4, .owned_grid_card_role = .card, .grid_template = .{ .columns = &columns, .rows = &row }, .margin = .{ .top = -2, .left = -24, .right = -24 } },
        .{ .id = 7, .text = "", .content_height = 5 },
    };
    const opts: Options = .{ .width = 120, .height = 80, .gap = 0, .outer = 0, .padding = 0, .margin_collapse = .{ .before = true, .after = true } };
    var boxes: [blocks.len]Box = undefined;
    _ = try layout(&blocks, opts, &boxes, &.{});
    try std.testing.expectEqual(Rect{ .x = 0, .y = 4, .width = 120, .height = 12 }, boxes[3].rect);
    try std.testing.expectEqual(Rect{ .x = 0, .y = 14, .width = 120, .height = 12 }, boxes[5].rect);
    try std.testing.expectEqual(@as(u32, 26), boxes[6].rect.y);
    const before = boxes;
    blocks[3].margin.left = -25;
    blocks[3].margin.right = -25;
    try std.testing.expectError(error.UnsupportedOwnedGridCard, layout(&blocks, opts, &boxes, &.{}));
    try std.testing.expectEqualDeep(before, boxes);
}

test "card text is centered in its exact fractional area and does not move Grid siblings" {
    const row = [_]grid.Track{.{ .fixed = .{ .px_64 = 40 * 64 + 32 } }};
    const fr: grid.Track = .{ .flex = .{ .minimum = .{ .px_64 = 0 }, .factor = grid.scale, .minimum_is_auto = true } };
    const columns = [_]grid.Track{ fr, fr, fr };
    var font = fixtureProportionalFont();
    font.line_height_64 = 18 * 64;
    font.alignment = .left;
    var blocks = [_]Block{
        .{ .id = 1, .text = "", .padding = .{ .top = 1, .left = 24, .right = 24 } },
        .{ .id = 2, .text = "", .flow_parent = 0, .owned_grid_card_role = .list, .margin = .{ .top = 3 } },
        .{ .id = 3, .text = "", .flow_parent = 1, .owned_grid_card_role = .carrier, .border_edges = .{ .top = 2 } },
        .{ .id = 4, .text = "", .flow_parent = 2, .owned_grid_card_role = .card, .grid_template = .{ .columns = &columns, .rows = &row, .pinned_equal_flex_rounding = true }, .margin = .{ .top = -2, .left = -24, .right = -24 } },
        .{ .id = 5, .text = "WW", .font = &font, .flex_item = true, .grid_item = .{ .authored = .{ .column_start = .{ .positive = 2 } } }, .padding = .{ .left = 3 }, .grid_card_text = .center },
        .{ .id = 6, .text = "", .content_height = 5 },
    };
    const opts: Options = .{ .width = 121, .height = 100, .gap = 0, .outer = 0, .padding = 0, .margin_collapse = .{} };
    var boxes: [blocks.len]Box = undefined;
    var lines: [2]Line = undefined;
    _ = try layout(&blocks, opts, &boxes, &lines);
    const centered = boxes;
    const centered_line = lines[0].font.?;
    try std.testing.expect(centered_line.x_64 % 64 != 0);
    const free = (40 - 18) * 64 + 32;
    try std.testing.expectEqual(@as(u32, 4 * 64 + free / 2), centered_line.top_64);
    blocks[4].grid_card_text = .end;
    _ = try layout(&blocks, opts, &boxes, &lines);
    try std.testing.expectEqual(@as(u32, 4 * 64 + free), lines[0].font.?.top_64);
    try std.testing.expectEqualDeep(centered, boxes);
    blocks[4].grid_card_text = null;
    try std.testing.expectError(error.UnsupportedFractionalTrack, layout(&blocks, opts, &boxes, &lines));
    try std.testing.expectEqualDeep(centered, boxes);
}

test "a shared collapsed margin strut preserves fractional maxima and both signs" {
    const source = (MarginStrut{}).include64(22 * 64 + 32);
    const ten = (MarginStrut{}).include(10);
    const twenty_four = (MarginStrut{}).include(24);
    try std.testing.expectEqual(@as(i32, 22 * 64 + 32), source.merge(ten).value64());
    try std.testing.expectEqual(@as(i32, 24 * 64), source.merge(twenty_four).value64());
    try std.testing.expectEqual(@as(i32, 19 * 64 + 32), source.merge(ten.include(-3)).value64());
}

test "Grid ordered column keeps exact source slots and noncollapsing flex margins" {
    const track: grid.Track = .{ .flex = .{ .minimum = .{ .px_64 = 0 }, .factor = 1_000_000 } };
    var scene = [_]Block{
        .{ .id = 1, .text = "", .grid_template = .{ .columns = &.{ track, track }, .rows = &.{}, .column_gap = 5, .pinned_equal_flex_rounding = true } },
        .{ .id = 2, .text = "", .flex_item = true, .grid_item = .{}, .owned_grid_flow_root = true, .owned_grid_column = true },
        .{ .id = 3, .text = "", .content_height = 17, .flow_parent = 1, .owned_grid_flow_leaf = true, .owned_grid_column_order = 2, .margin = .{ .top = 4, .bottom = 6 } },
        .{ .id = 4, .text = "", .content_height = 27, .flow_parent = 1, .owned_grid_flow_leaf = true, .owned_grid_column_order = 1, .margin = .{ .bottom = 16 } },
        .{ .id = 5, .text = "", .content_height = 12, .flow_parent = 1, .owned_grid_flow_leaf = true, .owned_grid_column_order = 2, .margin = .{ .top = 9 } },
        .{ .id = 6, .text = "", .flex_item = true, .grid_item = .{}, .owned_grid_flow_root = true, .owned_grid_column = true },
        .{ .id = 7, .text = "", .content_height = 110, .flow_parent = 5, .owned_grid_flow_leaf = true, .owned_grid_column_order = 1 },
        .{ .id = 8, .text = "", .content_height = 15 },
    };
    var boxes: [8]Box = undefined;
    const opt: Options = .{ .width = 200, .height = 160, .outer = 0, .padding = 0, .gap = 0, .margin_collapse = .{} };
    _ = try layout(&scene, opt, &boxes, &.{});
    for (boxes, scene) |box, block| try std.testing.expectEqual(block.id, box.id);
    try std.testing.expectEqual(@as(u32, 0), boxes[3].rect.y);
    try std.testing.expectEqual(@as(u32, 47), boxes[2].rect.y);
    try std.testing.expectEqual(@as(u32, 79), boxes[4].rect.y);
    try std.testing.expectEqual(@as(u32, 110), boxes[1].rect.height);
    try std.testing.expectEqual(@as(u32, 110), boxes[5].rect.height);
    try std.testing.expectEqual(@as(u32, 110), boxes[7].rect.y);
    try std.testing.expectEqual(@as(u32, 6240), boxes[4].horizontal.?.width_px64);
    const published = boxes;
    scene[4].flow_parent = 2;
    try std.testing.expectError(error.UnsupportedGridScope, layout(&scene, opt, &boxes, &.{}));
    try std.testing.expectEqualDeep(published, boxes);
}

test "owned auto columns keep source boxes, line wrapping, list indentation and real gaps" {
    const unit = subpixels_per_px;
    const opt: Options = .{ .width = 80, .height = 200, .cell_width = 8, .line_height = 16, .outer = 0, .padding = 0, .gap = 0, .margin_collapse = .{} };
    const blocks = [_]Block{
        .{ .id = 1, .text = "", .owned_auto_column_gap = 12 },
        .{ .id = 2, .text = "1234 1234 1234", .flow_parent = 0, .white_space = .normal, .margin = .{ .bottom = 3 } },
        .{ .id = 3, .text = "", .flow_parent = 0, .owned_auto_column_gap = 5, .margin = .{ .top = 7 }, .padding = .{ .left = 8 }, .border_edges = .{ .left = 2 } },
        .{ .id = 4, .text = "1234 1234", .flow_parent = 2, .white_space = .normal },
        .{ .id = 5, .text = "", .flow_parent = 2, .content_height = 9 },
    };
    var boxes: [blocks.len]Box = undefined;
    var lines: [8]Line = undefined;
    const got = try layout(&blocks, opt, &boxes, &lines);
    try std.testing.expectEqual(@as(usize, 4), got.lines_written);
    try std.testing.expectEqual(@as(u32, 32), boxes[1].rect.height);
    try std.testing.expectEqual(@as(u32, 32 + 3 + 12 + 7), boxes[2].rect.y);
    try std.testing.expectEqual(@as(u32, 10), boxes[3].rect.x);
    try std.testing.expectEqual(@as(u32, 70), boxes[3].rect.width);
    try std.testing.expectEqual(boxes[3].rect.y + 32 + 5, boxes[4].rect.y);
    try std.testing.expectEqual((boxes[4].rect.y + 9) * unit, got.document_height_64 orelse got.document_height * unit);
}

test "owned start-aligned members preserve signed origin and shaped exact widths" {
    const unit = subpixels_per_px;
    const opt: Options = .{ .width = 80, .height = 200, .outer = 0, .padding = 0, .gap = 0, .margin_collapse = .{} };
    const font = TextMetrics{
        .face = .{ .face_id = 1, .normal_line_height = 16, .ascent_64 = 11 * unit, .descent_64 = 3 * unit, .advances_64 = @splat(5 * unit + 17) },
        .line_height = 16,
        .font_px = 14,
    };
    var blocks = [_]Block{
        .{ .id = 7, .text = "", .owned_auto_column_gap = 8, .border_edges = .{ .left = 1 } },
        .{ .id = 12, .text = "", .flow_parent = 0, .owned_auto_column_gap = 4, .owned_auto_column_start = true, .margin = .{ .left = -1 } },
        .{ .id = 13, .text = "Abc", .flow_parent = 1, .owned_column_text = true, .font = &font, .padding = .{ .left = 4 }, .border_edges = .{ .left = 1 } },
        .{ .id = 14, .text = "Abc Abc Abc Abc Abc Abc", .flow_parent = 1, .owned_column_text = true, .font = &font, .padding = .{ .left = 4 }, .border_edges = .{ .left = 1 } },
    };
    var boxes: [blocks.len]Box = undefined;
    var lines: [3]Line = undefined;
    _ = try layout(&blocks, opt, &boxes, &lines);
    try std.testing.expectEqual(@as(u32, 0), boxes[1].rect.x);
    try std.testing.expectEqual(@as(u32, 80), boxes[1].rect.width);
    try std.testing.expectEqual(@as(u32, 13), boxes[2].id);
    try std.testing.expectEqual(@as(u32, 0), boxes[2].rect.x);
    try std.testing.expectEqual(@as(u32, 5 * unit + 3 * (5 * unit + 17)), boxes[2].horizontal.?.width_px64);
    try std.testing.expectEqual(@as(u32, 5 * unit), lines[0].font.?.x_64);
    try std.testing.expectEqual(@as(u32, 80), boxes[3].rect.width);
    try std.testing.expectEqual(@as(u32, 20), boxes[3].rect.y);
    try std.testing.expectEqual(@as(usize, 2), boxes[3].line_count);
    const before_boxes = boxes;
    const before_lines = lines;
    blocks[1].margin.left = -2;
    try std.testing.expectError(error.UnsupportedNestedFlex, layout(&blocks, opt, &boxes, &lines));
    try std.testing.expectEqualDeep(before_boxes, boxes);
    try std.testing.expectEqualDeep(before_lines, lines);
}

test "sticky fill row rebinds a second owned intrinsic row from real leaf sizes" {
    var blocks = [_]Block{
        .{ .id = 1, .text = "", .sticky_backdrop_row = true, .content_height = 64, .padding = .{ .left = 5, .right = 7 }, .flex_row = .{ .alignment = .center, .justify = .space_between } },
        .{ .id = 2, .text = "", .flex_item = true, .admitted_flex_owner = 0, .sticky_fill_row = true, .relative_width = 100, .box_sizing = .border_box, .content_height = 64, .flex_row = .{ .alignment = .center, .justify = .space_between, .column_gap = 12 } },
        .{ .id = 3, .text = "", .flex_item = true, .admitted_flex_owner = 1, .sticky_intrinsic_member = true, .nested_max_row = true, .flex_row = .{ .alignment = .center, .column_gap = 3 } },
        .{ .id = 4, .text = "", .flex_item = true, .admitted_flex_owner = 2, .content_width = 20, .content_height = 20 },
        .{ .id = 5, .text = "", .flex_item = true, .admitted_flex_owner = 2, .content_width = 24, .content_height = 12, .margin = .{ .left = 4 } },
        .{ .id = 6, .text = "", .flex_item = true, .admitted_flex_owner = 1, .content_width = 28, .content_height = 10 },
    };
    const opt: Options = .{ .width = 180, .height = 80, .outer = 0, .padding = 0, .gap = 0, .margin_collapse = .{} };
    var boxes: [blocks.len]Box = undefined;
    var lines: [1]Line = undefined;
    _ = try layout(&blocks, opt, &boxes, &lines);
    try std.testing.expectEqualDeep(Rect{ .x = 5, .y = 22, .width = 51, .height = 20 }, boxes[2].rect);
    try std.testing.expectEqualDeep(Rect{ .x = 32, .y = 26, .width = 24, .height = 12 }, boxes[4].rect);
    try std.testing.expectEqualDeep(Rect{ .x = 145, .y = 27, .width = 28, .height = 10 }, boxes[5].rect);
    blocks[4].content_width = 30;
    _ = try layout(&blocks, opt, &boxes, &lines);
    try std.testing.expectEqual(@as(u32, 57), boxes[2].rect.width);
    const last = boxes;
    blocks[2].sticky_intrinsic_member = false;
    try std.testing.expectError(error.UnsupportedFlexDescendantFlow, layout(&blocks, opt, &boxes, &lines));
    try std.testing.expectEqualDeep(last, boxes);
}

test "sticky fill preserves centered versions action and shaped fractional line" {
    const unit = subpixels_per_px;
    const font: TextMetrics = .{
        .face = .{ .face_id = 71, .ascent_64 = 10 * unit, .descent_64 = 3 * unit, .normal_line_height = 18, .advances_64 = @splat(7 * unit + 1) },
        .font_px = 13,
        .line_height = 30,
    };
    var blocks = [_]Block{
        .{ .id = 1, .text = "", .sticky_backdrop_row = true, .content_height = 64, .padding = .{ .left = 5, .right = 7 }, .flex_row = .{ .alignment = .center, .justify = .space_between } },
        .{ .id = 2, .text = "", .flex_item = true, .admitted_flex_owner = 0, .sticky_fill_row = true, .relative_width = 100, .box_sizing = .border_box, .content_height = 64, .flex_row = .{ .alignment = .center, .justify = .space_between, .column_gap = 12 } },
        .{ .id = 3, .text = "", .flex_item = true, .admitted_flex_owner = 1, .sticky_intrinsic_member = true, .nested_max_row = true, .flex_row = .{ .alignment = .stretch, .column_gap = 3 } },
        .{ .id = 4, .text = "", .flex_item = true, .admitted_flex_owner = 2, .content_width = 20, .content_height = 48 },
        .{ .id = 5, .text = "", .flex_item = true, .admitted_flex_owner = 2, .sticky_single_text_row = true, .flex_row = .{ .alignment = .center, .justify = .center } },
        .{ .id = 7, .text = "v19.3", .font = &font, .white_space = .nowrap, .kind = .link, .precise_ordinary_text = true, .flex_item = true, .admitted_flex_owner = 4, .sticky_row_action_text = true, .margin = .{ .left = 4 }, .padding = .{ .top = 8, .bottom = 8 } },
        .{ .id = 6, .text = "", .flex_item = true, .admitted_flex_owner = 1, .content_width = 28, .content_height = 10 },
    };
    const opt: Options = .{ .width = 180, .height = 80, .outer = 0, .padding = 0, .gap = 0, .margin_collapse = .{} };
    var boxes: [blocks.len]Box = undefined;
    var lines: [1]Line = undefined;
    _ = try layout(&blocks, opt, &boxes, &lines);
    try std.testing.expect(boxes[5].actionable);
    try std.testing.expectEqual(@as(u32, 35 * unit + 5), boxes[5].horizontal.?.width_px64);
    try std.testing.expectEqual(@as(u32, 39 * unit + 5), boxes[4].horizontal.?.width_px64);
    try std.testing.expectEqual(@as(u32, 46), boxes[5].rect.height);
    try std.testing.expectEqual(@as(u32, 48), boxes[4].rect.height);
    try std.testing.expectEqual(@as(usize, 1), boxes[5].line_count);
    const last = boxes;
    blocks[4].flex_row.?.justify = .start;
    try std.testing.expectError(error.UnsupportedFlexDescendantFlow, layout(&blocks, opt, &boxes, &lines));
    try std.testing.expectEqualDeep(last, boxes);
}

test "sticky fill solves a measured neutral control carrier with actual growth, then resolves button centering" {
    const unit = subpixels_per_px;
    var typed_plate: CenteredControlBasis = .{ .child = 126, .intrinsic_minimum_64 = 12191, .block_height_64 = 40 * unit, .child_inline = .fill };
    var blocks = [_]Block{
        .{ .id = 98, .text = "", .sticky_backdrop_row = true, .content_height = 64, .padding = .{ .left = 16, .right = 20 }, .flex_row = .{ .alignment = .center, .justify = .space_between } },
        .{ .id = 99, .text = "", .flex_item = true, .admitted_flex_owner = 0, .sticky_fill_row = true, .relative_width = 100, .box_sizing = .border_box, .content_height = 64, .flex_row = .{ .alignment = .center, .justify = .space_between, .column_gap = 12 } },
        .{ .id = 100, .text = "", .flex_item = true, .admitted_flex_owner = 1, .sticky_intrinsic_member = true, .nested_max_row = true, .flex_row = .{ .alignment = .center } },
        .{ .id = 101, .text = "", .flex_item = true, .admitted_flex_owner = 2, .content_width = 84, .content_height = 48 },
        .{ .id = 125, .text = "", .flex_item = true, .admitted_flex_owner = 1, .flex_sizing = .{ .basis = .{ .percent = 0 }, .grow = 1 }, .sticky_centered_control = &typed_plate },
        .{ .id = 137, .text = "", .flex_item = true, .admitted_flex_owner = 1, .content_width = 509, .content_height = 48 },
    };
    var opt: Options = .{ .width = 1280, .height = 80, .outer = 0, .padding = 0, .gap = 0, .margin_collapse = .{} };
    var boxes: [blocks.len]Box = undefined;
    var lines: [0]Line = .{};
    _ = try layout(&blocks, opt, &boxes, &lines);
    try std.testing.expectEqual(@as(u32, 112), boxes[4].rect.x);
    try std.testing.expectEqual(@as(u32, 627), boxes[4].rect.width);
    try std.testing.expectEqual(@as(u32, 40), boxes[4].rect.height);
    try std.testing.expect(!boxes[4].actionable);
    const plate = blocks[4].sticky_centered_control.?;
    const fill = try plate.localButton(boxes[4].rect.width * unit, boxes[4].rect.height * unit);
    try std.testing.expectEqual(@as(u32, 0), fill.x_64);
    try std.testing.expectEqual(@as(u32, 627 * unit), fill.width_64);
    blocks[4].flex_sizing.?.shrink = 0;
    typed_plate.child_inline = .{ .definite_px64 = 56 * 16 * unit };
    opt.width = 3000;
    _ = try layout(&blocks, opt, &boxes, &lines);
    const wide = try blocks[4].sticky_centered_control.?.localButton(boxes[4].rect.width * unit, boxes[4].rect.height * unit);
    try std.testing.expectEqual(@as(u32, 896 * unit), wide.width_64);
    try std.testing.expect(wide.x_64 > 0);
    const previous = boxes;
    typed_plate.child = 99;
    try std.testing.expectError(error.UnsupportedFlexDescendantFlow, layout(&blocks, opt, &boxes, &lines));
    try std.testing.expectEqualDeep(previous, boxes);
}

test "owned nested column heading uses fractional shaped cross and line height with real follower" {
    const opt: Options = .{ .width = 1280, .height = 800, .outer = 0, .padding = 0, .gap = 0, .margin_collapse = .{} };
    var font: TextMetrics = .{
        .face = .{ .face_id = 2, .ascent_64 = 3500, .descent_64 = 1050, .normal_line_height = 72, .advances_64 = @splat(1865) },
        .font_px = 52,
        .line_height = 72,
        .line_height_64 = 4576,
    };
    font.face.advances_64['t' - ' '] = 1869;
    var blocks = [_]Block{
        .{ .id = 10, .text = "" },
        .{ .id = 185, .text = "", .flow_parent = 0, .margin = .{ .left = 20, .right = 20 }, .flex_row = .{ .direction = .column, .justify = .center }, .owned_nested_replaced_column = true },
        .{ .id = 187, .text = "", .flex_item = true, .admitted_flex_owner = 1, .content_width = 112, .replaced_column_height_64 = 6451, .flex_sizing = .{ .alignment_override = .center }, .margin = .{ .bottom = 12 } },
        .{ .id = 194, .text = "React", .font = &font, .flex_item = true, .admitted_flex_owner = 1, .flex_sizing = .{ .alignment_override = .center }, .owned_column_flex_text = .{ .source = 194, .parent = 185 } },
        .{ .id = 196, .text = "", .flex_item = true, .admitted_flex_owner = 1, .content_height = 52 },
    };
    var boxes: [5]Box = undefined;
    var lines: [4]Line = undefined;
    _ = try layout(&blocks, opt, &boxes, &lines);
    try std.testing.expectEqual(@as(usize, 1), boxes[3].line_count);
    try std.testing.expectEqual(@as(u32, 36295), boxes[3].horizontal.?.x_px64);
    try std.testing.expectEqual(@as(u32, 9329), boxes[3].horizontal.?.width_px64);
    try std.testing.expectEqual(@as(u32, 36295), lines[0].font.?.x_64);
    try std.testing.expectEqual(@as(u32, 9329), lines[0].font.?.advance_64);
    try std.testing.expectEqual(@as(u32, 4576), boxes[3].precise.?.height_64);
    try std.testing.expectEqual(boxes[3].precise.?.y_64 + 4576, boxes[4].precise.?.y_64);
    const before = boxes;
    blocks[3].owned_column_flex_text.?.parent = 180;
    try std.testing.expectError(error.UnsupportedFlexDescendantFlow, layout(&blocks, opt, &boxes, &lines));
    try std.testing.expectEqualDeep(before, boxes);
    blocks[3].owned_column_flex_text.?.parent = 185;
    blocks[3].text = "React title";
    try std.testing.expectError(error.UnsupportedFlexDescendantFlow, layout(&blocks, opt, &boxes, &lines));
    try std.testing.expectEqualDeep(before, boxes);
}

test "typed nested Grid contribution drives the real centered Subgrid row" {
    const wide = grid.Track{ .flex = .{ .factor = grid.scale, .minimum = .{ .px_64 = 0 } } };
    const columns = [_]grid.Track{ .{ .fixed = .{ .px_64 = 32 * 64 } }, wide, .{ .fixed = .{ .px_64 = 16 * 64 } } };
    const inner_columns = [_]grid.Track{wide};
    const Probe = struct {
        bad_fit: bool = false,
        fn measure(raw: *const anyopaque, b: OwnedGridNestedContent.Basis) ?OwnedGridNestedContent.Used {
            const self: *const @This() = @ptrCast(@alignCast(raw));
            if (b.parent_id != 5 or b.source_id != 6 or b.containing_px64 != b.content_px64)
                return null;
            const cols = [_]grid.Track{.{ .flex = .{ .factor = grid.scale, .minimum = .{ .px_64 = 0 } } }};
            const rows = [_]grid.Track{ .auto, .auto };
            const nodes = [_]subgrid_scene.Node{
                .{ .parent = null, .content = .{ .container = .{ .columns = .{ .independent = &cols }, .rows = &rows, .row_gap = 2 * 64 } } },
                .{ .parent = 0, .content = .{ .leaf = .{ .ctx = &self.bad_fit, .measure = child } } },
                .{ .parent = 0, .content = .{ .leaf = .{ .ctx = &self.bad_fit, .measure = child } } },
            };
            var placed: [nodes.len]grid.Rect = undefined;
            const scene = subgrid_scene.format(&nodes, b.content_px64, &placed) catch return null;
            const inline_size = if (self.bad_fit) placed[0].width - 1 else placed[0].width;
            return .{ .inline_px64 = inline_size, .block_px64 = scene.height };
        }
        fn child(_: *const anyopaque, available: u32) ?u32 {
            // Measurable leaf wraps a second line below its real content
            // width; the child never sees the outer viewport or track cap.
            if (available < 80 * 64) return null;
            return if (available < 200 * 64) 20 * 64 else 10 * 64;
        }
    };
    var probe: Probe = .{};
    var adapter: OwnedGridNestedContent = .{ .parent_id = 5, .source_id = 6, .ctx = &probe, .measure = Probe.measure };
    var blocks = [_]Block{
        .{ .id = 1, .text = "", .grid_template = .{ .columns = &columns, .rows = &.{} } },
        .{ .id = 2, .text = "", .flex_item = true, .grid_owner = 0, .grid_item = .{ .column_start = 1 }, .grid_template = .{ .columns = &.{}, .rows = &.{}, .subgrid_columns = true } },
        .{ .id = 3, .text = "", .flex_item = true, .grid_owner = 1, .grid_item = .{}, .grid_template = .{ .columns = &inner_columns, .rows = &.{} }, .centered_independent_subgrid_child = true, .relative_width = 100, .box_sizing = .border_box, .max_width = .{ .px = 300 }, .auto_margin = .{ .left = true, .right = true }, .padding = .{ .left = 9, .right = 3 } },
        .{ .id = 4, .text = "", .flex_item = true, .grid_owner = 2, .grid_item = .{}, .owned_grid_flow_root = true, .padding = .{ .left = 4, .right = 6 } },
        .{ .id = 5, .text = "", .flow_parent = 3, .owned_grid_flow_leaf = true, .padding = .{ .left = 3, .right = 2 } },
        .{ .id = 6, .text = "", .flow_parent = 4, .owned_grid_flow_leaf = true, .owned_grid_nested_content = &adapter },
        .{ .id = 7, .text = "", .flow_parent = 4, .owned_grid_flow_leaf = true, .content_height = 7 },
    };
    var opt: Options = .{ .width = 448, .height = 120, .gap = 0, .padding = 0, .outer = 0, .margin_collapse = .{} };
    var boxes: [blocks.len]Box = undefined;
    const first = try layout(&blocks, opt, &boxes, &.{});
    try std.testing.expectEqual(@as(u32, 273), boxes[5].rect.width);
    try std.testing.expectEqual(@as(u32, 22), boxes[5].rect.height);
    try std.testing.expectEqual(@as(u32, 22), boxes[6].rect.y);
    try std.testing.expectEqual(@as(u32, 29), first.document_height);
    opt.width = 239;
    const second = try layout(&blocks, opt, &boxes, &.{});
    try std.testing.expectEqual(@as(u32, 164), boxes[5].rect.width);
    try std.testing.expectEqual(@as(u32, 42), boxes[5].rect.height);
    try std.testing.expectEqual(@as(u32, 42), boxes[6].rect.y);
    try std.testing.expectEqual(@as(u32, 49), second.document_height);
    const before = boxes;
    adapter.parent_id = 4;
    try std.testing.expectError(error.UnsupportedGridScope, layout(&blocks, opt, &boxes, &.{}));
    try std.testing.expectEqualDeep(before, boxes);
    adapter.parent_id = 6;
    blocks[4].id = 6;
    try std.testing.expectError(error.UnsupportedGridScope, layout(&blocks, opt, &boxes, &.{}));
    try std.testing.expectEqualDeep(before, boxes);
    adapter.parent_id = 5;
    blocks[4].id = 5;
    probe.bad_fit = true;
    try std.testing.expectError(error.UnsupportedGridScope, layout(&blocks, opt, &boxes, &.{}));
    try std.testing.expectEqualDeep(before, boxes);
    probe.bad_fit = false;
    blocks[6].flow_parent = 5;
    try std.testing.expectError(error.UnsupportedGridScope, layout(&blocks, opt, &boxes, &.{}));
    try std.testing.expectEqualDeep(before, boxes);
    blocks[6].flow_parent = 4;
    blocks[4].flow_parent = 5;
    try std.testing.expectError(error.UnsupportedGridScope, layout(&blocks, opt, &boxes, &.{}));
    try std.testing.expectEqualDeep(before, boxes);
}

/// Read-only inline solution for the proved contain:content parent/column pair.
/// Projected ancestors are principal boxes in source order, not the full flow
/// list. This can decide inline offer but never a used block extent or paint.
pub const ContainedColumnOffer = struct {
    source: u32,
    containing_source: u32,
    content_inline_64: u32,
};

pub noinline fn measureContainedColumnOffer(body_content_inline: u32, root_to_column: []const Block) LayoutError!ContainedColumnOffer {
    if (body_content_inline == 0 or body_content_inline > max_viewport_axis or
        root_to_column.len < 3 or root_to_column.len > 12) return error.UnsupportedNestedFlex;
    const container = root_to_column[root_to_column.len - 2];
    const column = root_to_column[root_to_column.len - 1];
    const row = column.flex_row orelse return error.UnsupportedNestedFlex;
    if (!container.flow_root or !container.clip_contained_child_overflow or container.owned_contained_child != column.id or
        column.owned_contained_parent != container.id or column.relative_width != 100 or container.relative_width != 100 or
        column.box_sizing != .border_box or container.box_sizing != .border_box or
        row.direction != .column or row.alignment != .center or row.wrap or row.wrap_reverse or
        column.content_height != null or column.relative_height != null or column.min_height != null or column.max_height != null)
        return error.UnsupportedNestedFlex;
    var inline_basis = body_content_inline;
    var previous: u32 = 0;
    for (root_to_column, 0..) |box, i| {
        if (box.id <= previous or box.flow_parent != (if (i == 0) null else @as(?usize, i - 1)) or
            box.kind != .text or box.text.len != 0 or box.font != null or box.disabled or box.flex_item or
            (i + 1 < root_to_column.len and box.flex_row != null) or box.admitted_flex_owner != null or
            box.grid_item != null or box.grid_template != null or box.columns != null or box.floating != null or
            box.clear_float != .none or box.flex_overflow != .visible or box.rtl_containing or
            box.percent_padding.any() or box.percent_margin.left != 0 or box.percent_margin.right != 0 or
            box.margin.left < 0 or box.margin.right < 0 or box.fractional_width != null or box.intrinsic_width != null or
            box.aspect_ratio != null or box.stretch.any() or box.relative_height != null)
            return error.UnsupportedNestedFlex;
        const inline_model = try modelFor(.{
            .width = inline_basis,
            .height = 1,
            .padding = 0,
            .outer = 0,
            .gap = 0,
            .margin_collapse = .{},
        }, box);
        if (inline_model.content_width == 0 or inline_model.content_width > inline_basis or
            inline_model.exactWidth() % subpixels_per_px != 0) return error.UnsupportedNestedFlex;
        inline_basis = inline_model.content_width;
        previous = box.id;
    }
    return .{ .source = column.id, .containing_source = container.id, .content_inline_64 = inline_basis * subpixels_per_px };
}

test "contained inline witness follows actual ancestor padding and reciprocal full-width column" {
    var graph = [_]Block{
        .{ .id = 96, .text = "", .padding = .{ .left = 3, .right = 7 } },
        .{ .id = 184, .text = "", .flow_parent = 0, .max_width = .{ .px = 900 }, .padding = .{ .left = 12, .right = 18 }, .box_sizing = .border_box },
        .{ .id = 203, .text = "", .flow_parent = 1, .relative_width = 100, .box_sizing = .border_box, .flow_root = true, .clip_contained_child_overflow = true, .owned_contained_child = 204, .border_edges = .{ .top = 1 } },
        .{ .id = 204, .text = "", .flow_parent = 2, .relative_width = 100, .box_sizing = .border_box, .flex_row = .{ .direction = .column, .alignment = .center, .row_gap = 8 }, .owned_contained_parent = 203 },
    };
    const actual = try measureContainedColumnOffer(1280, &graph);
    try std.testing.expectEqual(@as(u32, 870 * 64), actual.content_inline_64);
    try std.testing.expectEqual(@as(u32, 204), actual.source);
    try std.testing.expectEqual(@as(u32, 203), actual.containing_source);
    try std.testing.expectEqual(@as(u32, (768 - 10 - 30) * 64), (try measureContainedColumnOffer(768, &graph)).content_inline_64);
    graph[3].owned_contained_parent = 184;
    try std.testing.expectError(error.UnsupportedNestedFlex, measureContainedColumnOffer(1280, &graph));
    graph[3].owned_contained_parent = 203;
    graph[2].flow_parent = 0;
    try std.testing.expectError(error.UnsupportedNestedFlex, measureContainedColumnOffer(1280, &graph));
}

pub const ContainedCenteredInline = struct {
    source: u32,
    parent: u32,
    authored_auto: AutoMargins,
    border_inline_64: u32,
    start_64: u32,
    end_64: u32,
};

/// The caller proves exact authored width:100%, a positive fixed cap,
/// no physical box insets, no alignment override, and actual owner links.
/// Only the offering column and two-sided auto flags enter this scope.
pub fn measureContainedCenteredInline(offer: ContainedColumnOffer, row: FlexRow, source: u32, parent: u32, max_inline_64: u32, auto: AutoMargins) LayoutError!ContainedCenteredInline {
    if (offer.source != parent or offer.containing_source == 0 or offer.containing_source >= parent or
        source <= parent or row.direction != .column or row.wrap or row.wrap_reverse or row.alignment != .center or
        !auto.left or !auto.right or offer.content_inline_64 == 0 or offer.content_inline_64 > max_viewport_axis * subpixels_per_px or
        max_inline_64 == 0 or max_inline_64 > max_viewport_axis * subpixels_per_px or
        max_inline_64 % subpixels_per_px != 0 or offer.content_inline_64 % subpixels_per_px != 0)
        return error.UnsupportedNestedFlex;
    const used = @min(offer.content_inline_64, max_inline_64);
    const free = offer.content_inline_64 - used;
    const start: u32 = @intCast(try auto.leftOffset(free));
    const end = free - start;
    if (end != start) return error.UnsupportedNestedFlex;
    return .{ .source = source, .parent = parent, .authored_auto = auto, .border_inline_64 = used, .start_64 = start, .end_64 = end };
}

test "contained centered inline auto retains precise source and paired edges" {
    const row: FlexRow = .{ .direction = .column, .alignment = .center };
    const margins: AutoMargins = .{ .left = true, .right = true };
    var offer: ContainedColumnOffer = .{ .source = 204, .containing_source = 203, .content_inline_64 = 1919 * 64 };
    const odd = try measureContainedCenteredInline(offer, row, 221, 204, 1280 * 64, margins);
    try std.testing.expectEqual(@as(u32, 1280 * 64), odd.border_inline_64);
    try std.testing.expectEqual(@as(u32, 20448), odd.start_64);
    try std.testing.expectEqual(odd.start_64, odd.end_64);
    try std.testing.expect(odd.authored_auto.left and odd.authored_auto.right);
    offer.content_inline_64 = 768 * 64;
    const no_space = try measureContainedCenteredInline(offer, row, 221, 204, 1280 * 64, margins);
    try std.testing.expectEqual(@as(u32, 768 * 64), no_space.border_inline_64);
    try std.testing.expectEqual(@as(u32, 0), no_space.start_64);
    try std.testing.expectError(error.UnsupportedNestedFlex, measureContainedCenteredInline(offer, row, 221, 204, 1280 * 64, .{ .left = true }));
    try std.testing.expectError(error.UnsupportedNestedFlex, measureContainedCenteredInline(offer, row, 221, 203, 1280 * 64, margins));
    try std.testing.expectError(error.UnsupportedNestedFlex, measureContainedCenteredInline(offer, .{ .direction = .column, .alignment = .start }, 221, 204, 1280 * 64, margins));
}

test "source-owned max-content link keeps subpixel width and rejects wider unsettled intrinsic scopes" {
    const font = fixtureProportionalFont();
    const opt: Options = .{ .width = 80, .height = 60, .outer = 0, .padding = 0, .gap = 0 };
    var block: Block = .{ .id = 10, .text = "Wi WWW", .font = &font, .kind = .link, .content_height = 40, .intrinsic_width = .max_content, .owned_intrinsic_action = true };
    var boxes: [1]Box = undefined;
    var lines: [3]Line = undefined;
    try std.testing.expectEqual(@as(usize, 1), (try layout(&.{block}, opt, &boxes, &lines)).lines_written);
    try std.testing.expectEqual(@as(u32, 41 * subpixels_per_px + 32), boxes[0].horizontal.?.width_px64);
    try std.testing.expectEqual(@as(u32, 41 * subpixels_per_px + 32), lines[0].font.?.advance_64);
    try std.testing.expect(boxes[0].actionable);
    block.owned_intrinsic_action = false;
    try std.testing.expectError(error.UnsupportedIntrinsicInlineSize, layout(&.{block}, opt, &boxes, &lines));
    block.owned_intrinsic_action = true;
    block.intrinsic_width = .min_content;
    try std.testing.expectError(error.UnsupportedIntrinsicInlineSize, layout(&.{block}, opt, &boxes, &lines));
}

test "the real wrapped Flex solver retains membership and local gap strips" {
    const style: FlexRow = .{ .column_gap = 10, .row_gap = 10, .wrap = true };
    var stage: GapRuleGeometry.Stage = .{ .widths = .{ 10, 10 } };
    const blocks = [_]Block{
        .{ .id = 1, .text = "", .content_width = 110, .content_height = 110, .flex_row = style, .gap_rule_stage = &stage },
        .{ .id = 2, .text = "", .content_width = 50, .content_height = 50, .flex_item = true, .admitted_flex_owner = 0 },
        .{ .id = 3, .text = "", .content_width = 50, .content_height = 50, .flex_item = true, .admitted_flex_owner = 0 },
        .{ .id = 4, .text = "", .content_width = 50, .content_height = 50, .flex_item = true, .admitted_flex_owner = 0 },
        .{ .id = 5, .text = "", .content_width = 50, .content_height = 50, .flex_item = true, .admitted_flex_owner = 0 },
    };
    var boxes: [blocks.len]Box = undefined;
    var lines: [blocks.len]Line = undefined;
    const scope: Options = .{ .width = 120, .height = 120, .gap = 0, .padding = 0, .outer = 0, .margin_collapse = .{} };
    _ = try layout(&blocks, scope, &boxes, &lines);
    const strips = stage.batch.?.rules();
    try std.testing.expectEqual(3, strips.len);
    try std.testing.expectEqual(50 * subpixels_per_px, strips[0].x_64);
    try std.testing.expectEqual(60 * subpixels_per_px, strips[1].y_64);
    try std.testing.expectEqual(110 * subpixels_per_px, strips[2].width_64);
    // The advanced native solver takes the same source slot ordering and
    // line geometry, through a genuinely used flex sizing input.
    var advanced = blocks;
    advanced[1].flex_sizing = .{};
    stage.batch = null;
    _ = try layout(&advanced, scope, &boxes, &lines);
    try std.testing.expectEqual(3, stage.batch.?.rules().len);
    try std.testing.expectEqual(60 * subpixels_per_px, stage.batch.?.rules()[1].y_64);
}

test "decorated Grid recognizes a bounds proof rather than a permission to overflow" {
    const example: Block = .{ .id = 1, .text = "", .grid_overflow_leaf = true, .content_width = 40, .content_height = 40 };
    const area: grid.Rect = .{ .x = 0, .y = 0, .width = 40 * subpixels_per_px, .height = 40 * subpixels_per_px };
    try std.testing.expect(gapRuleFixedChildFits(example, area));
    var changed = example;
    changed.padding = .{ .left = 1 };
    try std.testing.expect(!gapRuleFixedChildFits(changed, area));
    changed.box_sizing = .border_box;
    try std.testing.expect(gapRuleFixedChildFits(changed, area));
    changed.content_height = 41;
    try std.testing.expect(!gapRuleFixedChildFits(changed, area));
    changed = example;
    changed.percent_padding.left = 10;
    try std.testing.expect(!gapRuleFixedChildFits(changed, area));
}

test "start-aligned settled Grid gaps use occupied tracks inside the available aperture" {
    const u = subpixels_per_px;
    const normal = [_]GapRuleGeometry.Track{
        .{ .start_64 = 0, .size_64 = 100 * u },
        .{ .start_64 = 110 * u, .size_64 = 100 * u },
        .{ .start_64 = 220 * u, .size_64 = 100 * u },
    };
    const stock: GapRuleGeometry.Snap = .chromium_dpr1_opaque_rect;
    try std.testing.expectEqual(320 * u, try underfilledGridGapAxis(stock, &normal, 320 * u, 1280 * u));
    try std.testing.expectEqual(320 * u, try underfilledGridGapAxis(.integral_only, &normal, 320 * u, 320 * u));
    try std.testing.expectError(error.UnsupportedGapDecorationGeometry, underfilledGridGapAxis(.integral_only, &normal, 320 * u, 1280 * u));
    try std.testing.expectError(error.UnsupportedGapDecorationGeometry, underfilledGridGapAxis(stock, &normal, 320 * u, 120 * u));
    var wrong = normal;
    wrong[0].start_64 = u;
    try std.testing.expectError(error.UnsupportedGapDecorationGeometry, underfilledGridGapAxis(stock, &wrong, 320 * u, 1280 * u));
    wrong = normal;
    wrong[1].size_64 = 0;
    try std.testing.expectError(error.UnsupportedGapDecorationGeometry, underfilledGridGapAxis(stock, &wrong, 320 * u, 1280 * u));
    try std.testing.expectError(error.UnsupportedGapDecorationGeometry, underfilledGridGapAxis(stock, &normal, 324 * u, 1280 * u));
}

test "visible root Grid track overflow keeps the host height and the normal item fit proof" {
    const u = subpixels_per_px;
    const fixed = grid.Track{ .fixed = .{ .px_64 = 60 * u } };
    const rows = [_]grid.Track{ fixed, fixed, fixed };
    var observer: GapRuleGeometry.Stage = .{ .widths = .{ 5, 0 }, .snap = .chromium_dpr1_opaque_rect };
    var blocks = [_]Block{
        .{ .id = 1, .text = "", .content_width = 90, .content_height = 75, .gap_rule_stage = &observer, .grid_template = .{
            .columns = &.{.auto},
            .rows = &rows,
            .mode = .column_sparse,
            .row_gap = 10,
            .allow_visible_overflow = true,
            .passive_root_track_overhang = .{ .owner = 1, .cells = 3 },
        } },
        .{ .id = 2, .text = "", .flex_item = true, .grid_item = .{} },
        .{ .id = 3, .text = "", .flex_item = true, .grid_item = .{} },
        .{ .id = 4, .text = "", .flex_item = true, .grid_item = .{} },
    };
    var boxes: [blocks.len]Box = undefined;
    const opts: Options = .{ .width = 170, .height = 140, .scroll_y = 110, .outer = 0, .padding = 0, .gap = 0, .margin_collapse = .{} };
    const result = try layout(&blocks, opts, &boxes, &.{});
    try std.testing.expectEqual(@as(u32, 75), result.document_height);
    try std.testing.expectEqual(@as(?u32, 200 * u), result.visible_child_overflow_end_64);
    try std.testing.expect(boxes[0].visible == null);
    try std.testing.expectEqual(Rect{ .x = 0, .y = 140, .width = 90, .height = 60 }, boxes[3].rect);
    try std.testing.expectEqual(@as(u32, 133 * u), observer.batch.?.rules()[1].y_64);
    try std.testing.expectEqual(@as(u32, 90 * u), observer.batch.?.rules()[1].width_64);
    blocks[0].gap_rule_stage = null;
    // A wider item is not made valid by the track-owned overflow fact.
    blocks[3].content_width = 91;
    try std.testing.expectError(error.UnsupportedGridScope, layout(&blocks, opts, &boxes, &.{}));
}

test "passive spanning children contribute real outer size to regular auto tracks" {
    const px = subpixels_per_px;
    const fixed = [_]grid.Track{ .{ .fixed = .{ .px_64 = 30 * px } }, .{ .fixed = .{ .px_64 = 30 * px } } };
    const automatic = [_]grid.Track{ .auto, .auto };
    const opts: Options = .{ .width = 140, .height = 100, .padding = 0, .outer = 0, .gap = 0, .margin_collapse = .{} };
    var inputs = [_]Block{
        .{ .id = 1, .text = "", .content_width = 140, .content_height = 64, .grid_template = .{
            .columns = &automatic,
            .rows = &fixed,
            .column_gap = 4,
            .row_gap = 4,
            .stretch_columns = false,
        } },
        .{ .id = 2, .text = "", .flex_item = true, .grid_item = .{ .column_start = 0, .row_start = 0, .column_span = 2 }, .content_width = 54, .content_height = 20, .padding = .{ .left = 3, .right = 3 }, .border_edges = .{ .left = 2, .right = 2 } },
        .{ .id = 3, .text = "", .flex_item = true, .grid_item = .{ .column_start = 1, .row_start = 1 }, .content_width = 16, .content_height = 17 },
    };
    var boxes: [inputs.len]Box = undefined;
    _ = try layout(&inputs, opts, &boxes, &.{});
    try std.testing.expectEqual(Rect{ .x = 0, .y = 0, .width = 64, .height = 20 }, boxes[1].rect);
    try std.testing.expectEqual(Rect{ .x = 48, .y = 34, .width = 16, .height = 17 }, boxes[2].rect);
    const before = boxes;
    inputs[1].relative_width = 45;
    inputs[1].content_width = null;
    try std.testing.expectError(error.UnsupportedGridScope, layout(&inputs, opts, &boxes, &.{}));
    try std.testing.expectEqualDeep(before, boxes);
}

test "counted preparation preserves clipped lines stable hit identities and full normal extent" {
    const allocator = std.testing.allocator;
    const input = [_]Block{
        .{ .id = 7, .text = "first normal flow", .content_height = 84 },
        .{ .id = 12, .text = "allowed", .kind = .control },
        .{ .id = 18, .text = "inert", .kind = .control, .disabled = true },
        .{ .id = 21, .text = "later", .kind = .control },
    };
    for ([_]u32{ 0, 48, 132 }) |scroll| {
        const opt: Options = .{ .width = 180, .height = 96, .scroll_y = scroll };
        var old_boxes: [input.len]Box = undefined;
        var new_boxes: [input.len]Box = undefined;
        var old_lines: [16]Line = undefined;
        var new_lines: [old_lines.len]Line = undefined;
        const before = try layout(&input, opt, &old_boxes, &old_lines);
        const after = try layoutWithAllocatedScratch(allocator, &input, opt, &new_boxes, &new_lines);
        try std.testing.expectEqualDeep(before, after);
        try std.testing.expectEqualDeep(old_boxes, new_boxes);
        try std.testing.expectEqualDeep(old_lines[0..before.lines_written], new_lines[0..after.lines_written]);
        for (new_boxes) |box| {
            if (box.visible) |visible| {
                try std.testing.expectEqual(hitAction(&old_boxes, visible.x, visible.y), hitAction(&new_boxes, visible.x, visible.y));
            }
        }
    }
}

test "counted preparation retains exact defaults for OOM and over-cap rejection" {
    const opt: Options = .{ .width = 180, .height = 96 };
    const one = [_]Block{.{ .id = 1, .text = "X" }};
    var boxes: [1]Box = .{.{
        .id = 70,
        .rect = .{ .x = 0, .y = 0, .width = 0, .height = 0 },
        .visible = null,
        .first_line = 0,
        .line_count = 0,
        .actionable = false,
    }};
    var lines: [0]Line = .{};
    var failing = std.testing.FailingAllocator.init(std.testing.allocator, .{ .fail_index = 0 });
    try std.testing.expectError(error.OutOfMemory, layoutWithAllocatedScratch(failing.allocator(), &one, opt, &boxes, &lines));
    try std.testing.expectEqual(@as(u32, 70), boxes[0].id);
    const too_many: [max_blocks + 1]Block = @splat(.{ .id = 1, .text = "" });
    try std.testing.expectError(error.InputLimit, layout(&too_many, opt, &boxes, &lines));
    try std.testing.expectError(error.InputLimit, layoutWithAllocatedScratch(failing.allocator(), &too_many, opt, &boxes, &lines));
    try std.testing.expectEqual(@as(u32, 70), boxes[0].id);
}

test "explicit flat document refuses other topology and allocation errors before caller output" {
    const a = std.testing.allocator;
    const opt: Options = .{ .width = 200, .height = 150 };
    const budget: FlatDocumentBudget = .{ .owners = 2, .prepared_bytes = 2 * @sizeOf(Prepared), .work = 2 * @sizeOf(Block) + 100 };
    const sentinel: Box = .{ .id = 999, .rect = .{ .x = 0, .y = 0, .width = 0, .height = 0 }, .visible = null, .first_line = 0, .line_count = 0, .actionable = false };
    var out: [2]Box = @splat(sentinel);
    var lines: [4]Line = undefined;
    var blocks = [_]Block{ .{ .id = 2, .text = "" }, .{ .id = 3, .text = "late", .kind = .control } };
    blocks[1].flow_parent = 0;
    try std.testing.expectError(error.UnsupportedDocumentOwner, layoutFlatDocument(a, &blocks, opt, &out, &lines, budget));
    blocks[1].flow_parent = null;
    blocks[0].flex_row = .{};
    try std.testing.expectError(error.UnsupportedDocumentOwner, layoutFlatDocument(a, &blocks, opt, &out, &lines, budget));
    blocks[0].flex_row = null;
    try std.testing.expectError(error.InputLimit, layoutFlatDocument(a, &blocks, opt, &out, &lines, .{ .owners = 2, .prepared_bytes = budget.prepared_bytes, .work = 2 * @sizeOf(Block) }));
    var failing = std.testing.FailingAllocator.init(a, .{ .fail_index = 0 });
    try std.testing.expectError(error.OutOfMemory, layoutFlatDocument(failing.allocator(), &blocks, opt, &out, &lines, budget));
    try std.testing.expectEqualDeep([_]Box{ sentinel, sentinel }, out);
}

test "break-all uses real in-line cuts that overflow-wrap does not prefer and counts them intrinsically" {
    const font = fixtureProportionalFont();
    const view: Options = .{ .width = 60, .height = 100, .outer = 0, .padding = 0, .gap = 0 };
    var boxes: [1]Box = undefined;
    var lines: [6]Line = undefined;
    var block: Block = .{ .id = 1, .text = "Wi WWW", .font = &font, .content_width = 24, .overflow_wrap = .break_all };
    try std.testing.expectEqual(@as(usize, 2), (try layout(&.{block}, view, &boxes, &lines)).lines_written);
    try std.testing.expectEqualStrings("Wi W", block.text[lines[0].byte_start..lines[0].byte_end]);
    try std.testing.expectEqualStrings("WW", block.text[lines[1].byte_start..lines[1].byte_end]);
    const inline_intrinsic = try intrinsicInlineSize(block);
    try std.testing.expectEqual(@as(u32, 9 * 64), inline_intrinsic.min_64);
    block.overflow_wrap = .anywhere;
    try std.testing.expectEqual(@as(usize, 3), (try layout(&.{block}, view, &boxes, &lines)).lines_written);
    try std.testing.expectEqualStrings("Wi", block.text[lines[0].byte_start..lines[0].byte_end]);
    try std.testing.expectEqual(inline_intrinsic, try intrinsicInlineSize(block));
    block.overflow_wrap = .break_word;
    try std.testing.expectEqual(@as(u32, 27 * 64), (try intrinsicInlineSize(block)).min_64);
    block.overflow_wrap = .break_all;
    block.text = "Wi é";
    try std.testing.expectError(error.UnsupportedTextWrapping, layout(&.{block}, view, &boxes, &lines));
}

test "preserved leading space and measured break-all keep real owned glyph advances" {
    const font = fixtureProportionalFont();
    const view: Options = .{ .width = 40, .height = 100, .outer = 0, .padding = 0, .gap = 0 };
    var boxes: [1]Box = undefined;
    var lines: [6]Line = undefined;
    for ([_]WhiteSpace{ .pre_wrap, .break_spaces }) |mode| {
        const block: Block = .{ .id = 1, .text = " WWWW", .font = &font, .content_width = 23, .overflow_wrap = .break_all, .white_space = mode };
        try std.testing.expectEqual(@as(usize, 2), (try layout(&.{block}, view, &boxes, &lines)).lines_written);
        try std.testing.expectEqualStrings(" WW", block.text[lines[0].byte_start..lines[0].byte_end]);
        try std.testing.expectEqualStrings("WW", block.text[lines[1].byte_start..lines[1].byte_end]);
        try std.testing.expectEqual(@as(u32, 9 * 64), (try intrinsicInlineSize(block)).min_64);
    }
}

const TestOwnedRootOffer = struct {
    expected: u32,
    fn resolve(raw: *const anyopaque, offer: CountedOuterGrid.Offer) ?u32 {
        const s: *const TestOwnedRootOffer = @ptrCast(@alignCast(raw));
        if (offer.generation != 46 or offer.source != 2 or offer.parent != 1 or
            offer.content_inline_64 != s.expected or offer.parent_inline_64 != 192 * subpixels_per_px)
            return null;
        return 16 * subpixels_per_px;
    }
};

test "counted mixed outer retains native Grid, Flex, source keys and later true containing width" {
    const a = std.testing.allocator;
    const N = max_blocks + 33;
    const native = try a.alloc(Block, N);
    defer a.free(native);
    const children = [_]Block{
        .{ .id = 1, .text = "", .content_width = 192 },
        .{ .id = 2, .text = "", .flow_parent = 0, .relative_width = 50, .grid_template = .{ .columns = &.{.auto}, .rows = &.{} } },
        .{ .id = 3, .text = "", .grid_template = .{ .columns = &.{.{ .fixed = .{ .px_64 = 32 * subpixels_per_px } }}, .rows = &.{.{ .fixed = .{ .px_64 = 17 * subpixels_per_px } }} } },
        .{ .id = 4, .text = "", .flex_item = true, .grid_owner = 2, .grid_item = .{} },
        .{ .id = 5, .text = "", .flex_row = .{} },
        .{ .id = 6, .text = "", .flex_item = true, .admitted_flex_owner = 4, .content_width = 8, .content_height = 11 },
    };
    @memcpy(native[0..children.len], &children);
    for (native[children.len..], children.len..) |*slot, i|
        slot.* = .{ .id = @intCast(i + 1), .text = "", .content_height = 2 };
    const checker: TestOwnedRootOffer = .{ .expected = 96 * subpixels_per_px };
    const root: CountedOuterGrid = .{ .generation = 46, .parent = 1, .source = 2, .ctx = &checker, .reflow = TestOwnedRootOffer.resolve };
    const opt: Options = .{ .width = 192, .height = 800, .padding = 0, .outer = 0, .gap = 0, .margin_collapse = .{} };
    const due = try countedOuterCost(native);
    const budget: CountedOuterBudget = .{ .owners = N, .bytes = due.bytes, .work = due.work };
    var solve = try prepareCountedOuter(a, native, opt, root, budget);
    defer solve.deinit();
    const joined = try solve.measuredRoot();
    try std.testing.expectEqual(@as(u32, 96 * subpixels_per_px), joined.offer.content_inline_64);
    try std.testing.expectEqual(@as(u32, 16 * subpixels_per_px), joined.height_64);
    try std.testing.expectEqual(@as(usize, N), solve.counts().boxes_written);
    const emitted = try a.alloc(Box, N);
    defer a.free(emitted);
    var lines: [0]Line = .{};
    _ = try solve.emit(emitted, &lines);
    try std.testing.expectEqual(@as(u32, 32), emitted[3].rect.width);
    try std.testing.expectEqual(@as(u32, 17), emitted[3].rect.height);
    try std.testing.expectEqual(@as(u32, 11), emitted[5].rect.height);
    try std.testing.expectEqual(@as(u32, N), emitted[N - 1].id);
    try std.testing.expectError(error.BufferCapacity, solve.emit(emitted, &lines));
    // The old path solves an actual equivalent Grid with a definite row
    // and real direct member. Compare retained principal/sibling geometry
    // when the supplied native contribution is known to be the same.
    var old_blocks: [7]Block = undefined;
    @memcpy(old_blocks[0..2], children[0..2]);
    old_blocks[1].grid_template.?.rows = &.{.{ .fixed = .{ .px_64 = 16 * subpixels_per_px } }};
    old_blocks[2] = .{ .id = 900, .text = "", .flex_item = true, .grid_owner = 1, .grid_item = .{} };
    @memcpy(old_blocks[3..], children[2..]);
    old_blocks[4].grid_owner = 3;
    old_blocks[6].admitted_flex_owner = 5;
    var old_geometry: [7]Box = undefined;
    _ = try layout(&old_blocks, opt, &old_geometry, &lines);
    for ([_]usize{ 0, 1, 3, 4, 5, 6 }, emitted[0..6]) |reference, actual| {
        try std.testing.expectEqual(old_geometry[reference].id, actual.id);
        try std.testing.expectEqualDeep(old_geometry[reference].rect, actual.rect);
        try std.testing.expectEqualDeep(old_geometry[reference].precise, actual.precise);
    }
    var too_small = budget;
    too_small.bytes -= 1;
    try std.testing.expectError(error.InputLimit, prepareCountedOuter(a, native, opt, root, too_small));
    too_small = budget;
    too_small.work -= 1;
    try std.testing.expectError(error.InputLimit, prepareCountedOuter(a, native, opt, root, too_small));
    native[0].content_width = 190;
    try std.testing.expectError(error.UnsupportedGridScope, prepareCountedOuter(a, native, opt, root, budget));
    native[0].content_width = 192;
    native[6].flow_parent = 1;
    try std.testing.expectError(error.UnsupportedGridScope, prepareCountedOuter(a, native, opt, root, budget));
}

test "scoped original Grid area reuses native fractional glyph width and transactional storage" {
    const font = fixtureProportionalFont();
    const child: Block = .{ .id = 3, .text = "i", .font = &font, .owned_grid_flow_leaf = true };
    const opt: Options = .{ .width = 14, .height = 92, .gap = 0, .outer = 0, .padding = 0, .margin_collapse = .{} };
    const a = std.testing.allocator;
    var input = [_]Block{child};
    var layout_stage = try settleGridAreaFlow(a, &input, 224, opt);
    defer layout_stage.deinit();
    try std.testing.expectEqual(@as(usize, 1), layout_stage.result.boxes_written);
    try std.testing.expectEqual(@as(usize, 1), layout_stage.lines.len);
    try std.testing.expectEqual(@as(u32, 3), layout_stage.boxes[0].id);
    try std.testing.expectEqual(@as(u32, 224), layout_stage.boxes[0].horizontal.?.width_px64);
    try std.testing.expectEqual(@as(u32, 224), layout_stage.lines[0].font.?.advance_64);
    for (0..3) |fail_index| {
        var fail = std.testing.FailingAllocator.init(a, .{ .fail_index = fail_index });
        try std.testing.expectError(error.OutOfMemory, settleGridAreaFlow(fail.allocator(), &input, 224, opt));
        try std.testing.expectEqual(fail.allocated_bytes, fail.freed_bytes);
    }
    input[0].flow_parent = 0;
    try std.testing.expectError(error.UnsupportedGridScope, settleGridAreaFlow(a, &input, 224, opt));
    input[0] = child;
    input[0].owned_grid_flow_leaf = false;
    try std.testing.expectError(error.UnsupportedGridScope, settleGridAreaFlow(a, &input, 224, opt));
}

test "Grid item minimum lays out breakable text using actual intermediate column width" {
    const u = subpixels_per_px;
    const font: TextMetrics = .{
        .face = .{ .face_id = 1, .ascent_64 = 8 * u, .descent_64 = 2 * u, .normal_line_height = 10, .advances_64 = @splat(10 * u), .tight_cell_ink = true },
        .font_px = 10,
        .line_height = 10,
    };
    const cols = [_]grid.Track{ .auto, .{ .fixed = .{ .px_64 = 20 * u } } };
    const rows = [_]grid.Track{.auto};
    const blocks = [_]Block{
        .{ .id = 1, .text = "", .content_width = 90, .grid_template = .{ .columns = &cols, .rows = &rows, .column_gap = 10, .stretch_columns = false } },
        .{ .id = 2, .text = "AAAA BBBB", .grid_item = .{}, .flex_item = true, .font = &font },
        .{ .id = 3, .text = "", .grid_item = .{}, .flex_item = true },
    };
    const opt: Options = .{ .width = 200, .height = 120, .outer = 0, .padding = 0, .gap = 0, .margin_collapse = .{} };
    var boxes: [3]Box = undefined;
    var lines: [2]Line = undefined;
    const result = try layout(&blocks, opt, &boxes, &lines);
    try std.testing.expectEqual(@as(usize, 2), result.lines_written);
    try std.testing.expectEqual(Rect{ .x = 0, .y = 0, .width = 60, .height = 20 }, boxes[1].rect);
    try std.testing.expectEqual(Rect{ .x = 70, .y = 0, .width = 20, .height = 20 }, boxes[2].rect);
}


test "ordinary passive clip inline permit binds only its actual wider leaf" {
    const opt: Options = .{ .width = 260, .height = 260, .outer = 0, .padding = 0, .gap = 0, .margin_collapse = .{} };
    const blocks = [_]Block{
        .{ .id = 10, .text = "" },
        .{ .id = 22, .text = "", .flow_parent = 0, .content_width = 100, .content_height = 100, .allow_visible_child_overflow = true },
        .{ .id = 29, .text = "", .flow_parent = 1, .content_width = 170, .content_height = 145 },
    };
    const offer: PassiveClipInlineOwner = .{ .host_slot = 1, .leaf_slot = 2, .host_source = 22, .leaf_source = 29 };
    const sentinel: Box = .{ .id = 4000, .rect = .{ .x = 0, .y = 0, .width = 0, .height = 0 }, .visible = null, .actionable = false, .first_line = 0, .line_count = 0 };
    var boxes: [3]Box = @splat(sentinel);
    try std.testing.expectError(error.InvalidMetrics, layout(&blocks, opt, &boxes, &.{}));
    try std.testing.expectEqual(sentinel, boxes[2]);

    var wrong = offer;
    wrong.host_source = 10;
    try std.testing.expectError(error.UnsupportedPassiveClipInline, layoutPassiveClipInline(&blocks, opt, &boxes, &.{}, wrong));
    try std.testing.expectEqual(sentinel, boxes[2]);
    var wrong_parent = blocks;
    wrong_parent[2].flow_parent = 0;
    try std.testing.expectError(error.UnsupportedPassiveClipInline, layoutPassiveClipInline(&wrong_parent, opt, &boxes, &.{}, offer));
    try std.testing.expectEqual(sentinel, boxes[2]);
    var too_wide = blocks;
    too_wide[2].content_width = 261;
    try std.testing.expectError(error.UnsupportedPassiveClipInline, layoutPassiveClipInline(&too_wide, opt, &boxes, &.{}, offer));
    try std.testing.expectEqual(sentinel, boxes[2]);

    try std.testing.expect(needsPassiveClipInline(&blocks, opt, offer));
    try std.testing.expect(!needsPassiveClipInline(&blocks, opt, wrong));
    try std.testing.expect(!needsPassiveClipInline(&too_wide, opt, offer));
    var fitting = blocks;
    fitting[2].content_width = 100;
    try std.testing.expect(!needsPassiveClipInline(&fitting, opt, offer));
    const used = try layoutPassiveClipInline(&blocks, opt, &boxes, &.{}, offer);
    try std.testing.expectEqual(@as(usize, 3), used.boxes_written);
    try std.testing.expectEqual(@as(usize, 0), used.lines_written);
    try std.testing.expectEqual(@as(u32, 100), used.document_height);
    try std.testing.expectEqual(@as(?u32, 145 * subpixels_per_px), used.visible_child_overflow_end_64);
    try std.testing.expectEqual(Rect{ .x = 0, .y = 0, .width = 100, .height = 100 }, boxes[1].rect);
    try std.testing.expectEqual(Rect{ .x = 0, .y = 0, .width = 170, .height = 145 }, boxes[2].rect);
    try std.testing.expect(!boxes[2].actionable);
}


test "ordinary parent assigned row binds its used basis and advances the actual next sibling" {
    const t = std.testing;
    const blocks = [_]Block{
        .{ .id = 1, .text = "", .margin = .{ .left = 17, .right = 17 }, .padding = .{ .top = 4, .left = 9, .right = 9 } },
        .{ .id = 2, .text = "", .flow_parent = 0, .margin = .{ .top = 7 }, .flex_row = .{ .alignment = .start, .column_gap = 9 } },
        .{ .id = 3, .text = "", .flex_item = true, .admitted_flex_owner = 1, .content_height = 13,
            .flex_sizing = .{ .basis = .{ .px = 41 }, .grow = 0, .shrink = 0 } },
        .{ .id = 4, .text = "", .flex_item = true, .admitted_flex_owner = 1, .parent_assigned_row = true,
            .padding = .{ .left = 5, .right = 5 }, .min_width = .{ .px = 0 },
            .flex_sizing = .{ .basis = .{ .px = 0 }, .grow = 1, .shrink = 1 },
            .flex_row = .{ .alignment = .start, .column_gap = 5, .row_gap = 3, .wrap = true } },
        .{ .id = 5, .text = "", .flex_item = true, .admitted_flex_owner = 3, .content_height = 12,
            .flex_sizing = .{ .basis = .{ .px = 85 }, .grow = 0, .shrink = 0 } },
        .{ .id = 6, .text = "", .flex_item = true, .admitted_flex_owner = 3, .content_height = 10,
            .flex_sizing = .{ .basis = .{ .percent = 50 }, .grow = 0, .shrink = 0 } },
        .{ .id = 7, .text = "", .flow_parent = 0, .content_width = 29, .content_height = 5, .margin = .{ .top = 11 } },
    };
    var boxes: [blocks.len]Box = undefined;
    var lines: [1]Line = undefined;
    const inputs = [_]struct { w: u32, width_64: u32, x: u32, tile_y: u32, following_y: u32 }{
        .{ .w = 289, .width_64 = 88 * 64 + 32, .x = 81, .tile_y = 26, .following_y = 47 },
        .{ .w = 417, .width_64 = 152 * 64 + 32, .x = 171, .tile_y = 11, .following_y = 35 },
    };
    for (inputs) |measure_at| {
        const out = try layout(&blocks, .{
            .width = measure_at.w, .height = 152, .outer = 0, .padding = 0, .gap = 0, .margin_collapse = .{},
        }, &boxes, &lines);
        try t.expectEqual(@as(usize, blocks.len), out.boxes_written);
        try t.expectEqual(@as(usize, 0), out.lines_written);
        const tile = boxes[5];
        const axis = tile.horizontal orelse return error.TestUnexpectedResult;
        try t.expectEqual(measure_at.width_64, axis.width_px64);
        try t.expectEqual(measure_at.x, tile.rect.x);
        try t.expectEqual(measure_at.tile_y, tile.rect.y);
        try t.expectEqual(measure_at.following_y, boxes[6].rect.y);
    }
}

test "parent assigned ordinary block flow keeps percentage width and following sibling height" {
    try @import("parent_assigned_block_test.zig").exercise(@This());
}

test "settled unavailable compact Grid replacement advances the real following block across one fixed column" {
    const cols = [_]grid.Track{ .{ .fixed = .{ .px_64 = 100 * 64 } }, .{ .fixed = .{ .px_64 = 32405 } } };
    var blocks = [_]Block{
        .{ .id = 1, .text = "", .content_height = 1696 },
        .{ .id = 2, .text = "", .grid_template = .{ .columns = &cols, .rows = &.{} } },
        .{ .id = 3, .text = "", .flex_item = true, .grid_item = .{ .authored = .{ .column_start = .{ .positive = 2 } } },
            .grid_replaced_flex = .{ .max_inline_64 = 1400 * 64, .ratio_inline = 1400, .ratio_block = 700,
                .host_kind = .ordinary_block, .inline_mode = .stretch_box, .fixed_single_track = .settled_negative } },
        .{ .id = 4, .text = "", .content_height = 16 },
    };
    const opt: Options = .{ .width = 1280, .height = 800, .gap = 0, .padding = 0, .outer = 0, .margin_collapse = .{} };
    var boxes: [4]Box = undefined;
    _ = try layout(&blocks, opt, &boxes, &.{});
    try std.testing.expectEqual(@as(u32, 32405), boxes[2].horizontal.?.width_px64);
    try std.testing.expectEqual(@as(u32, 16202), boxes[2].precise.?.height_64);
    try std.testing.expectEqual(@as(u32, 1696 * 64 + 16202), boxes[3].precise.?.y_64);
    try std.testing.expect(boxes[2].visible == null);
    const before = boxes;
    blocks[2].grid_replaced_flex.?.fixed_single_track = .closed;
    try std.testing.expectError(error.UnsupportedGridScope, layout(&blocks, opt, &boxes, &.{}));
    try std.testing.expectEqualDeep(before, boxes);
}

test {
    _ = ImageFallbackGeometry;
    _ = ImageFallbackInk;
}
